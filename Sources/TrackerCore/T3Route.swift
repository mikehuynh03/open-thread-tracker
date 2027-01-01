#if os(macOS)
import CryptoKit
import Darwin
import Foundation

/// Hands an answer to a session in T3 Code, over T3's own server on this Mac, the way its window sends what he types.
public struct T3Route: AnswerRoute {
    private let userdata: URL
    private let key: URL
    private let limits: (all: Duration, step: Duration)

    /// `home` is where T3 keeps its data, as in `T3Threads.home`. `key` is the file with the key he made for this app with T3's own command.
    public init(home: URL, key: URL) { self.init(home: home, key: key, limits: (.seconds(8), .seconds(2))) }

    /// `limits` says how long all of `send` may take, because everything else he does waits for it, and how long one step. That is less, so a second try has time left.
    init(home: URL, key: URL, limits: (all: Duration, step: Duration)) {
        userdata = home.appending(path: "userdata")
        self.key = key
        self.limits = limits
    }

    public func ready(among live: [Live]) -> [String: String] {
        let inT3 = live.filter { $0.otherApp?.link?.scheme == "t3code" }
        guard !inT3.isEmpty, readKey(key) != nil, let server = T3Server(userdata) else { return [:] }
        return inT3.reduce(into: [:]) { found, live in
            if let thread = thread(of: live, on: server) { found[live.sessionID] = target(thread, on: server, live: live) }
        }
    }

    public func send(_ text: String, to live: Live, target: String, reply: Reply, recheck: @Sendable () async throws -> Void) async throws {
        let end = ContinuousClock.now + limits.all
        let messageID: String
        if live.codexNativeID != nil {
            guard !reply.id.isEmpty else { throw ActionError.notReady }
            messageID = reply.id
        } else {
            guard let id = reply.messageID, id.wholeMatch(of: /msg_\w+/) != nil else { throw ActionError.notReady }
            messageID = id
        }
        guard let key = readKey(key),
              let server = T3Server(userdata), let thread = thread(of: live, on: server) else { throw ActionError.notReady }
        guard self.target(thread, on: server, live: live) == target else { throw ActionError.moved }
        // The same for every try, and T3 takes a command only once.
        let id = uuid(from: "answer", thread, messageID)

        // Set right before the answer goes out. From then on nothing proves that it didn't, except T3 itself.
        var turn: T3State.Turn?
        for _ in 1...2 {
            do {
                let line = try await T3Line(to: server, in: userdata, key: key, until: end, step: limits.step)
                defer { line.close() }
                var state = try await line.read(thread)
                if turn == nil || state.message(id) == nil {
                    let next = try state.turn(after: reply, messageID: messageID, in: live)
                    guard turn == nil || turn == next else { throw Stop.unknown }
                    try await recheck()
                    guard ContinuousClock.now < end else { throw Stop.unknown }
                    turn = next
                    // Its answer proves nothing: T3 can say no after it took the message.
                    _ = try await line.dispatch([
                        "type": "message.dispatch", "commandId": id, "messageId": id, "threadId": thread, "text": text, "attachments": [String](),
                        "createdBy": "user", "creationSource": "web", "dispatchMode": ["type": "queue_after_active"],
                    ])
                    state = try await line.read(thread)
                }
                guard let message = state.message(id) else { throw Stop.unknown }
                // T3 says yes to a command it has had already, also when that one had another text.
                guard message.role == "user", message.text == text, let run = state.run(of: id) else { throw Stop.unknown }
                if run.status == "queued" {
                    // Something of his came first. T3 would send this after it, to a question he can't have meant.
                    let isTakenBack = try await line.dispatch(["type": "queued-run.cancel", "commandId": uuid(from: "take back", thread, messageID), "threadId": thread, "runId": run.id])
                    // T3 takes back only what still waits, and leaves it out of the thread from then on.
                    guard isTakenBack, try await line.read(thread).run(of: id)?.status ?? "cancelled" == "cancelled" else { throw Stop.unknown }
                    throw Stop.takenBack
                }
                guard let turn, state.run(before: run)?.id == turn.run, run.providerThreadId == turn.providerThread else { throw Stop.unknown }
                return
            } catch Stop.takenBack {
                throw ActionError.askChanged
            } catch where turn == nil {
                throw error is Stop ? ActionError.notReady : error
            } catch {}
        }
        throw ActionError.notConfirmed
    }

    /// Nil for a thread of another Mac that T3 shows here.
    private func thread(of live: Live, on server: T3Server) -> String? {
        guard let link = live.otherApp?.link, link.scheme == "t3code", link.host() == "threads" else { return nil }
        let parts = link.path(percentEncoded: true).split(separator: "/").map { $0.removingPercentEncoding ?? "" }
        guard parts.count == 2, parts[0] == server.environment, !parts[1].isEmpty else { return nil }
        guard live.isClaudes || (live.codexNativeID != nil && live.sessionID == "codex:t3:" + parts[1]) else { return nil }
        return parts[1]
    }

    private func target(_ thread: String, on server: T3Server, live: Live) -> String {
        "\(server.environment) \(thread) \(server.pid) \(server.startedAt)" + (live.codexNativeID.map { " codex " + $0 } ?? "")
    }
}

/// How a try can end without the answer being there. It holds nothing of what T3 said, because that can hold his words.
private enum Stop: Error { case unknown, takenBack }

/// The key, when only he can read its file.
private func readKey(_ file: URL) -> String? {
    // Without NONBLOCK a pipe in its place would hold up every pass.
    let handle = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard handle >= 0 else { return nil }
    defer { close(handle) }
    var info = stat()
    guard fstat(handle, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { return nil }
    var bytes = [UInt8](repeating: 0, count: 4096)
    let count = read(handle, &bytes, bytes.count)
    guard count > 0, count < bytes.count else { return nil }
    let key = String(decoding: bytes[..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    // It goes into a header line.
    return key.wholeMatch(of: /[!-~]+/) == nil ? nil : key
}

/// Always the same for the same words, in the form T3 wants.
private func uuid(from words: String...) -> String {
    var bytes = Array(SHA256.hash(data: Data(words.joined(separator: "\n").utf8)).prefix(16))
    bytes[6] = bytes[6] & 0x0F | 0x80
    bytes[8] = bytes[8] & 0x3F | 0x80
    return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }.uuidString.lowercased()
}

/// The T3 that runs on this data right now.
private struct T3Server: Equatable {
    let environment: String
    let pid: Int32
    let startedAt: UInt64
    let port: UInt16

    private struct Record: Decodable {
        let pid: Int32
        let origin: String
    }

    /// T3 leaves its record behind when it is killed, and then anyone can have its number or its port. Only the process that has both is T3.
    init?(_ userdata: URL) {
        guard let data = try? Data(contentsOf: userdata.appending(path: "server-runtime.json")), let record = try? JSONDecoder().decode(Record.self, from: data), record.pid > 1,
              let origin = record.origin.wholeMatch(of: #/http://(?:127\.0\.0\.1|localhost):(\d+)/?/#), let port = UInt16(origin.1),
              let id = try? String(contentsOf: userdata.appending(path: "environment-id"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(record.pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(), listens(record.pid, on: port) else { return nil }
        environment = id
        pid = record.pid
        startedAt = info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
        self.port = port
    }
}

/// Only at 127.0.0.1 itself. Of a server open to the network another program could still take that one address.
private func listens(_ pid: Int32, on port: UInt16) -> Bool {
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard size > 0 else { return false }
    let stride = MemoryLayout<proc_fdinfo>.stride
    var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride)
    let count = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))) / stride
    return files.prefix(max(count, 0)).contains { file in
        guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return false }
        var info = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size, info.psi.soi_kind == Int32(SOCKINFO_TCP) else { return false }
        let tcp = info.psi.soi_proto.pri_tcp, at = tcp.tcpsi_ini
        return tcp.tcpsi_state == Int32(TSI_S_LISTEN) && at.insi_vflag == UInt8(INI_IPV4) && UInt16(truncatingIfNeeded: at.insi_lport).byteSwapped == port
            && at.insi_laddr.ina_46.i46a_addr4.s_addr == INADDR_LOOPBACK.bigEndian
    }
}

/// One connection to T3. Whatever goes wrong on it is a `Stop`.
private struct T3Line {
    private let server: T3Server
    private let userdata: URL
    private let key: String
    private let end: ContinuousClock.Instant
    private let step: Duration
    private let session: URLSession
    private let socket: URLSessionWebSocketTask

    /// Comes back once T3 has taken the key, so nothing is sent before that is sure.
    init(to server: T3Server, in userdata: URL, key: String, until end: ContinuousClock.Instant, step: Duration) async throws {
        self.server = server
        self.userdata = userdata
        self.key = key
        self.end = end
        self.step = step
        let settings = URLSessionConfiguration.ephemeral
        settings.connectionProxyDictionary = [:]
        let door = Door()
        session = URLSession(configuration: settings, delegate: door, delegateQueue: nil)
        socket = session.webSocketTask(with: Self.request("ws", "ws?orchestrationProtocol=2", on: server, key: key))
        do {
            // Asked without the key.
            let about = try JSONDecoder().decode(About.self, from: try await get(Self.request("http", ".well-known/t3/environment", on: server, key: nil)))
            guard about.environmentId == server.environment, about.orchestrationProtocolVersion == 2, T3Server(userdata) == server else { throw Stop.unknown }
            socket.resume()
            guard try await inTime({ await door.opened.first { _ in true } }) != nil else { throw Stop.unknown }
        } catch {
            close()
            throw Stop.unknown
        }
    }

    func close() { session.invalidateAndCancel() }

    func read(_ thread: String) async throws -> T3State {
        guard T3Server(userdata) == server, let name = thread.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) else { throw Stop.unknown }
        do {
            return try JSONDecoder().decode(Answer.self, from: try await get(Self.request("http", "api/orchestration/threads/\(name)/bounded", on: server, key: key))).projection
        } catch { throw Stop.unknown }
    }

    /// False when T3 said no. Throws when it said nothing: then the command may have worked.
    func dispatch(_ command: [String: Any]) async throws -> Bool {
        let request = String(UInt32.random(in: 1...UInt32.max)), socket = socket
        let frame: [String: Any] = ["_tag": "Request", "id": request, "tag": "orchestration.dispatchCommand", "payload": command, "headers": [String]()]
        guard let data = try? JSONSerialization.data(withJSONObject: frame) else { throw Stop.unknown }
        return try await inTime {
            // A socket doesn't end its wait by itself when the time is up.
            try await withTaskCancellationHandler {
                try await socket.send(.string(String(decoding: data, as: UTF8.self)))
                while true {
                    guard case .string(let text) = try await socket.receive() else { throw Stop.unknown }
                    if let isAccepted = try Self.outcome(of: request, in: Data(text.utf8)) { return isAccepted }
                }
            } onCancel: { socket.cancel() }
        }
    }

    /// Nil when it is about something else.
    private static func outcome(of request: String, in data: Data) throws -> Bool? {
        let received = try JSONSerialization.jsonObject(with: data)
        for one in received as? [[String: Any]] ?? [received as? [String: Any] ?? [:]] {
            if one["_tag"] as? String == "Defect" { throw Stop.unknown }
            guard one["_tag"] as? String == "Exit", one["requestId"] as? String == request else { continue }
            switch (one["exit"] as? [String: Any])?["_tag"] as? String {
            case "Success": return true
            case "Failure": return false
            default: throw Stop.unknown
            }
        }
        return nil
    }

    /// URLSession's own limit starts anew with every byte that comes in.
    private func inTime<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let limit = min(step, end - .now)
        guard limit > .zero else { throw Stop.unknown }
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { do { return try await work() } catch { throw Stop.unknown } }
            group.addTask {
                try? await Task.sleep(for: limit)
                throw Stop.unknown
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw Stop.unknown }
            return first
        }
    }

    private struct About: Decodable {
        let environmentId: String
        let orchestrationProtocolVersion: Int
    }
    private struct Answer: Decodable { let projection: T3State }

    private func get(_ request: URLRequest) async throws -> Data {
        let session = session
        let (data, response) = try await inTime { try await session.data(for: request) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Stop.unknown }
        return data
    }

    private static func request(_ scheme: String, _ path: String, on server: T3Server, key: String?) -> URLRequest {
        var request = URLRequest(url: URL(string: "\(scheme)://127.0.0.1:\(server.port)/\(path)")!)
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.setValue("2", forHTTPHeaderField: "x-t3-orchestration-protocol")
        return request
    }
}

/// Says when the socket is open, and follows no redirect: it could lead the key away from this Mac.
private final class Door: NSObject, URLSessionWebSocketDelegate {
    let opened: AsyncStream<Void>
    private let tell: AsyncStream<Void>.Continuation

    override init() { (opened, tell) = AsyncStream.makeStream() }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) { tell.yield() }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if task is URLSessionWebSocketTask { tell.finish() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}

/// What T3 0.1.18 says about a thread, as far as it counts here. When one of these is missing nothing is sent.
private struct T3State: Decodable {
    struct Turn: Equatable {
        let run, providerThread: String
    }
    /// A date that has to be named even when there is none.
    struct Moment: Decodable {
        let isSet: Bool
        init(from decoder: any Decoder) throws { isSet = !(try decoder.singleValueContainer().decodeNil()) }
    }
    struct Thread: Decodable {
        struct Model: Decodable { let instanceId: String }
        let archivedAt, deletedAt: Moment
        let activeProviderThreadId: String
        let modelSelection: Model
    }
    struct ProviderThread: Decodable {
        struct Native: Decodable { let nativeId: String }
        struct Task: Decodable {
            let kind: String
            let awaited, needsUserAction: Bool?
        }
        let id, driver, providerInstanceId: String
        let nativeThreadRef: Native?
        let pendingBackgroundTasks: [Task]
    }
    struct Run: Decodable {
        let id, status, userMessageId: String
        let ordinal: Int
        let providerThreadId: String?
    }
    struct Message: Decodable {
        let id, role, text: String
        let streaming: Bool
    }
    struct Step: Decodable { let type, status: String }
    struct State: Decodable { let status: String }
    struct Subagent: Decodable {
        let status: String
        let origin, childThreadId: String?

        // A separate T3 child can keep running after Claude has handed the parent back to the user.
        var runsIndependently: Bool {
            status == "running" && origin == "app_owned" && childThreadId?.isEmpty == false
        }
    }

    let thread: Thread
    let providerThreads: [ProviderThread]
    let runs: [Run]
    let messages: [Message]
    let turnItems: [Step]
    let subagents: [Subagent]
    let runtimeRequests: [State]

    func message(_ id: String) -> Message? { messages.first { $0.id == id } }
    func run(of message: String) -> Run? { runs.first { $0.userMessageId == message } }
    /// Not by counting: T3 leaves out the ones taken back.
    func run(before next: Run?) -> Run? { runs.filter { $0.ordinal < next?.ordinal ?? .max }.max { $0.ordinal < $1.ordinal } }

    /// The turn that ended with `reply`. Throws when an answer to it can't go out now.
    func turn(after reply: Reply, messageID: String, in live: Live) throws(ActionError) -> Turn {
        guard let provider = providerThreads.first(where: { $0.id == thread.activeProviderThreadId }), provider.driver == (live.codexNativeID == nil ? "claudeAgent" : "codex"),
              provider.nativeThreadRef?.nativeId == (live.codexNativeID ?? live.sessionID), provider.providerInstanceId == thread.modelSelection.instanceId else { throw .moved }
        guard !thread.archivedAt.isSet, !thread.deletedAt.isSet, !isAtWork(provider),
              !runtimeRequests.contains(where: { !["resolved", "expired", "cancelled"].contains($0.status) }) else { throw .notReady }
        if live.codexNativeID != nil {
            guard let last = messages.last, last.role == "assistant", !last.streaming, last.id == messageID,
                  let run = run(before: nil), run.status == "completed", run.providerThreadId == provider.id else { throw .askChanged }
            return Turn(run: run.id, providerThread: provider.id)
        }
        // Claude's message can have several texts, each a message here. Of a turn it began by itself T3 can know only the line in the transcript.
        let item = "message:provider:claudeAgent:native-item:"
        guard let last = messages.last, last.role == "assistant", !last.streaming, last.id.hasPrefix("\(item)\(messageID)%3Atext%3A") || last.id == item + reply.id,
              let run = run(before: nil) else { throw .askChanged }
        return Turn(run: run.id, providerThread: provider.id)
    }

    private func isAtWork(_ provider: ProviderThread) -> Bool {
        let active = ["pending", "running", "waiting"]
        return runs.contains { !["completed", "interrupted", "failed", "cancelled", "rolled_back"].contains($0.status) }
            || provider.pendingBackgroundTasks.contains { !["command", "monitor"].contains($0.kind) || $0.awaited == true || $0.needsUserAction == true }
            || subagents.contains { active.contains($0.status) && !$0.runsIndependently }
            || turnItems.contains { $0.type == "dynamic_tool" && active.contains($0.status) }
    }
}
#endif
