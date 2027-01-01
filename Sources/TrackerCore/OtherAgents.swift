#if os(macOS)
import Darwin
#endif
import Dispatch
import Foundation
import Synchronization

private let log = Log(category: "agents")

/// The sessions of every agent but Claude, from T3 Code, Codex's own files, Orca and the programs in the terminals.
/// It reads on a queue of its own, because a program that hangs must not hold up Claude's cards.
public final class OtherAgents: AgentSessions {
    typealias Processes = (terminals: [AgentProcess], daemons: [Int32], others: [Int32], hidden: [String: Set<String?>])

    typealias TerminalRow = (facts: Facts, pid: Int32?, status: ClaudeStatus?)
    typealias TerminalReader = @Sendable ([AgentProcess], Date) throws -> [TerminalRow]

    private struct Request {
        let orca: (any Orca)?
        let taken: Set<String>
        let now: Date
    }
    private struct Rounds {
        var begun = 0
        var isRunning = false
        var startedAt: Double?
        var wasSlow = false
        /// What the next round is for. A later caller takes the place of an earlier one, and both get its answer.
        var wanted: Request?
        var waiting: [(round: Int, done: DispatchSemaphore)] = []
        // Until the first answer nothing is known, also not what may be forgotten.
        var found = AgentsFound(known: nil)
        var foundAt = 0.0
    }

    /// What one source last gave. It counts for a minute.
    struct Source<Value> {
        let name: String
        private(set) var last: Value?
        private var at = 0.0
        private var hasFailed = false

        init(_ name: String) { self.name = name }

        /// False when it failed.
        mutating func read(at uptime: Double, _ work: () throws -> Value) -> Bool {
            do {
                (last, at, hasFailed) = (try work(), uptime, false)
            } catch {
                // Only the first of a row of failures, or a log of nothing else.
                let what = name
                if !hasFailed { log.error("\(what) could not be read") }
                hasFailed = true
            }
            return !hasFailed
        }

        func current(at uptime: Double) -> Value? { uptime - at < 60 ? last : nil }
    }

    private struct Running {
        var terminals: [AgentProcess] = []
        var hidden: [String: Set<String?>] = [:]
        /// The locks of each Codex process, those of the daemons, and all there are.
        var held: [Int32: Set<String>] = [:]
        var served: Set<String> = []
        var loaded: Set<String> = []
        var isComplete = true
    }

    private struct Kept {
        var orca = Source<(worktrees: [OrcaWorktree], terminals: OrcaTerminals)>("Orca")
        var running = Source<Running>("the list of processes")
        var files = Source<CodexFiles.Found>("Codex")
        /// The last look for a menu, by leaf id, and what the session's file was then.
        var menus: [String: (changedAt: Date, readAt: Double, isOpen: Bool)] = [:]
    }

    private let queue = DispatchQueue(label: "io.github.mikehuynh03.open-thread-tracker.agents", qos: .userInitiated)
    private let rounds = Mutex(Rounds())
    /// Only a round takes it, so nobody ever waits for it.
    private let kept = Mutex(Kept())
    private let t3: T3Threads
    private let codex: URL
    private let files: CodexFiles
    private let readers: [String: TerminalReader]
    private let links = CodexLinks()
    private let limit: Double
    private let uptime: @Sendable () -> Double
    private let processes: @Sendable () throws -> Processes
    private let locks: @Sendable (Int32) throws -> Set<String>?

    /// Where Codex keeps its data, by its own rule.
    public static var codexHome: URL { ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(filePath: $0) } ?? URL.homeDirectory.appending(path: ".codex") }

    public convenience init(t3: T3Threads, codex: URL, agents: [KnownAgent], limit: Double = 0.7, uptime: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        #if os(Windows)
        self.init(t3: t3, codex: codex, limit: limit, uptime: uptime, processes: { ([], [], [], [:]) }, locks: { _ in nil })
        #else
        let processes = AgentProcesses(agents)
        let geminiHome = ProcessInfo.processInfo.environment["GEMINI_CLI_HOME"].flatMap { isAbsolute($0) ? URL(filePath: $0) : nil }
        let gemini = GeminiSessions(home: geminiHome ?? .homeDirectory)
        let data = OpenCodeSessions.dataDirectory(home: .homeDirectory, environment: ProcessInfo.processInfo.environment)
        let openCode = OpenCodeSessions(home: .homeDirectory, dataDirectory: data)
        let readers: [String: TerminalReader] = [
            "gemini": { try gemini.read(terminals: $0, now: $1) },
            "opencode": { try openCode.read(terminals: $0, now: $1) },
        ]
        let enabled = Set(agents.map(\.id))
        self.init(t3: t3, codex: codex, limit: limit, uptime: uptime, processes: { try processes.all() }, locks: { try locksIfThere($0, codex) },
                  readers: readers.filter { enabled.contains($0.key) })
        #endif
    }

    /// `locks` gives nil for a process that is gone.
    init(t3: T3Threads, codex: URL, limit: Double, uptime: @escaping @Sendable () -> Double, processes: @escaping @Sendable () throws -> Processes,
         locks: @escaping @Sendable (Int32) throws -> Set<String>?, readers: [String: TerminalReader] = [:]) {
        self.readers = readers
        self.t3 = t3
        self.codex = codex
        files = CodexFiles(home: codex)
        self.limit = limit
        self.uptime = uptime
        self.processes = processes
        self.locks = locks
    }

    // MARK: Asking

    /// A slow source costs Claude's cards one wait. Actions still need a fresh round.
    public func look(orca: (any Orca)?, taken: Set<String>, now: Date, forAction: Bool = false) -> AgentsFound {
        let done = DispatchSemaphore(value: 0)
        let (isIdle, wait) = rounds.withLock { rounds in
            rounds.wanted = Request(orca: orca, taken: taken, now: now)
            let slow = rounds.wasSlow || rounds.startedAt.map { uptime() - $0 > limit } == true
            let wait = forAction || !slow
            if wait { rounds.waiting.append((rounds.begun + 1, done)) }
            defer { rounds.isRunning = true }
            return (!rounds.isRunning, wait)
        }
        if isIdle { queue.async { while self.runNext() {} } }
        let isLate = !wait || done.wait(timeout: .now() + (forAction ? 3 : limit)) == .timedOut

        var (found, foundAt) = rounds.withLock { rounds in
            if isLate && wait { rounds.waiting.removeAll { $0.done === done } }
            return (rounds.found, rounds.foundAt)
        }
        if isLate {
            found.known = nil
            found.timedOut = forAction
        }
        let isOld = uptime() - foundAt >= 60
        // The answer can be from before Claude took the pane, or Orca was closed.
        found.drop { live in isOld || live.orca.map { orca == nil || taken.contains(leaf($0.paneKey)) } ?? false }
        return found
    }

    /// False when nobody wants another round.
    private func runNext() -> Bool {
        let at = uptime()
        let next = rounds.withLock { rounds -> Request? in
            guard let next = rounds.wanted else {
                rounds.isRunning = false
                return nil
            }
            rounds.wanted = nil
            rounds.begun += 1
            rounds.startedAt = at
            return next
        }
        guard let next else { return false }
        let found = kept.withLock { find(next, at: at, &$0) }
        rounds.withLock { rounds in
            rounds.startedAt = nil
            rounds.wasSlow = uptime() - at > limit
            (rounds.found, rounds.foundAt) = (found, at)
            for one in rounds.waiting where one.round <= rounds.begun { one.done.signal() }
            rounds.waiting.removeAll { $0.round <= rounds.begun }
        }
        return true
    }

    // MARK: One round

    private func find(_ request: Request, at uptime: Double, _ kept: inout Kept) -> AgentsFound {
        var found = AgentsFound()
        let threads = t3.others(now: request.now, uptime: uptime)

        #if os(Windows)
        // Without a reader for Codex writer locks, a local CLI session cannot be called closed.
        found.known = threads.known
        for (facts, live) in threads.sessions { found.add(facts, live) }
        return found
        #else
        let hasLists = request.orca.map { orca in kept.orca.read(at: uptime) { (try orca.worktrees(), try orca.terminals()) } } ?? false
        let lists = request.orca == nil ? nil : kept.orca.current(at: uptime)
        // An Orca that has just failed isn't asked for its screens too.
        let screens = hasLists ? request.orca : nil
        let worktrees = lists?.worktrees ?? []
        let panes = Dictionary((lists?.terminals.panes ?? []).map { (leaf($0.paneKey), $0) }) { $1 }.filter { !request.taken.contains($0.key) }

        // The locks before the files: a session that begins in between is only not there yet.
        let previous = kept.running.last
        let hasRunning = kept.running.read(at: uptime) { try readRunning(after: previous) }
        let running = kept.running.current(at: uptime)
        let loaded = kept.running.last?.loaded ?? []
        // A cached thread can keep its picture, but only a fresh T3 list can assign a new one.
        let refresh = threads.known == nil ? [] : Set(threads.codexIDs.values)
        let hasFiles = kept.files.read(at: uptime) { try files.sessions(loaded: loaded, now: request.now, t3IDs: refresh) }
        let current = kept.files.current(at: uptime)
        for (var facts, live) in threads.sessions {
            if let id = threads.codexIDs[facts.sessionID], let pictures = current?.t3Pictures[id] { facts.pictures = pictures }
            found.add(facts, live)
        }
        // A session that T3 lists is T3's. Before the first list of processes none can be called closed.
        let sessions = (kept.running.last == nil ? [:] : kept.files.last?.sessions ?? [:]).filter { !threads.nativeIDs.contains($0.key) }
        let isCodexKnown = running != nil && current != nil
        // The sessions that are neither as they were nor closed.
        var untold = isCodexKnown ? [] : loaded

        var used: Set<String> = []
        /// Nil for a pane that Orca doesn't list, or that has its session already.
        func live(_ id: String, _ status: ClaudeStatus, isKnown: Bool, waitingFor: String? = nil, in folder: String, of one: AgentProcess) -> Live? {
            guard let leafID = one.leafID else {
                return Live(sessionID: id, status: status, isStatusKnown: isKnown, waitingFor: waitingFor, spot: .app(place(of: one.process, folder: folder)),
                            project: project(of: folder, among: worktrees))
            }
            guard let lists, let pane = panes[leafID], used.insert(leafID).inserted else { return nil }
            return Live(id, status: status, isStatusKnown: isKnown, waitingFor: waitingFor, in: pane, of: lists.terminals, worktrees)
        }

        var terminals = (running?.terminals ?? []).sorted { ($0.process.startedAt, $0.pid) < ($1.process.startedAt, $1.pid) }
        let links = !isCodexKnown ? [:] : links.links(of: terminals, held: running?.held ?? [:], served: running?.served ?? [], sessions: sessions, screen: { one in
            one.leafID.flatMap { panes[$0] }.flatMap { try? screens?.screen($0.handle) }
        }, uptime: uptime)
        let showsID = !links.isEmpty && files.showsSessionID()
        let menus = kept.menus
        kept.menus = [:]
        // Of two that name one pane the proven one is in it, or else the older one.
        for isCertain in [true, false] {
            for one in terminals {
                guard let link = links[one.pid], link.isCertain == isCertain, let session = sessions[link.id] else { continue }
                let leafID = one.leafID
                var isAtMenu = false
                if session.isTurnOpen, let leafID, let pane = panes[leafID], !used.contains(leafID) {
                    let menu = lookForMenu(in: pane, session, before: menus[leafID], orca: screens, now: request.now, uptime: uptime)
                    kept.menus[leafID] = menu
                    isAtMenu = menu?.isOpen == true
                }
                let status: ClaudeStatus = isAtMenu ? .waiting : session.isTurnOpen ? .busy : .idle
                if var live = live(session.facts.sessionID, status, isKnown: true, waitingFor: isAtMenu ? "approval" : nil, in: session.facts.cwd, of: one) {
                    live.opensOnly = !showsID || one.hasOwnSettings(beside: codex) || one.isInFolder(named: link.id) || !link.isCertain || session.isAmbiguous || session.isOutdated
                    found.live.append(live)
                } else if request.orca != nil, lists == nil {
                    untold.insert(link.id)
                }
            }
        }
        terminals.removeAll { links[$0.pid].map { sessions[$0.id] != nil } ?? false }
        // An unclaimed session of the daemon may be the one on a bare card.
        let folders = Set(terminals.compactMap { $0.agent.id == "codex" && links[$0.pid] == nil ? $0.folder : nil })
        let linked = Set(links.values.map(\.id))
        for id in running?.served ?? [] where !linked.contains(id) {
            if let session = sessions[id], folders.contains(session.facts.cwd) { untold.insert(id) }
        }
        for (id, session) in sessions where !untold.contains(id) {
            found.facts.append(session.facts)
        }

        // Only a fresh process list can distinguish a closed session from a missed terminal.
        var historyIDs = Set<String>()
        if hasRunning {
            for (key, read) in readers.sorted(by: { $0.key < $1.key }) {
                let candidates = terminals.filter { $0.agent.id == key }
                guard let rows = try? read(candidates, request.now) else {
                    found.historyIncomplete = true
                    continue
                }
                let counts = Dictionary(rows.map { ($0.facts.sessionID, 1) }, uniquingKeysWith: +)
                let claims = Dictionary(rows.compactMap { $0.pid.map { ($0, 1) } }, uniquingKeysWith: +)
                for (facts, pid, status) in rows {
                    let id = facts.sessionID
                    guard facts.agent?.id == key, id.hasPrefix(key + ":"), counts[id] == 1 else { continue }
                    historyIDs.insert(id)
                    if let pid {
                        guard claims[pid] == 1, let process = candidates.first(where: { $0.pid == pid }) else { continue }
                        terminals.removeAll { $0.pid == pid }
                        guard var match = live(id, status ?? .idle, isKnown: status != nil, in: facts.cwd, of: process) else { continue }
                        match.opensOnly = true
                        found.add(facts, match)
                    } else {
                        // A background CLI doesn't get a card. Its folder is still unsafe to resume in.
                        let held = running?.hidden[key] ?? []
                        guard !held.contains(nil), !held.contains(facts.cwd) else { continue }
                        found.facts.append(facts)
                    }
                }
            }
        }
        for one in terminals {
            let startedAt = one.process.startedAt, id = "\(one.agent.id):p\(one.pid)-\(Int(startedAt.timeIntervalSince1970))"
            guard var live = live(id, .idle, isKnown: false, in: one.folder ?? "", of: one) else { continue }
            live.opensOnly = true
            var facts = Facts(sessionID: id, cwd: one.folder ?? "", firstPrompt: "", startedAt: startedAt, lastMessageAt: startedAt, title: "\(one.agent.name) session")
            facts.agent = one.agent
            found.add(facts, live)
        }

        // Always in one order, or the row would be drawn anew each time.
        found.facts.sort { $0.sessionID < $1.sessionID }
        found.live.sort { $0.sessionID < $1.sessionID }
        found.known = nil
        if let known = threads.known, request.orca == nil || hasLists, hasRunning, hasFiles, let files = kept.files.last {
            found.known = known.union(historyIDs).union(files.known.map { "codex:\($0)" })
        }
        return found
        #endif
    }

    /// Codex writes nothing about a menu. Its file only goes quiet, as it does during a long command.
    private func lookForMenu(in pane: OrcaPane, _ session: CodexFiles.Session, before: (changedAt: Date, readAt: Double, isOpen: Bool)?, orca: (any Orca)?,
                             now: Date, uptime: Double) -> (changedAt: Date, readAt: Double, isOpen: Bool)? {
        let last = before?.changedAt == session.changedAt ? before : nil
        guard let orca, now.timeIntervalSince(session.changedAt) >= 5, last.map({ uptime - $0.readAt >= 6 }) ?? true else { return last }
        let isOpen = (try? orca.screen(pane.handle)).map(CodexScreen.isAtMenu) ?? last?.isOpen ?? false
        return (session.changedAt, uptime, isOpen)
    }

    private func readRunning(after previous: Running? = nil) throws -> Running {
        let (terminals, daemons, others, hidden) = try processes()
        var running = Running(terminals: terminals, hidden: hidden)
        let codex = terminals.filter { $0.agent.id == "codex" }
        for pid in codex.map(\.pid) + daemons + others {
            do {
                running.held[pid] = try locks(pid)
            } catch {
                // A failed read must not turn an open card into a closed one.
                running.isComplete = false
                running.held[pid] = previous?.held[pid]
            }
            guard let held = running.held[pid] else { continue }
            if daemons.contains(pid) { running.served.formUnion(held) }
            running.loaded.formUnion(held)
        }
        return running
    }

    // MARK: The last check

    public func loaded() throws(ActionError) -> Set<String> {
        guard let running = try? readRunning(), running.isComplete else { throw .unreadable }
        return Set(running.loaded.map { "codex:\($0)" })
    }

    /// Only a Codex can be proven to be in a pane. What Orca calls the pane isn't read, so `isFront` and the project say nothing here.
    public func check(_ id: String, orca: any Orca, now: Date) throws(ActionError) -> AgentNow {
        guard id.hasPrefix("codex:"), files.showsSessionID(forCheck: true) else { throw .moved }
        do { return try readNow(String(id.dropFirst(6)), orca, now) } catch let error as ActionError { throw error } catch { throw .unreadable }
    }

    /// A whole turn may pass while the other panes are read. Check the file after them, then the chosen screen and its process again.
    private func readNow(_ id: String, _ orca: any Orca, _ now: Date) throws -> AgentNow {
        let running = try readRunning()
        guard running.isComplete else { throw ActionError.unreadable }
        let terminals = try orca.terminals()
        var shown: [(one: AgentProcess, pane: OrcaPane, ids: Set<String>)] = []
        for one in running.terminals {
            guard let held = running.held[one.pid], let leafID = one.leafID, let pane = terminals.panes.first(where: { leaf($0.paneKey) == leafID }) else { continue }
            let ids = held.isEmpty ? running.served : held
            guard ids.contains(id) else { continue }
            let screen = try orca.screen(pane.handle)
            if CodexScreen.id(on: screen, among: ids) == id { shown.append((one, pane, ids)) }
        }
        guard shown.count == 1, let (one, pane, ids) = shown.first, !one.hasOwnSettings(beside: codex), !one.isInFolder(named: id) else { throw ActionError.moved }
        let (sessions, _, folders, _) = try files.sessions(loaded: ids, now: now, forCheck: true)
        guard let session = sessions[id] else { throw ActionError.moved }
        guard !session.isOutdated else { throw ActionError.unreadable }
        // If the pane is in another one of them after all, it was perhaps resumed from another folder, and has the settings of its own.
        guard try !hasStatusLine(besideHomeIn: folders.union([one.folder ?? "/"])) else { throw ActionError.moved }
        let screen = try orca.screen(pane.handle)
        guard CodexScreen.id(on: screen, among: ids) == id, try processes().terminals.contains(one) else { throw ActionError.moved }

        let isPromptEmpty = CodexScreen.isPromptEmpty(screen)
        // With the id under it the prompt is there. When it doesn't count as empty all the same, a turn runs.
        let status: ClaudeStatus = CodexScreen.isAtMenu(screen) ? .waiting : session.isTurnOpen || !isPromptEmpty ? .busy : .idle
        var live = Live(session.facts.sessionID, status: status, isStatusKnown: true, in: pane, of: terminals, [])
        live.opensOnly = session.isAmbiguous
        return AgentNow(live: live, facts: session.facts, isPromptEmpty: isPromptEmpty)
    }

    /// Codex also takes the settings of a trusted project, from its folder and those around it, and those of the whole Mac.
    /// Only read when he acts: macOS can ask him about a folder first, and that must not come out of a round.
    private func hasStatusLine(besideHomeIn folders: Set<String>) throws -> Bool {
        var files: Set = ["/etc/codex/config.toml", "/etc/codex/managed_config.toml"]
        for folder in folders {
            var parts = folder.split(separator: "/")
            repeat { files.insert("/" + (parts + [".codex", "config.toml"]).joined(separator: "/")) } while parts.popLast() != nil
        }
        let own = codex.path + "/config.toml", all = files
        let answer = Mutex<Bool?>(nil), done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let isSet = all.contains { file in
                // His own is around every project of his, and is asked on its own.
                if let real = realPath(file), real == realPath(own) { return false }
                do {
                    let text = String(decoding: try FileHandle(forReadingFrom: URL(filePath: file)).readToEnd() ?? Data(), as: UTF8.self)
                    // TOML can write any key with escapes.
                    return text.contains("status_line") || text.contains(#/\\[uUx]/#)
                } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return false } catch { return true }
            }
            answer.withLock { $0 = isSet }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
        guard let isSet = answer.withLock({ $0 }) else { throw ActionError.unreadable }
        return isSet
    }
}

private extension AgentProcess {
    /// Then the `config.toml` in `home` doesn't say what its status line shows.
    func hasOwnSettings(beside home: URL) -> Bool {
        if let own = process.environment["CODEX_HOME"], !own.isEmpty, realPath(own) ?? own != realPath(home.path) { return true }
        var isValue = false
        return arguments.contains { one in
            let setting = isValue ? one[...] : one.prefixMatch(of: /(?:--config|-c)=?/).map { one[$0.range.upperBound...] }
            isValue = one == "-c" || one == "--config"
            let key = setting?.prefix { $0 != "=" } ?? ""
            // With a backslash TOML can write any key in another way.
            // `-C` and `--cd` start it in another project than its process says.
            return ["-p", "--profile", "-C", "--cd"].contains(where: one.hasPrefix) || ["tui", "profile", "\\"].contains(where: key.contains)
        }
    }

    /// The status line can show the name of the folder. A new session has no file yet that says where it is.
    func isInFolder(named id: String) -> Bool { folder?.contains(id) == true }
}

private extension AgentsFound {
    mutating func add(_ facts: Facts, _ live: Live) {
        self.facts.append(facts)
        self.live.append(live)
    }

    /// Without their facts too, or they would look closed.
    mutating func drop(where isGone: (Live) -> Bool) {
        let gone = Set(live.filter(isGone).map(\.sessionID))
        guard !gone.isEmpty else { return }
        live.removeAll { gone.contains($0.sessionID) }
        facts.removeAll { gone.contains($0.sessionID) }
    }
}

#if os(macOS)
/// Nil for a process that is gone by now.
private func locksIfThere(_ pid: Int32, _ home: URL) throws -> Set<String>? {
    do { return try codexLocks(heldBy: pid, home: home) } catch {
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_pidpath(pid, &path, UInt32(path.count)) <= 0, errno == ESRCH { return nil }
        throw error
    }
}
#endif
