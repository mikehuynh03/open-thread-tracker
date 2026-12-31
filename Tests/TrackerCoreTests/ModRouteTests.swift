#if !os(Windows)
import Foundation
import Synchronization
import Testing
@testable import TrackerCore

private let session = "0b85d9aa-1111-4222-8333-444455556666"
private let reply = Reply(id: "36fe4d00-1111-4222-8333-444455556666", at: .now, forYou: nil)

private func live(_ id: String = session) -> Live {
    Live(sessionID: id, status: .idle, spot: .app(OtherApp(app: nil, link: nil)), project: "/p")
}

/// The folder, and the plugin's side of it.
private struct Mod {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker answers \(UUID().uuidString)")
    let token = UUID().uuidString.lowercased()

    init(_ limits: (claim: Double, sent: Double, result: Double) = (0.3, 0.5, 0.8), isReady: Bool = true) throws {
        self.limits = limits
        try route.makeFolder()
        if isReady { try show(token) }
    }

    let limits: (claim: Double, sent: Double, result: Double)
    var route: ModRoute { ModRoute(folder: folder, limits: limits) }
    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
    var answer: String? { names.first { $0.hasSuffix(".answer.json") } }

    func show(_ token: String, for session: String = session) throws {
        try Data(#"{"token":"\#(token)"}"#.utf8).write(to: folder.appending(path: "\(session).ready.json"))
    }

    func send(_ text: String = "yes", target: String? = nil, recheck: @Sendable () throws -> Void = {}) async -> ActionError? {
        do { try await route.send(text, to: live(), target: target ?? token, reply: reply, recheck: recheck) } catch { return error as? ActionError }
        return nil
    }

    /// Claims the next answer the way the plugin does, and gives back what is in it.
    @discardableResult
    func claim(outcome: String?) async throws -> [String: Any]? {
        for _ in 0..<400 {
            if let answer {
                let taken = folder.appending(path: answer.replacing(".answer.", with: ".taken."))
                guard rename(folder.appending(path: answer).path, taken.path) == 0 else { return nil }
                let body = try JSONSerialization.jsonObject(with: Data(contentsOf: taken)) as? [String: Any]
                try FileManager.default.removeItem(at: taken)
                if let outcome { try Data(#"{"outcome":"\#(outcome)"}"#.utf8).write(to: folder.appending(path: answer.replacing(".answer.", with: ".result."))) }
                return body
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }
}

@Test func aSessionIsReadyWithTheTokenOfItsPlugin() throws {
    let mod = try Mod()
    #expect(mod.route.ready(among: [live(), live("1b85d9aa-1111-4222-8333-444455556666")]) == [session: mod.token])
}

@Test func aFileThatIsNotThePluginsMakesNothingReady() throws {
    let mod = try Mod(isReady: false)
    let file = mod.folder.appending(path: "\(session).ready.json")
    #expect(mod.route.ready(among: [live()]).isEmpty)
    for text in ["", "{", #"{"token":"../../x"}"#, #"{"token":""}"#] {
        try Data(text.utf8).write(to: file)
        #expect(mod.route.ready(among: [live()]).isEmpty)
    }
    try FileManager.default.removeItem(at: file)
    let elsewhere = mod.folder.appending(path: "elsewhere")
    try Data(#"{"token":"\#(mod.token)"}"#.utf8).write(to: elsewhere)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
    #expect(mod.route.ready(among: [live()]).isEmpty)
    try mod.show(mod.token, for: "x")
    #expect(mod.route.ready(among: [live("x"), live("../x")]).isEmpty)
}

@Test func aFolderOthersCanReachIsNotUsed() async throws {
    let mod = try Mod()
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mod.folder.path)
    #expect(mod.route.ready(among: [live()]).isEmpty)
    #expect(await mod.send() == .notReady)
    try mod.route.makeFolder()
    #expect(mod.route.ready(among: [live()]) == [session: mod.token])
    #expect(ModRoute(folder: mod.folder.appending(path: "missing")).ready(among: [live()]).isEmpty)
}

@Test func anAnswerIsSentOnceThePluginSaysSo() async throws {
    let mod = try Mod()
    let before = Date.now
    async let claimed = mod.claim(outcome: "sent")
    #expect(await mod.send("ja, \"gern\" 👍") == nil)
    let body = try #require(try await claimed)
    #expect(body["text"] as? String == "ja, \"gern\" 👍")
    #expect(body["reply"] as? String == reply.id)
    let until = try #require(body["until"] as? Double) / 1000 - before.timeIntervalSince1970
    #expect(until > 0.49 && until < 0.8)
    #expect(mod.names == ["\(session).ready.json"])
}

@Test func theAnswerIsNamedAfterItsSessionAndToken() async throws {
    let mod = try Mod()
    let sending = Task { await mod.send() }
    while mod.answer == nil { try await Task.sleep(for: .milliseconds(5)) }
    #expect(mod.answer?.hasPrefix("\(session).\(mod.token).") == true)
    try await mod.claim(outcome: "sent")
    #expect(await sending.value == nil)
}

@Test func anAnswerNobodyTookIsTakenBack() async throws {
    let mod = try Mod()
    #expect(await mod.send() == .notReady)
    // Also without its ready file: the session doesn't run the plugin any more.
    #expect(mod.names.isEmpty)
}

@Test func aNewerTokenStaysWhenAnAnswerIsTakenBack() async throws {
    let mod = try Mod()
    let sending = Task { await mod.send() }
    while mod.answer == nil { try await Task.sleep(for: .milliseconds(5)) }
    let newer = UUID().uuidString.lowercased()
    try mod.show(newer)
    #expect(await sending.value == .notReady)
    #expect(mod.route.ready(among: [live()]) == [session: newer])
}

@Test func onlyAPlainRefusalMeansNotSent() async throws {
    for (outcome, error) in [("refused", ActionError.notReady), ("unknown", .notConfirmed), ("else", .notConfirmed), (nil, .notConfirmed)] {
        let mod = try Mod()
        async let claimed = mod.claim(outcome: outcome)
        #expect(await mod.send() == error)
        #expect(try await claimed != nil)
        #expect(mod.names == ["\(session).ready.json"])
    }
}

@Test func anAnswerForAnotherMomentIsNeverWritten() async throws {
    let mod = try Mod()
    let checks = Mutex(0)
    #expect(await mod.send(target: UUID().uuidString.lowercased(), recheck: { checks.withLock { $0 += 1 } }) == .askChanged)
    #expect(checks.withLock { $0 } == 0)
    #expect(await mod.send(recheck: { throw ActionError.moved }) == .moved)
    #expect(mod.names == ["\(session).ready.json"])
    try FileManager.default.removeItem(at: mod.folder.appending(path: "\(session).ready.json"))
    #expect(await mod.send() == .askChanged)
    #expect(mod.names.isEmpty)
}

@Test func twoTrackersDoNotTouchEachOthersAnswer() async throws {
    let mod = try Mod()
    let first = Task { await mod.send("first") }
    while mod.answer == nil { try await Task.sleep(for: .milliseconds(5)) }
    #expect(try await mod.claim(outcome: nil)?["text"] as? String == "first")
    // The plugin has used the token up, so nobody takes the second one.
    #expect(await mod.send("second") == .notReady)
    #expect(await first.value == .notConfirmed)
}

@Test func takingBackAndClaimingNeverBothWin() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        for round in 0..<60 {
            group.addTask {
                let mod = try Mod((0.1, 0.2, 0.4))
                let sending = Task { await mod.send() }
                while mod.answer == nil { try await Task.sleep(for: .milliseconds(1)) }
                try await Task.sleep(for: .milliseconds(85 + round / 2))
                let isClaimed = try await mod.claimNow()
                #expect(await sending.value == (isClaimed ? nil : .notReady))
                try FileManager.default.removeItem(at: mod.folder)
            }
        }
        try await group.waitForAll()
    }
}

private extension Mod {
    func claimNow() async throws -> Bool {
        answer == nil ? false : try await claim(outcome: "sent") != nil
    }
}

@Test func aCancelledSendTakesItsAnswerBack() async throws {
    let mod = try Mod((5, 6, 7))
    let sending = Task { await mod.send() }
    while mod.answer == nil { try await Task.sleep(for: .milliseconds(5)) }
    sending.cancel()
    #expect(await sending.value == .notReady)
    #expect(mod.answer == nil)
}

@Test func makingTheFolderClearsOldLeftovers() throws {
    let mod = try Mod()
    let old = mod.folder.appending(path: "\(session).x.y.answer.json"), new = mod.folder.appending(path: "\(session).x.z.answer.json")
    let notes = mod.folder.appending(path: "notes.answer.json"), more = mod.folder.appending(path: "\(session).notes.txt"), folder = mod.folder.appending(path: "\(session).z.answer.json")
    for file in [old, new, notes, more] { try Data("{}".utf8).write(to: file) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    for file in [old, notes, more, folder] { try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-90)], ofItemAtPath: file.path) }
    try mod.route.makeFolder()
    // What isn't ours stays.
    #expect(mod.names == ["\(session).x.z.answer.json", "\(session).ready.json", "\(session).z.answer.json", "\(session).notes.txt", "notes.answer.json"].sorted())
    #expect(try FileManager.default.attributesOfItem(atPath: mod.folder.path)[.posixPermissions] as? Int == 0o700)
}
#endif
