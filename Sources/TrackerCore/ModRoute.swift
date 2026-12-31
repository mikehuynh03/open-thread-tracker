#if !os(Windows)
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

/// Sessions of Claude Code in any terminal that run the plugin in `claude-mod`. It and the app meet in a folder of files, which `claude-mod/hooks/register.ts` lists.
public struct ModRoute: AnswerRoute {
    private struct Ready: Decodable { let token: String }
    private struct Answer: Encodable { let reply, text: String, until: Double }
    private struct Result: Decodable { let outcome: String }

    private let folder: URL
    private let limits: (claim: Double, sent: Double, result: Double)

    /// `limits` says how many seconds after a tap the plugin has to take the answer, Claude to let it in, and the plugin to say how it went.
    public init(folder: URL, limits: (claim: Double, sent: Double, result: Double) = (3, 5, 8)) {
        self.folder = folder
        self.limits = limits
    }

    /// Makes the folder his alone, and clears what a crash left. A session that is still open puts its own file back at once.
    public func makeFolder() throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        for file in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let name = file.lastPathComponent
            guard isID(String(name.prefix(36))), name.contains(#/\.(?:(?:ready|answer|taken|result)\.json|new)$/#) else { continue }
            let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            // It removes no folder.
            if let changed, changed < .now.addingTimeInterval(-60) { unlink(file.path) }
        }
    }

    /// The target is the plugin's token: a new one each time the session is free, and good for one answer.
    public func ready(among live: [Live]) -> [String: String] {
        guard isPrivate else { return [:] }
        return live.filter { $0.otherApp?.link?.scheme != "t3code" }.reduce(into: [:]) { $0[$1.sessionID] = token(of: $1.sessionID) }
    }

    public func send(_ text: String, to live: Live, target: String, reply: Reply, recheck: @Sendable () async throws -> Void) async throws {
        let session = live.sessionID
        guard isPrivate, !reply.id.isEmpty else { throw ActionError.notReady }
        guard token(of: session) == target else { throw ActionError.askChanged }
        try await recheck()

        // The names hold a new id, so another tracker can't take this one back or write over it.
        let base = "\(session).\(target).\(UUID().uuidString.lowercased())"
        let answer = path("\(base).answer.json"), result = path("\(base).result.json"), draft = path("\(base).new")
        defer { unlink(result) }
        do {
            let until = Date.now.addingTimeInterval(limits.sent).timeIntervalSince1970 * 1000
            try JSONEncoder().encode(Answer(reply: reply.id, text: text, until: until)).write(to: URL(filePath: draft))
        } catch {
            unlink(draft)
            throw ActionError.notReady
        }
        guard rename(draft, answer) == 0 else {
            unlink(draft)
            throw ActionError.notReady
        }

        let start = ContinuousClock.now
        var mayBeTaken = false
        while true {
            if let data = read(result), let result = try? JSONDecoder().decode(Result.self, from: data) {
                switch result.outcome {
                case "sent": return
                case "refused": throw ActionError.notReady
                default: throw ActionError.notConfirmed
                }
            }
            let waited = start.duration(to: .now)
            if !mayBeTaken, waited >= .seconds(limits.claim) || Task.isCancelled {
                // The plugin takes it with a rename, so only one of the two can have it.
                if unlink(answer) == 0 {
                    // Nobody is there. A plugin that was only slow puts its file back.
                    if token(of: session) == target { unlink(path("\(session).ready.json")) }
                    throw ActionError.notReady
                }
                mayBeTaken = true
            }
            if waited >= .seconds(limits.result) || Task.isCancelled { throw ActionError.notConfirmed }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func path(_ name: String) -> String { folder.appending(path: name).path }

    private func token(of session: String) -> String? {
        guard isID(session), let data = read(path("\(session).ready.json")),
              let token = try? JSONDecoder().decode(Ready.self, from: data).token, isID(token) else { return nil }
        return token
    }

    private var isPrivate: Bool {
        var info = stat()
        return lstat(folder.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid() && info.st_mode & 0o077 == 0
    }

    /// Only a small plain file of his.
    private func read(_ path: String) -> Data? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size < 1024 else { return nil }
        return FileManager.default.contents(atPath: path)
    }
}

/// Both ids become part of a file name.
private func isID(_ text: String) -> Bool {
    text.wholeMatch(of: #/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/#) != nil
}
#endif
