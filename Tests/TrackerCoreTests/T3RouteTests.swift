#if os(macOS)
import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import TrackerCore

private let claude = "c6760add-bc3a-4b32-9839-ef3ae15ad718", shown = "msg_011Plum"
private let link = "t3code://threads/env-1/mcp%3Aplum-1"
private let item = "message:provider:claudeAgent:native-item:"

private func live(_ address: String = link, _ session: String = claude) -> Live {
    Live(sessionID: session, status: .idle, spot: .app(OtherApp(app: nil, link: URL(string: address))), project: "pond")
}

/// A T3 server on a port of its own, and the folder it writes. It listens in this process, so the route finds it like the real one.
private final class FakeT3: Sendable {
    enum Reaction { case yes, no, junk, silence, hangUp }
    struct Request { let path: String, key: String? }
    struct State {
        var environment = "env-1"
        var version = 2
        var driver = "claudeAgent"
        /// By the start of a path: what comes back in place of the real answer.
        var status: [String: Int] = [:]
        var redirect: String?
        /// The start of a path that never gets a whole answer, once so many commands have come in.
        var hang: (path: String, after: Int)?
        /// How long T3 thinks about everything.
        var pause = 0.0
        var asked: [Request] = []
        var commands: [[String: String]] = []
        /// In order, one for each command. After the last one it is always yes.
        var reactions: [(does: Bool, says: Reaction)] = []
        var runs = [["id": "run-1", "status": "completed", "userMessageId": "first", "providerThreadId": "p-1"]]
        var messages = [["id": "first", "role": "user", "text": "Plums?"], ["id": "\(item)\(shown)%3Atext%3A0", "role": "assistant", "text": "Pick them?"]]
        var extra: [String: String] = [:]
        /// Another one gets in between the last look and the answer.
        var hisFirst = false
        var canTakeBack = true
        var hisEndsAtOnce = false
    }
    let state = Mutex(State())
    let home = FileManager.default.temporaryDirectory.appending(path: "tracker t3 \(UUID().uuidString)")
    var key: URL { home.appending(path: "t3-token") }
    let port: UInt16
    private let listener: Int32

    init(pid: Int32 = getpid(), origin: String? = nil) throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        self.listener = listener
        var address = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: 0, sin_addr: in_addr(s_addr: INADDR_LOOPBACK.bigEndian), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isUp = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) == 0 && listen(listener, 16) == 0 && getsockname(listener, $0, &size) == 0 }
        }
        try #require(isUp)
        port = UInt16(bigEndian: address.sin_port)
        let files = FileManager.default
        try files.createDirectory(at: home.appending(path: "userdata"), withIntermediateDirectories: true)
        try Data("env-1\n".utf8).write(to: home.appending(path: "userdata/environment-id"))
        try record(pid: pid, origin: origin ?? "http://127.0.0.1:\(port)")
        try Data("secret.key\n".utf8).write(to: key)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key.path)
        Thread.detachNewThread { [weak self] in
            while true {
                let caller = accept(listener, nil, nil)
                guard caller >= 0 else { return }
                var on: Int32 = 1
                setsockopt(caller, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
                guard let self else { return }
                Thread.detachNewThread { self.serve(caller) }
            }
        }
    }

    deinit { stop() }

    func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
        try? FileManager.default.removeItem(at: home)
    }

    func record(pid: Int32, origin: String) throws {
        try Data(#"{"version":1,"pid":\#(pid),"port":\#(port),"origin":"\#(origin)"}"#.utf8).write(to: home.appending(path: "userdata/server-runtime.json"))
    }

    var answers: [[String: String]] { state.withLock { $0.commands.filter { $0["type"] == "message.dispatch" } } }
    var hasShownKey: Bool { state.withLock { $0.asked.contains { $0.key != nil } } }
    func texts() -> [String] { state.withLock { $0.messages.map { $0["text"]! } } }

    private func serve(_ caller: Int32) {
        defer { close(caller) }
        while let head = readHead(caller) {
            let lines = head.components(separatedBy: "\r\n"), path = lines[0].split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let headers = Dictionary(lines.dropFirst().compactMap { line in line.firstRange(of: ": ").map { (line[..<$0.lowerBound].lowercased(), String(line[$0.upperBound...])) } }) { first, _ in first }
            let (status, redirect, hangs, pause, body) = state.withLock { state in
                state.asked.append(Request(path: path, key: headers["authorization"]))
                return (state.status.first { path.hasPrefix($0.key) }?.value, state.redirect, state.hang.map { path.hasPrefix($0.path) && state.commands.count >= $0.after } == true, state.pause, answer(to: path, state))
            }
            Thread.sleep(forTimeInterval: pause)
            if hangs {
                // A little comes all the time, so the connection never looks dead.
                var isOpen = write(caller, Data("HTTP/1.1 200 OK\r\nContent-Length: 90000\r\n\r\n".utf8))
                while isOpen {
                    Thread.sleep(forTimeInterval: 0.05)
                    isOpen = write(caller, Data(" ".utf8))
                }
                return
            }
            if let status {
                let to = redirect.map { "Location: \($0)\(path)\r\n" } ?? ""
                write(caller, Data("HTTP/1.1 \(status) No\r\n\(to)Content-Length: 5\r\n\r\nWords".utf8))
            } else if path.hasPrefix("/ws"), let nonce = headers["sec-websocket-key"] {
                let accept = Data(Insecure.SHA1.hash(data: Data((nonce + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
                write(caller, Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8))
                return talk(caller)
            } else {
                write(caller, Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8))
            }
        }
    }

    private func answer(to path: String, _ state: State) -> String {
        if path == "/.well-known/t3/environment" { return #"{"environmentId":"\#(state.environment)","orchestrationProtocolVersion":\#(state.version)}"# }
        guard path == "/api/orchestration/threads/mcp%3Aplum-1/bounded" else { return "{}" }
        let runs = state.runs.enumerated().filter { $0.element["status"] != "gone" }.map { index, run in
            #"{"id":"\#(run["id"]!)","ordinal":\#(index + 1),"status":"\#(run["status"]!)","userMessageId":"\#(run["userMessageId"]!)","providerThreadId":"\#(run["providerThreadId"]!)"}"#
        }
        let messages = state.messages.map { #"{"id":"\#($0["id"]!)","role":"\#($0["role"]!)","text":"\#($0["text"]!)","streaming":\#($0["streaming"] ?? "false")}"# }
        func part(_ name: String, _ usual: String) -> String { state.extra[name] ?? "\"\(name)\":\(usual)" }
        let row = [part("archivedAt", "null"), part("deletedAt", "null"), part("activeProviderThreadId", #""p-1""#), part("modelSelection", #"{"instanceId":"claudeAgent"}"#)].joined(separator: ",")
        let native = part("nativeThreadRef", #"{"nativeId":"\#(claude)"}"#), tasks = part("pendingBackgroundTasks", "[]")
        return """
            {"projection":{"thread":{\(row)},"providerThreads":[{"id":"p-1","driver":"\(state.driver)","providerInstanceId":"\(state.driver)",\(native),\(tasks)}],
            "runs":[\(runs.joined(separator: ","))],"messages":[\(messages.joined(separator: ","))],\(part("turnItems", "[]")),\(part("subagents", "[]")),\(part("runtimeRequests", "[]"))}}
            """
    }

    private func talk(_ caller: Int32) {
        while let text = readFrame(caller) {
            guard let frame = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let request = frame["id"] as? String,
                  let command = (frame["payload"] as? [String: Any])?.compactMapValues({ $0 as? String }) else { return }
            Thread.sleep(forTimeInterval: state.withLock { $0.pause })
            let says = state.withLock { state in
                state.commands.append(command)
                let next = state.reactions.isEmpty ? (does: true, says: .yes) : state.reactions.removeFirst()
                return next.does && !take(command, &state) ? .no : next.says
            }
            switch says {
            case .yes: send(caller, #"{"_tag":"Exit","requestId":"\#(request)","exit":{"_tag":"Success","value":{"sequence":57}}}"#)
            case .no: send(caller, #"[{"_tag":"Pong"},{"_tag":"Exit","requestId":"\#(request)","exit":{"_tag":"Failure","cause":[{"error":{"message":"Words"}}]}}]"#)
            case .junk: send(caller, #"{"_tag":"Exit","requestId":"\#(request)","exit":{"_tag":"Maybe"}}"#)
            case .silence: continue
            case .hangUp: return
            }
        }
    }

    /// As T3 does it: a command it has had already changes nothing, and one behind another waits.
    private func take(_ command: [String: String], _ state: inout State) -> Bool {
        if command["type"] == "queued-run.cancel" {
            guard state.canTakeBack, let run = state.runs.firstIndex(where: { $0["id"] == command["runId"] && $0["status"] == "queued" }) else { return false }
            state.messages.removeAll { $0["id"] == state.runs[run]["userMessageId"] }
            state.runs[run]["status"] = "gone"
            return true
        }
        guard !state.messages.contains(where: { $0["id"] == command["messageId"] }) else { return true }
        if state.hisFirst {
            state.runs.append(["id": "run-his", "status": state.hisEndsAtOnce ? "completed" : "running", "userMessageId": "his", "providerThreadId": "p-1"])
            state.messages.append(["id": "his", "role": "user", "text": "Something else"])
        }
        let waits = state.runs.contains { $0["status"] == "running" }
        state.runs.append(["id": "run-ours", "status": waits ? "queued" : "running", "userMessageId": command["messageId"]!, "providerThreadId": "p-1"])
        state.messages.append(["id": command["messageId"]!, "role": "user", "text": command["text"]!])
        return true
    }

    private func readBytes(_ caller: Int32, _ count: Int) -> [UInt8]? {
        var found: [UInt8] = []
        while found.count < count {
            var some = [UInt8](repeating: 0, count: count - found.count)
            let got = read(caller, &some, some.count)
            guard got > 0 else { return nil }
            found += some[..<got]
        }
        return found
    }

    private func readHead(_ caller: Int32) -> String? {
        var found: [UInt8] = []
        while !found.suffix(4).elementsEqual([13, 10, 13, 10]) {
            guard let one = readBytes(caller, 1) else { return nil }
            found += one
        }
        return String(decoding: found.dropLast(4), as: UTF8.self)
    }

    private func readFrame(_ caller: Int32) -> String? {
        guard let start = readBytes(caller, 2), start[0] & 0x0F == 1 else { return nil }
        var count = Int(start[1] & 0x7F)
        if count == 126 {
            guard let long = readBytes(caller, 2) else { return nil }
            count = Int(long[0]) << 8 | Int(long[1])
        }
        guard let mask = readBytes(caller, 4), let body = readBytes(caller, count) else { return nil }
        return String(decoding: body.enumerated().map { $1 ^ mask[$0 % 4] }, as: UTF8.self)
    }

    private func send(_ caller: Int32, _ text: String) {
        let count = text.utf8.count
        write(caller, Data([0x81] + (count < 126 ? [UInt8(count)] : [126, UInt8(count >> 8), UInt8(count & 0xFF)])) + Data(text.utf8))
    }

    @discardableResult
    private func write(_ caller: Int32, _ data: Data) -> Bool { data.withUnsafeBytes { Darwin.write(caller, $0.baseAddress, $0.count) } > 0 }
}

@Suite struct T3RouteTests {
    private func route(_ t3: FakeT3) -> T3Route { T3Route(home: t3.home, key: t3.key, limits: (.seconds(2), .milliseconds(500))) }

    /// Nil when the answer was sent.
    private func tap(_ t3: FakeT3, text: String = "Pick them", reply: Reply = Reply(id: "line-1", at: .now, forYou: nil, messageID: shown), target: String? = nil,
                     recheck: @Sendable () throws -> Void = {}) async -> ActionError? {
        let route = route(t3)
        do {
            try await route.send(text, to: live(), target: target ?? route.ready(among: [live()])[claude] ?? "none", reply: reply, recheck: recheck)
            return nil
        } catch { return error as? ActionError ?? .unknownApp }
    }

    @Test(arguments: [false, true])
    func codexRequiresTheExactThreadDriverNativeSessionAndLastReply(withChild: Bool) async throws {
        let t3 = try FakeT3(), route = route(t3)
        var session = live(link, "codex:t3:mcp:plum-1")
        session.codexNativeID = claude
        let target = try #require(route.ready(among: [session])[session.sessionID])
        let reply = Reply(id: "reply-1", at: .now, forYou: nil)
        func attempt(_ session: Live) async throws {
            try await route.send("Pick them", to: session, target: target, reply: reply, recheck: {})
        }
        await #expect(throws: ActionError.moved) { try await attempt(session) }
        t3.state.withLock {
            $0.driver = "codex"
            if withChild { $0.extra["subagents"] = #""subagents":[{"status":"running","origin":"app_owned","childThreadId":"child"}]"# }
            $0.extra["modelSelection"] = #""modelSelection":{"instanceId":"codex"}"#
        }
        await #expect(throws: ActionError.askChanged) { try await attempt(session) }
        t3.state.withLock { $0.messages[1]["id"] = "reply-1" }
        var moved = session
        moved.codexNativeID = "different"
        await #expect(throws: ActionError.moved) { try await attempt(moved) }
        #expect(t3.answers.isEmpty)
        try await attempt(session)
        #expect(t3.answers.count == 1)
    }

    @Test func aThreadOfTheRunningT3CanTakeAnAnswer() throws {
        let t3 = try FakeT3()
        let other = live("t3code://threads/env-2/mcp%3Aplum-1", "other"), warp = live("warp://session/1", "warp")
        let found = route(t3).ready(among: [live(), other, warp])
        #expect(Array(found.keys) == [claude])
        #expect(found[claude]?.hasPrefix("env-1 mcp:plum-1 \(getpid()) ") == true)
        #expect(found[claude]?.contains("secret") == false)
        #expect(t3.state.withLock { $0.asked.isEmpty })
    }

    @Test func aKeyThatOthersCanReadIsNoKey() throws {
        let t3 = try FakeT3(), files = FileManager.default
        try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: t3.key.path)
        #expect(route(t3).ready(among: [live()]).isEmpty)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: t3.key.path)
        #expect(!route(t3).ready(among: [live()]).isEmpty)
        let aside = t3.home.appending(path: "aside")
        try files.moveItem(at: t3.key, to: aside)
        #expect(route(t3).ready(among: [live()]).isEmpty)
        try files.createSymbolicLink(at: t3.key, withDestinationURL: aside)
        #expect(route(t3).ready(among: [live()]).isEmpty)
        try files.removeItem(at: t3.key)
        #expect(mkfifo(t3.key.path, 0o600) == 0)
        #expect(route(t3).ready(among: [live()]).isEmpty)
    }

    @Test func onlyTheProcessThatListensThereIsT3() throws {
        let t3 = try FakeT3()
        for (pid, origin) in [(getppid(), "http://127.0.0.1:\(t3.port)"), (Int32(0), "http://127.0.0.1:\(t3.port)"), (getpid(), "http://127.0.0.1:1"), (getpid(), "http://192.168.1.4:\(t3.port)"),
                              (getpid(), "https://127.0.0.1:\(t3.port)"), (getpid(), "http://127.0.0.1:\(t3.port)@example.com"), (getpid(), "http://127.0.0.1.example.com:\(t3.port)")] {
            try t3.record(pid: pid, origin: origin)
            #expect(route(t3).ready(among: [live()]).isEmpty, "\(pid) \(origin)")
        }
        try t3.record(pid: getpid(), origin: "http://localhost:\(t3.port)")
        #expect(!route(t3).ready(among: [live()]).isEmpty)
    }

    @Test func anAnswerGoesOutOnce() async throws {
        let t3 = try FakeT3()
        #expect(await tap(t3) == nil)
        #expect(t3.texts() == ["Plums?", "Pick them?", "Pick them"])
        #expect(t3.state.withLock { $0.asked.first?.path == "/.well-known/t3/environment" && $0.asked.first?.key == nil })
        #expect(t3.answers.first?["createdBy"] == "user")
        #expect(UUID(uuidString: t3.answers.first?["commandId"] ?? "") != nil)

        #expect(await tap(t3) == .notReady)
        t3.state.withLock { $0.runs[1]["status"] = "completed" }
        #expect(await tap(t3) == .askChanged)
        #expect(t3.answers.count == 1)
    }

    @Test func twoTapsAtOnceMakeOneMessage() async throws {
        let t3 = try FakeT3()
        async let left = tap(t3), right = tap(t3)
        _ = await (left, right)
        #expect(t3.texts() == ["Plums?", "Pick them?", "Pick them"])
        #expect(Set(t3.answers.map { $0["commandId"] }).count == 1)
    }

    @Test func aReplyIsKnownByItsMessageOrItsLine() async throws {
        for (id, reply, isKnown) in [("\(shown)%3Atext%3A2", shown, true), ("line-1", shown, true), ("line-2", shown, false), ("\(shown)2%3Atext%3A0", shown, false), ("\(shown)%3Atext%3A0", nil, false),
                                     ("\(shown)%3Atext%3A0", "line-1", false)] as [(String, String?, Bool)] {
            let t3 = try FakeT3()
            t3.state.withLock { $0.messages[1]["id"] = item + id }
            let error = await tap(t3, reply: Reply(id: "line-1", at: .now, forYou: nil, messageID: reply))
            #expect((error == nil) == isKnown, "\(id) \(reply ?? "nil")")
            #expect(t3.answers.isEmpty == !isKnown)
        }
    }

    @Test func aThreadThatIsNotWaitingForHimGetsNothing() async throws {
        let cases: [(ActionError, String, String)] = [
            (.notReady, "archivedAt", #""archivedAt":"2026-12-30T10:00:00Z""#), (.notReady, "deletedAt", #""deletedAt":"2026-12-30T10:00:00Z""#), (.notReady, "archivedAt", #""other":1"#),
            (.notReady, "runtimeRequests", #""runtimeRequests":[{"status":"pending"}]"#), (.notReady, "runtimeRequests", #""runtimeRequests":[{"status":"new word"}]"#),
            (.notReady, "subagents", #""subagents":[{"status":"running"}]"#), (.notReady, "turnItems", #""turnItems":[{"type":"dynamic_tool","status":"running"}]"#),
            (.notReady, "subagents", #""subagents":[{"status":"running","origin":"provider_native","childThreadId":"child"}]"#),
            (.notReady, "subagents", #""subagents":[{"status":"running","origin":"app_owned","childThreadId":null}]"#),
            (.notReady, "pendingBackgroundTasks", #""pendingBackgroundTasks":[{"kind":"command","awaited":true}]"#), (.notReady, "pendingBackgroundTasks", #""pendingBackgroundTasks":[{"kind":"subagent"}]"#),
            (.moved, "nativeThreadRef", #""nativeThreadRef":{"nativeId":"another"}"#), (.moved, "activeProviderThreadId", #""activeProviderThreadId":"p-2""#), (.moved, "modelSelection", #""modelSelection":{"instanceId":"codex"}"#),
        ]
        for (error, name, value) in cases {
            let t3 = try FakeT3()
            t3.state.withLock { $0.extra[name] = value }
            #expect(await tap(t3) == error, "\(value)")
            #expect(t3.answers.isEmpty)
        }
        for status in ["queued", "preparing", "starting", "running", "waiting", "new word"] {
            let t3 = try FakeT3()
            t3.state.withLock { $0.runs[0]["status"] = status }
            #expect(await tap(t3) == .notReady, "\(status)")
            #expect(t3.answers.isEmpty)
        }
        for change in [["role": "user"], ["streaming": "true"], ["id": "\(item)msg_011Other%3Atext%3A0"]] {
            let t3 = try FakeT3()
            t3.state.withLock { $0.messages[1].merge(change) { $1 } }
            #expect(await tap(t3) == .askChanged, "\(change)")
            #expect(t3.answers.isEmpty)
        }
    }

    @Test func aServerLeftRunningDoesNotHoldUpAnAnswer() async throws {
        let t3 = try FakeT3()
        t3.state.withLock { $0.extra = ["pendingBackgroundTasks": #""pendingBackgroundTasks":[{"kind":"command"}]"#, "subagents": #""subagents":[{"status":"completed"}]"#] }
        #expect(await tap(t3) == nil)
    }

    @Test func aRunningT3ChildDoesNotHoldUpAnAnswerToItsFinishedParent() async throws {
        let t3 = try FakeT3()
        t3.state.withLock {
            $0.extra["subagents"] = #""subagents":[{"status":"running","origin":"app_owned","childThreadId":"child"}]"#
            $0.runs[0]["status"] = "waiting"
        }
        #expect(await tap(t3) == .notReady)
        #expect(t3.answers.isEmpty)

        t3.state.withLock { $0.runs[0]["status"] = "completed" }
        #expect(await tap(t3) == nil)
        #expect(t3.texts() == ["Plums?", "Pick them?", "Pick them"])
    }

    @Test func anAnswerGoesOnlyWhereTheCardSaid() async throws {
        let t3 = try FakeT3()
        #expect(await tap(t3, target: "env-1 mcp:plum-1 \(getpid()) 5") == .moved)
        #expect(!t3.hasShownKey)
    }

    @Test func theAppLooksAgainRightBeforeTheAnswer() async throws {
        let t3 = try FakeT3()
        #expect(await tap(t3) { throw ActionError.busy } == .busy)
        #expect(t3.answers.isEmpty)
        #expect(t3.state.withLock { $0.asked.contains { $0.path.hasSuffix("/bounded") } })
    }

    @Test func aStrangerNeverGetsTheKey() async throws {
        let t3 = try FakeT3()
        t3.state.withLock { $0.environment = "env-9" }
        #expect(await tap(t3) == .notReady)
        t3.state.withLock { ($0.environment, $0.version) = ("env-1", 3) }
        #expect(await tap(t3) == .notReady)
        #expect(!t3.hasShownKey)
    }

    @Test func noRedirectIsFollowed() async throws {
        for path in ["/.well-known", "/api", "/ws"] {
            let t3 = try FakeT3(), stranger = try FakeT3()
            t3.state.withLock { ($0.status, $0.redirect) = ([path: 302], "http://127.0.0.1:\(stranger.port)") }
            #expect(await tap(t3) == .notReady, "\(path)")
            #expect(stranger.state.withLock { $0.asked.isEmpty }, "\(path)")
            #expect(t3.answers.isEmpty)
        }
    }

    @Test func aRefusedKeyOrAnotherProtocolSendsNothing() async throws {
        for (path, status) in [("/api", 401), ("/api", 403), ("/api", 500), ("/ws", 401), ("/ws", 426)] {
            let t3 = try FakeT3()
            t3.state.withLock { $0.status = [path: status] }
            #expect(await tap(t3) == .notReady, "\(path) \(status)")
            #expect(t3.answers.isEmpty)
        }
    }

    @Test func aLostConnectionIsTriedOnceMoreWithTheSameCommand() async throws {
        for (reactions, error, count) in [
            ([(true, .hangUp)], nil, 1), ([(false, .hangUp)], nil, 2), ([(false, .hangUp), (false, .hangUp)], .notConfirmed, 2), ([(false, .silence), (false, .silence)], .notConfirmed, 2),
            ([(true, .junk)], nil, 1), ([(false, .hangUp), (false, .no)], .notConfirmed, 2),
        ] as [([(Bool, FakeT3.Reaction)], ActionError?, Int)] {
            let t3 = try FakeT3()
            t3.state.withLock { $0.reactions = reactions.map { (does: $0.0, says: $0.1) } }
            #expect(await tap(t3) == error, "\(reactions)")
            #expect(t3.answers.count == count, "\(reactions)")
            #expect(Set(t3.answers.map { $0["commandId"] }).count == 1)
            #expect(t3.texts().count { $0 == "Pick them" } == (error == nil ? 1 : 0))
        }
    }

    @Test func afterALostConnectionADoubtIsNoRefusal() async throws {
        let t3 = try FakeT3(), looks = Mutex(0)
        t3.state.withLock { $0.reactions = [(does: false, says: .hangUp)] }
        let error = await tap(t3) {
            if looks.withLock({ $0 += 1; return $0 }) > 1 { throw ActionError.askChanged }
        }
        #expect(error == .notConfirmed)
        #expect(t3.answers.count == 1)
    }

    @Test func whatT3SaysIsCheckedInTheThread() async throws {
        let refused = try FakeT3()
        refused.state.withLock { $0.reactions = [(does: false, says: .no), (does: false, says: .no)] }
        // T3 can say no after it took the message, so that proves nothing. The second try has the same id.
        #expect(await tap(refused) == .notConfirmed)
        #expect(Set(refused.answers.map { $0["commandId"] }).count == 1)

        // It can say no after it has taken the message.
        let taken = try FakeT3()
        taken.state.withLock { $0.reactions = [(does: true, says: .no)] }
        #expect(await tap(taken) == nil)

        let empty = try FakeT3()
        empty.state.withLock { $0.reactions = [(does: false, says: .yes), (does: false, says: .yes)] }
        #expect(await tap(empty) == .notConfirmed)

        // Two taps with other words: both looked before the first one was in.
        let other = try FakeT3()
        async let left = tap(other, text: "Wait"), right = tap(other)
        let errors = await [left, right]
        #expect(errors.count { $0 == nil } == 1)
        #expect(other.texts().count == 3)
    }

    @Test func anAnswerBehindHisOwnMessageIsTakenBack() async throws {
        let t3 = try FakeT3()
        t3.state.withLock { $0.hisFirst = true }
        #expect(await tap(t3) == .askChanged)
        #expect(t3.texts() == ["Plums?", "Pick them?", "Something else"])

        let stuck = try FakeT3()
        stuck.state.withLock { ($0.hisFirst, $0.canTakeBack) = (true, false) }
        #expect(await tap(stuck) == .notConfirmed)

        let quick = try FakeT3()
        quick.state.withLock { ($0.hisFirst, $0.hisEndsAtOnce) = (true, true) }
        #expect(await tap(quick) == .notConfirmed)
        #expect(quick.answers.count == 1)
    }

    @Test func aTurnTakenBackEarlierDoesNotCount() async throws {
        let t3 = try FakeT3()
        t3.state.withLock { $0.runs.append(["id": "run-old", "status": "gone", "userMessageId": "old", "providerThreadId": "p-1"]) }
        #expect(await tap(t3) == nil)
    }

    @Test func allOfItEndsInTime() async throws {
        typealias Setup = @Sendable (inout FakeT3.State) -> Void
        let cases: [(String, ActionError?, Int, Setup)] = [
            ("the proof", .notReady, 0, { $0.hang = ("/.well-known", 0) }),
            ("the socket", .notReady, 0, { $0.hang = ("/ws", 0) }),
            ("the thread", .notReady, 0, { $0.hang = ("/api", 0) }),
            ("the answer", .notConfirmed, 2, { $0.reactions = [(false, .silence), (false, .silence)] }),
            ("the answer, which is in", nil, 1, { $0.reactions = [(true, .silence)] }),
            ("the thread after it", .notConfirmed, 1, { $0.hang = ("/api", 1) }),
            ("the way back", .notConfirmed, 1, { ($0.hisFirst, $0.reactions) = (true, [(true, .yes), (false, .silence), (false, .silence)]) }),
            ("everything a bit", .notConfirmed, 1, { $0.pause = 0.42 }),
        ]
        for (step, error, count, setup) in cases {
            let t3 = try FakeT3()
            t3.state.withLock { setup(&$0) }
            let start = ContinuousClock.now
            #expect(await tap(t3) == error, "\(step)")
            let took = ContinuousClock.now - start
            #expect(took < .seconds(2.5), "\(step)")
            #expect(t3.answers.count == count, "\(step)")
        }
    }

    @Test func aLookThatTakesTooLongSendsNothing() async throws {
        let t3 = try FakeT3()
        #expect(await tap(t3) { Thread.sleep(forTimeInterval: 2.1) } == .notReady)
        #expect(t3.answers.isEmpty)
    }
}
#endif
