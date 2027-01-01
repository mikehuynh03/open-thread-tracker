import Foundation
import Synchronization

/// How much too late the start of a process can be given. macOS leaves out the parts of a second, and Linux counts from a start of the computer that is as rough.
#if os(macOS)
private let early = 0.0
#else
private let early = 1.0
#endif

/// The sessions of OpenCode's terminal program, from its database and its log. Read only.
/// Nothing says which session a terminal shows. The log says in which one a process last got a message, and the command line which one it opened with.
final class OpenCodeSessions: Sendable {
    /// Without a `pid` the session is surely closed. Without a `status` it can't be told.
    typealias Found = [(facts: Facts, pid: Int32?, status: ClaudeStatus?)]

    private struct Digest {
        /// What it was made from.
        let row: OpenCodeStore.Row
        let last: OpenCodeStore.Message?
        let facts: Facts
    }
    private struct Kept {
        var log = OpenCodeLog()
        var digests: [String: Digest] = [:]
        var stamps: [Refresher.Stamp?] = []
        var terminals: [AgentProcess] = []
        var found: Found?
        var foundAt = Date.distantPast
    }
    /// What a terminal is in, and whether the log could tell it.
    private struct Match {
        let row: OpenCodeStore.Row
        let run: OpenCodeLog.Run?
    }

    private let database, log: URL
    private let kept = Mutex(Kept())

    /// `home` is his own folder. `dataDirectory` is for when OpenCode keeps its data elsewhere.
    init(home: URL, dataDirectory: URL? = nil) {
        let data = dataDirectory ?? Self.dataDirectory(home: home, environment: [:])
        database = data.appending(path: "opencode.db")
        log = data.appending(path: "log/opencode.log")
    }

    /// By OpenCode's own rule, which is the same on every system.
    static func dataDirectory(home: URL, environment: [String: String]) -> URL {
        let data = environment["XDG_DATA_HOME"].flatMap { isAbsolute($0) ? URL(filePath: $0) : nil } ?? home.appending(path: ".local/share")
        return data.appending(path: "opencode")
    }

    /// Whether he sits in front of it. `arguments` come after the program or its script.
    static func isInteractive(_ arguments: [String]) -> Bool { OpenCodeArguments(arguments).isInteractive }

    /// Whether it can stand in `opencode --session <id>` as it is.
    static func isValidID(_ id: String) -> Bool { id.wholeMatch(of: /ses_[0-9A-Za-z]{1,64}/) != nil }

    /// `terminals` has to be a complete and fresh list: a session of one that isn't in it looks closed.
    func read(terminals: [AgentProcess], now: Date) throws -> Found {
        // A terminal using a different store is still navigable, but its directory
        // and start time must never associate it with a session from this database.
        let local = terminals.filter { terminal in
            let env = terminal.process.environment
            guard env["OPENCODE_DB"]?.isEmpty != false else { return false }
            guard let xdg = env["XDG_DATA_HOME"], isAbsolute(xdg) else { return true }
            let expected = URL(filePath: xdg).appending(path: "opencode/opencode.db")
            return expected.standardizedFileURL == database.standardizedFileURL
        }
        return try kept.withLock { kept in
            // The files before their contents. What comes in between is then read again the next time.
            let journal = URL(filePath: database.path + "-wal")
            let stamps = [database, journal, log].map(Refresher.Stamp.init)
            guard stamps[0] != nil else {
                guard isMissing(database) else { throw LiveSessionsError.unreadable }
                kept = Kept()
                return []
            }
            let oldest = now.addingTimeInterval(-8 * 24 * 3600)
            if let found = kept.found, stamps == kept.stamps, local == kept.terminals, now >= kept.foundAt, now.timeIntervalSince(kept.foundAt) < 3600 {
                return found.filter { $0.pid != nil || $0.facts.lastMessageAt >= oldest }
            }
            kept.found = nil
            try kept.log.read(log)
            let store = try OpenCodeStore(database, hasLog: stamps[1] != nil)
            let (found, isSettled) = try find(local, in: store, since: oldest, now: now, &kept)
            // Without a journal SQLite was told that nobody writes. An OpenCode may have begun to in the meantime.
            guard stamps[1] != nil || [database, journal].map(Refresher.Stamp.init) == Array(stamps[..<2]) else { throw LiveSessionsError.unreadable }
            if isSettled, stamps.allSatisfy({ $0?.isSettled ?? true }) { (kept.found, kept.stamps, kept.terminals, kept.foundAt) = (found, stamps, local, now) }
            return found
        }
    }

    /// `isSettled` is false when time alone can change the answer.
    private func find(_ terminals: [AgentProcess], in store: OpenCodeStore, since oldest: Date, now: Date, _ kept: inout Kept) throws -> (found: Found, isSettled: Bool) {
        let recent = try store.sessions(since: oldest, limit: 200)
        let (matches, held) = try match(terminals, kept.log.runs, in: store)
        var digests: [String: Digest] = [:]
        var found: Found = []
        var isSettled = true

        for one in terminals {
            guard let match = matches[one.pid] else { continue }
            let digest = try self.digest(of: match.row, in: store, before: kept.digests)
            digests[match.row.id] = digest
            // What a crashed OpenCode left open doesn't run in the one that took it up.
            let isOwn = digest.last.map { $0.createdAt >= one.process.startedAt.addingTimeInterval(-early) } ?? false
            let progress = isOwn ? progress(of: digest, now: now) : .ended
            if progress == .between { isSettled = false }
            let status: ClaudeStatus? = progress == .ended ? .idle : try self.status(of: digest, match.run, in: store)
            found.append((digest.facts, one.pid, status))
        }

        // Going to another session leaves no trace, so a terminal can show any of its project.
        if let held {
            for row in recent where !row.isArchived && !held.sessions.contains(row.id) && !held.projects.contains(row.project) {
                let digest = try self.digest(of: row, in: store, before: kept.digests)
                digests[row.id] = digest
                let progress = progress(of: digest, now: now)
                if progress == .between { isSettled = false }
                // One that stands open has crashed, or runs where this can't see it.
                guard progress == .ended, digest.facts.lastHumanAt != nil else { continue }
                found.append((digest.facts, nil, nil))
            }
        }
        kept.digests = digests
        found.sort { ($0.facts.sessionID, $0.pid ?? 0) < ($1.facts.sessionID, $1.pid ?? 0) }
        return (found, isSettled)
    }

    // MARK: Which terminal has which session

    /// `held` has all that isn't surely closed, and is nil when that can be any session.
    private func match(_ terminals: [AgentProcess], _ runs: [String: OpenCodeLog.Run], in store: OpenCodeStore) throws -> (matches: [Int32: Match], held: (sessions: Set<String>, projects: Set<String>)?) {
        var sessions: Set<String> = [], projects: Set<String> = []
        var isAnywhere = false
        var opened: [Int32: OpenCodeStore.Row] = [:]
        var candidates: [Int32: Set<String>] = [:]
        for one in terminals {
            let arguments = OpenCodeArguments(of: one)
            guard let folder = one.folder.map(plainPath), !arguments.isAttached else {
                isAnywhere = true
                continue
            }
            projects.formUnion(try store.projects(around: folder))
            var folders: Set = [folder]
            if let id = arguments.sessionID {
                sessions.insert(id)
                if let row = try store.session(id), !row.isChild {
                    opened[one.pid] = row
                    projects.insert(row.project)
                    // It works where the session is, whatever folder it was started in.
                    folders.insert(row.folder)
                }
            }
            // A busy computer took half a minute to begin. With a short limit one could get the run of the next one.
            let start = one.process.startedAt
            candidates[one.pid] = Set(runs.filter { _, run in
                folders.contains(run.folder) && (-early...60).contains(run.startedAt.timeIntervalSince(start))
            }.keys)
        }

        let run = Self.pairs(candidates)
        /// The one he last wrote in, or made. Subagents have sessions too.
        func lastUsed(in run: OpenCodeLog.Run) throws -> OpenCodeStore.Row? {
            for (id, _) in run.used.sorted(by: { ($0.value, $0.key) > ($1.value, $1.key) }) {
                if let row = try store.session(id), !row.isChild { return row }
            }
            return nil
        }
        let openedIDs = Set(opened.values.map(\.id))
        var matches: [Int32: Match] = [:]
        for one in terminals {
            guard let possible = candidates[one.pid] else { continue }
            if let run = run[one.pid].flatMap({ runs[$0] }) {
                let used = try lastUsed(in: run)
                if let used { projects.insert(used.project) }
                sessions.formUnion(run.used.keys)
                if let row = used ?? opened[one.pid] { matches[one.pid] = Match(row: row, run: run) }
            } else {
                // Several that began together can't be told apart. They are still where they began while none of them went on elsewhere.
                var hasMoved = false
                for id in possible {
                    guard let run = runs[id] else { continue }
                    sessions.formUnion(run.used.keys)
                    if let used = try lastUsed(in: run), !openedIDs.contains(used.id) { hasMoved = true }
                }
                if !hasMoved, let row = opened[one.pid] { matches[one.pid] = Match(row: row, run: nil) }
            }
        }
        // Of two that seem to have the same one, one has gone on without a trace.
        let counts = Dictionary(grouping: matches.values, by: \.row.id)
        sessions.formUnion(counts.keys)
        matches = matches.filter { counts[$0.value.row.id]?.count == 1 }
        return (matches, isAnywhere ? nil : (sessions, projects))
    }

    /// Each process has one run of its own. Nothing for one that could have more than one of those left, or must share its only one.
    static func pairs(_ candidates: [Int32: Set<String>]) -> [Int32: String] {
        var left = candidates, found: [Int32: String] = [:]
        while true {
            let sure = Dictionary(grouping: left.filter { $0.value.count == 1 }, by: { $0.value.first! })
            guard !sure.isEmpty else { return found }
            for (run, ones) in sure {
                if ones.count == 1 { found[ones[0].key] = run }
                for one in ones { left[one.key] = nil }
            }
            left = left.mapValues { $0.subtracting(sure.keys) }
        }
    }

    // MARK: What it does

    private enum Progress { case ended, between, open }

    private func progress(of digest: Digest, now: Date) -> Progress {
        guard let last = digest.last else { return .ended }
        if last.isLast { return .ended }
        // Right after a tool the next message begins. When he said no to the tool, none does.
        guard let completedAt = last.completedAt else { return .open }
        return now.timeIntervalSince(completedAt) < 10 ? .between : .ended
    }

    /// Of one that hasn't ended.
    private func status(of digest: Digest, _ run: OpenCodeLog.Run?, in store: OpenCodeStore) throws -> ClaudeStatus? {
        guard let last = digest.last else { return .busy }
        var tools: [OpenCodeStore.Tool] = [], left = [last], seen: Set<String> = []
        while let message = left.popLast() {
            for tool in try store.openTools(of: message) {
                // A subagent asks its questions in the same terminal.
                if let child = tool.child {
                    if seen.insert(child).inserted, let row = try store.session(child), let inside = try store.lastMessage(of: row), !inside.isLast { left.append(inside) }
                } else {
                    tools.append(tool)
                }
            }
        }
        if tools.contains(where: { $0.name == "question" }) { return .waiting }
        guard !tools.isEmpty else { return .busy }
        // Only the log tells a tool that waits for his yes from one that runs.
        guard let run else { return nil }
        guard let asked = run.asked else { return .busy }
        // With his yes the tool goes on, and writes that down.
        return tools.contains { $0.needs(asked.permission) && $0.createdAt <= asked.at && $0.updatedAt <= asked.at } ? .waiting : .busy
    }

    // MARK: What was said

    private func digest(of row: OpenCodeStore.Row, in store: OpenCodeStore, before: [String: Digest]) throws -> Digest {
        let last = try store.lastMessage(of: row), old = before[row.id]
        if let old, old.row == row, old.last == last { return old }

        var first = old?.facts.firstPrompt ?? ""
        if first.isEmpty {
            try store.messages(of: row, isForward: true) {
                guard $0.role == "user", let words = try store.words(of: $0) else { return true }
                first = words
                return false
            }
        }
        var human: (at: Date, text: String)?, answer: OpenCodeStore.Message?
        try store.messages(of: row) { message in
            if message.role == "user" {
                human = try store.words(of: message).map { (message.createdAt, $0) }
            } else if answer == nil, !message.isSummary {
                answer = message
            }
            return human == nil
        }
        var reply: Reply?
        if let answer, answer.isLast, !answer.isFailed, answer.createdAt >= human?.at ?? .distantPast, let words = try store.words(of: answer), !words.isEmpty {
            reply = Reply(id: answer.id, at: answer.completedAt ?? answer.updatedAt, forYou: parseForYou(words))
        }
        let lastMessageAt = [human?.at, last?.createdAt, last?.completedAt].compactMap { $0 }.max() ?? row.createdAt
        // Until the first answer it has a name that only says when it began.
        let title = row.title.isEmpty || row.title.hasPrefix("New session - ") ? nil : row.title
        var facts = Facts(sessionID: "opencode:\(row.id)", cwd: row.folder, firstPrompt: first, startedAt: row.createdAt, lastMessageAt: lastMessageAt,
                          lastHumanAt: human?.at, lastHumanText: human?.text, lastReply: reply, title: title)
        facts.turnStartedAt = human?.at
        facts.agent = Agent(id: "opencode", name: "OpenCode")
        return Digest(row: row, last: last, facts: facts)
    }
}

private extension OpenCodeStore.Tool {
    /// Most permissions have the name of their tool. Those that don't can come from any.
    func needs(_ permission: String) -> Bool {
        switch permission {
        case "edit": ["edit", "write", "apply_patch", "patch", "multiedit"].contains(name)
        case "external_directory", "doom_loop": true
        default: name == permission
        }
    }
}
