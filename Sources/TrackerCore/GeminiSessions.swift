import Foundation
import Synchronization

/// Gemini CLI's own files, and which of its sessions is in which terminal. Read only.
///
/// Gemini holds no lock and names no process. But every process writes what he types into the project's `logs.json`, under one id that stays the same
/// after `/clear` and `/resume`. That is a *run* here. A new session has the id of the run it began in.
final class GeminiSessions: Sendable {
    typealias Found = (facts: Facts, pid: Int32?, status: ClaudeStatus?)

    private struct File {
        let url: URL
        /// `session-<time>-<the first 8 of the id>`, as `.json` or `.jsonl`.
        let name, shortID: String

        init?(_ url: URL) {
            self.url = url
            name = url.deletingPathExtension().lastPathComponent
            shortID = String(name.suffix(8))
            guard ["json", "jsonl"].contains(url.pathExtension), name.hasPrefix("session-"), name.count > 24 else { return nil }
        }
    }
    private struct Read {
        let stamp: Refresher.Stamp
        let transcript: GeminiTranscript
        let prompts: [GeminiTranscript.Prompt]
        /// Where the next line begins. Zero for a file that is written anew each time.
        let offset: UInt64
        /// It can't be read now, so this is what it was before.
        var isOutdated = false

        init(_ stamp: Refresher.Stamp, _ transcript: GeminiTranscript, offset: UInt64 = 0) {
            (self.stamp, self.transcript, prompts, self.offset) = (stamp, transcript, transcript.prompts, offset)
        }
    }
    private struct Run {
        var entries: [(at: Date, text: String)] = []
    }
    private struct Logs {
        var stamp: Refresher.Stamp?
        var runs: [String: Run] = [:]
        /// When he wrote which text, in any run.
        var times: [String: [Date]] = [:]
        var isOutdated = false
    }
    private struct Project {
        /// Nil for one of an old Gemini, which didn't say whose folder it is.
        var folder: String?
        var rootStamp: Refresher.Stamp?
        var chatsStamp: Refresher.Stamp?
        var files: [File] = []
        var read: [URL: Read] = [:]
        /// What could not be read, as it was then.
        var failed: [URL: Refresher.Stamp] = [:]
        var logs = Logs()
    }
    private struct Known {
        var stamp: Refresher.Stamp?
        var projects: [URL: Project] = [:]
    }

    /// Gemini reads a whole file into memory too, but this looks every few seconds.
    private static let largest: Int64 = 64 << 20

    private let home: URL
    private let known = Mutex(Known())

    /// `home` is the folder that has `.gemini` in it.
    init(home: URL) { self.home = home }

    static func isInteractive(_ arguments: [String]) -> Bool { GeminiArguments(arguments).isInteractive }

    /// `--resume` also takes a number in a list, and `latest`. Neither may stand for a session.
    static func isValidID(_ id: String) -> Bool { id.wholeMatch(of: /[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/) != nil }

    /// The sessions in the given terminals, and the closed ones that changed in the last 8 days. A session that may be open somewhere is left out.
    func read(terminals: [AgentProcess], now: Date) throws -> [Found] {
        try known.withLock { known in
            try list(&known)
            let ours = terminals.filter(isAtHome)
            let isPlaceMissing = ours.contains { $0.folder == nil }
            var open: [Found] = [], closed: [Found] = []
            for url in known.projects.keys.sorted(by: { $0.path < $1.path }) {
                guard let folder = known.projects[url]?.folder else { continue }
                let here = ours.filter { $0.folder.map { isSame($0, folder) } ?? false }
                let (sessions, isWhole) = refresh(&known.projects[url]!, at: url, for: here, now: now)
                let match = self.match(here, sessions, known.projects[url]!)
                for (pid, id) in match.open {
                    guard let session = sessions[id], let facts = session.transcript.facts(in: folder), let one = here.first(where: { $0.pid == pid }) else { continue }
                    open.append((facts, pid, session.isOutdated ? nil : session.transcript.status(since: one.process.startedAt)))
                }
                guard match.isComplete, isWhole, !isPlaceMissing else { continue }
                let oldest = now.addingTimeInterval(-8 * 24 * 3600)
                for (id, session) in sessions where !match.held.contains(id) && !session.isOutdated && session.stamp.changedAt >= oldest {
                    guard wasTyped(id, session.prompts, known.projects[url]!.logs), let facts = session.transcript.facts(in: folder) else { continue }
                    closed.append((facts, nil, nil))
                }
            }
            // One that lies in two projects can be resumed from either, so nobody knows which it is.
            let counts = Dictionary((open + closed).map { ($0.facts.sessionID, 1) }, uniquingKeysWith: +)
            return (open + closed).filter { counts[$0.facts.sessionID] == 1 }.sorted { $0.facts.sessionID < $1.facts.sessionID }
        }
    }

    /// Whether its data is here. `GEMINI_CLI_HOME` can put it elsewhere.
    private func isAtHome(_ one: AgentProcess) -> Bool {
        guard let other = one.process.environment["GEMINI_CLI_HOME"], !other.isEmpty else { return true }
        let path = isAbsolute(other) ? other : (one.folder ?? "") + "/" + other
        return isSame(realPath(path) ?? path, realPath(home.path) ?? home.path)
    }

    // MARK: Who is where

    /// `held` are all that may be open. Unless it `isComplete`, any other one may be too.
    private func match(_ terminals: [AgentProcess], _ sessions: [String: Read], _ project: Project) -> (open: [Int32: String], held: Set<String>, isComplete: Bool) {
        let runs = project.logs.runs
        let shortIDs = Set(project.files.map(\.shortID))
        // A process makes its first session while it starts, which takes a while on a busy machine.
        var own = Dictionary(uniqueKeysWithValues: terminals.map { one in
            (one.pid, Set(runs.keys.filter { sessions[$0]?.transcript.startedAt.map { (-2...60).contains($0.timeIntervalSince(one.process.startedAt)) } ?? false }))
        })
        // One that began before the other terminal did can't be in that one.
        for _ in terminals {
            for (pid, its) in own {
                let only = its.filter { run in !own.contains { $0.key != pid && $0.value.contains(run) } }
                if only.count == 1, its.count > 1 { own[pid] = only }
            }
        }
        /// A run that began by resuming has no session of its own.
        func hasOwn(_ run: String) -> Bool { shortIDs.contains(String(run.prefix(8))) }

        func isShared(_ run: String) -> Bool { own.values.count { $0.contains(run) } > 1 }

        var open: [Int32: String] = [:], isComplete = true
        for one in terminals {
            let start = one.process.startedAt.addingTimeInterval(-1)
            let since = runs.filter { $0.value.entries.first.map { $0.at >= start } ?? false }
            let own = own[one.pid] ?? []
            let orphans = since.filter { !hasOwn($0.key) }
            let resume = GeminiArguments(GeminiArguments.own(of: one.arguments)).resume

            var current: String?
            if let run = own.first {
                // Two that began at the same time can't be told apart.
                if own.count == 1, !isShared(run) { current = session(of: runs[run]!, sessions) }
            } else if let resume, let first = resumed(resume, by: one, sessions, project) {
                let its = orphans.values.filter { begins($0, in: first, sessions) }
                if its.count == 1 { current = session(of: its[0], sessions) } else if orphans.isEmpty { current = first }
            } else if resume == nil, orphans.isEmpty {
                // He hasn't written anything in it yet.
                continue
            }
            if let current { open[one.pid] = current } else { isComplete = false }
        }
        let held = Set(open.values)
        // One that is open twice has no single place.
        let twice = held.filter { id in open.values.count { $0 == id } > 1 }
        return (open.filter { !twice.contains($0.value) }, held, isComplete)
    }

    /// The session `--resume` took. `latest` is the one that began last.
    private func resumed(_ resume: GeminiArguments.Resume, by one: AgentProcess, _ sessions: [String: Read], _ project: Project) -> String? {
        switch resume {
        case .unclear: return nil
        case .id(let id): return sessions[id] == nil ? nil : id
        case .latest:
            let before = sessions.compactMap { id, read in read.transcript.startedAt.map { (id: id, at: $0) } }
                .filter { $0.at < one.process.startedAt && sessions[$0.id]?.prompts.isEmpty == false }
            return before.max { $0.at < $1.at }?.id
        }
    }

    /// The one its last known message went to, unless it has gone to another one since.
    private func session(of run: Run, _ sessions: [String: Read]) -> String? {
        for entry in run.entries.reversed() {
            if isLeaving(entry.text) { return nil }
            if let id = session(with: entry, sessions) { return id }
        }
        return nil
    }

    private func begins(_ run: Run, in id: String, _ sessions: [String: Read]) -> Bool {
        for entry in run.entries {
            if isLeaving(entry.text) { return false }
            if let first = session(with: entry, sessions) { return first == id }
        }
        return false
    }

    private func session(with entry: (at: Date, text: String), _ sessions: [String: Read]) -> String? {
        var same: [String] = [], near: [String] = []
        for (id, read) in sessions {
            let there = read.prompts.filter { isJustAfter($0.at, entry.at) }
            if !there.isEmpty { near.append(id) }
            if there.contains(where: { $0.texts.contains(entry.text) }) { same.append(id) }
        }
        // A file he names with `@` comes into the message itself.
        if same.isEmpty, near.count == 1, entry.text.contains("@") { return near[0] }
        return same.count == 1 ? same[0] : nil
    }

    /// Whether he typed in it. `gemini -p` and editors leave sessions too, and those say nothing about a run that still goes on.
    private func wasTyped(_ id: String, _ prompts: [GeminiTranscript.Prompt], _ logs: Logs) -> Bool {
        logs.runs[id] != nil || prompts.contains { one in
            one.texts.contains { logs.times[$0]?.contains { isJustAfter(one.at, $0) } ?? false }
        }
    }

    // MARK: Reading

    private func list(_ known: inout Known) throws {
        let folder = home.appending(path: ".gemini/tmp")
        guard let stamp = Refresher.Stamp(folder) else {
            guard isMissing(folder) else { throw CocoaError(.fileReadUnknown) }
            known = Known()
            return
        }
        if known.stamp != stamp || !stamp.isSettled {
            let inside = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            known.projects = Dictionary(uniqueKeysWithValues: inside.map { ($0, known.projects[$0] ?? Project()) })
            known.stamp = stamp
        }
        for url in known.projects.keys {
            let marker = url.appending(path: ".project_root")
            let stamp = Refresher.Stamp(marker)
            if stamp == known.projects[url]?.rootStamp, stamp?.isSettled == true { continue }
            known.projects[url]?.folder = nil
            known.projects[url]?.rootStamp = nil
            guard let stamp, let text = try? String(contentsOf: marker, encoding: .utf8) else { continue }
            let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if isAbsolute(path) {
                known.projects[url]?.folder = realPath(path) ?? path
                known.projects[url]?.rootStamp = stamp
            }
        }
    }

    /// The sessions by id. Not whole when something could not be read, because that could be the one a terminal shows.
    private func refresh(_ project: inout Project, at url: URL, for terminals: [AgentProcess], now: Date) -> (sessions: [String: Read], isWhole: Bool) {
        // The log before the sessions, because Gemini writes them in that order.
        readLogs(&project.logs, url.appending(path: "logs.json"))
        var isWhole = !project.logs.isOutdated

        let chats = url.appending(path: "chats")
        let stamp = Refresher.Stamp(chats)
        if stamp == nil, isMissing(chats) {
            (project.files, project.read, project.chatsStamp) = ([], [:], nil)
        } else if stamp != project.chatsStamp || stamp?.isSettled != true {
            // Those of its helpers lie in folders in here.
            if let inside = try? FileManager.default.contentsOfDirectory(at: chats, includingPropertiesForKeys: nil) {
                (project.files, project.chatsStamp) = (inside.compactMap(File.init), stamp)
                let urls = Set(project.files.map(\.url))
                project.read = project.read.filter { urls.contains($0.key) }
                project.failed = project.failed.filter { urls.contains($0.key) }
            } else {
                isWhole = false
            }
        }

        let oldest = (terminals.map(\.process.startedAt) + [now.addingTimeInterval(-8 * 24 * 3600)]).min()!
        let wanted = self.wanted(by: terminals, in: project.files)
        var sessions: [String: Read] = [:]
        for file in project.files {
            guard let stamp = Refresher.Stamp(file.url) else {
                if !isMissing(file.url) { isWhole = false }
                project.read[file.url] = nil
                continue
            }
            guard stamp.changedAt >= oldest || wanted.contains(file.url) else {
                project.read[file.url] = nil
                continue
            }
            if project.read[file.url]?.stamp != stamp || project.read[file.url]?.isOutdated == true {
                if let new = autoreleasepool(invoking: { read(file, stamp, after: project.read[file.url]) }) {
                    project.read[file.url] = new
                    project.failed[file.url] = nil
                } else {
                    // Retry even an unchanged file: it may have become readable again.
                    if project.failed[file.url] == stamp, now.timeIntervalSince(stamp.changedAt) > 10 { continue }
                    isWhole = false
                    project.read[file.url]?.isOutdated = true
                    project.failed[file.url] = stamp
                }
            }
            guard let read = project.read[file.url], let id = read.transcript.id, Self.isValidID(id), !read.transcript.isChild else { continue }
            // A newer Gemini goes on with a `.json` in a `.jsonl` beside it.
            if let other = sessions[id], (other.stamp.changedAt, other.offset) > (read.stamp.changedAt, read.offset) { continue }
            sessions[id] = read
        }
        return (sessions, isWhole)
    }

    /// The files that were resumed, however old they are.
    private func wanted(by terminals: [AgentProcess], in files: [File]) -> Set<URL> {
        var wanted: Set<URL> = []
        for one in terminals {
            switch GeminiArguments(GeminiArguments.own(of: one.arguments)).resume {
            case .id(let id): wanted.formUnion(files.filter { $0.shortID == id.prefix(8) }.map(\.url))
            case .latest:
                // The time in the name is that of the beginning, in UTC and without the seconds.
                let start = "session-" + one.process.startedAt.formatted(Date.ISO8601FormatStyle()).prefix(16).replacing(":", with: "-")
                wanted.formUnion(files.filter { $0.name.prefix(start.count) <= start }.sorted { $0.name > $1.name }.prefix(20).map(\.url))
            case .unclear, nil: break
            }
        }
        return wanted
    }

    private func read(_ file: File, _ stamp: Refresher.Stamp, after previous: Read?) -> Read? {
        guard stamp.size <= Self.largest else { return nil }
        guard file.url.pathExtension == "jsonl" else {
            return (try? Data(contentsOf: file.url)).flatMap(GeminiTranscript.init(json:)).map { Read(stamp, $0) }
        }
        guard let handle = try? FileHandle(forReadingFrom: file.url) else { return nil }
        defer { try? handle.close() }
        var transcript = GeminiTranscript(), offset: UInt64 = 0
        // An offset comes right after a newline, or the file is another one.
        if let previous, previous.offset > 0, previous.stamp.size < stamp.size, (try? handle.seek(toOffset: previous.offset - 1)) != nil,
           (try? handle.read(upToCount: 1)) == Data([0x0A]) {
            (transcript, offset) = (previous.transcript, previous.offset)
        }
        guard let end = try? forEachLine(of: handle, from: offset, { line, _ in transcript.add(line: line) }), transcript.id != nil else { return nil }
        return Read(stamp, transcript, offset: end)
    }

    private func readLogs(_ logs: inout Logs, _ file: URL) {
        guard let stamp = Refresher.Stamp(file) else {
            if isMissing(file) { logs = Logs() } else { logs.isOutdated = true }
            return
        }
        guard logs.stamp != stamp || logs.isOutdated else { return }
        guard stamp.size <= Self.largest, let data = try? Data(contentsOf: file), let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            logs.isOutdated = true
            return
        }
        logs = Logs(stamp: stamp)
        for entry in entries {
            guard let id = entry.sessionId, let at = time(entry.timestamp), let text = entry.message?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            logs.runs[id, default: Run()].entries.append((at, text))
            logs.times[text, default: []].append(at)
        }
    }
}

private struct Entry: Decodable { let sessionId, timestamp, message: String? }

/// Gemini writes a message into the log, prepares it, and then adds it to the session.
private func isJustAfter(_ prompt: Date, _ logged: Date) -> Bool { (-0.1...5).contains(prompt.timeIntervalSince(logged)) }

/// After these he may be in another session. Gemini also takes the beginning of a command.
private func isLeaving(_ text: String) -> Bool {
    guard text.hasPrefix("/"), let command = text.split(whereSeparator: \.isWhitespace).first?.lowercased(), command.count > 1 else { return false }
    return ["/clear", "/new", "/resume", "/chat"].contains { $0.hasPrefix(command) }
}

private func isSame(_ one: String, _ other: String) -> Bool {
    let (one, other) = (folders(in: one), folders(in: other))
    return one.count == other.count && zip(one, other).allSatisfy(isSameFolder)
}
