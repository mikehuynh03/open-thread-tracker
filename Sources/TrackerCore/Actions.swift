import Foundation

public enum ActionError: Error, Equatable {
    case busy, moved, askChanged, promptNotEmpty, notReady, nothingToSend, notConfirmed, folderGone, noWorkspace, changed, unchecked, closedAlready, pageNotOpened, copied, copyFailed, unknownApp, notShown, cannotRaise, unreadable, stillLoaded, orca(String)
    /// The app is open where he can't see it. `jumpLost` when macOS no longer lets the tracker go there at all.
    case outOfSight(String), jumpLost(String)

    /// What the row says about it.
    public var message: String {
        switch self {
        case .busy: "Still busy with the last one."
        case .moved: "That session moved. Open it to check."
        case .askChanged: "The question changed. Open it to check."
        case .promptNotEmpty: "Something is typed there already. Open it to check."
        case .notReady: "It can't take an answer right now."
        case .nothingToSend: "There is nothing to send."
        case .notConfirmed: "Not sure it worked. Check the terminal."
        case .folderGone: "Its folder is gone"
        case .noWorkspace: "Orca has no workspace for it"
        case .changed: "Something new happened there. Open it to check."
        case .unchecked: "Couldn't check it, so it stays."
        case .closedAlready: "Its tab had closed already."
        case .pageNotOpened: "The page didn't open."
        case .outOfSight(let app): "Couldn't go to \(app). Switch to it yourself."
        case .jumpLost(let app): "macOS blocks the jump to \(app). Switch to it yourself."
        case .copied: "Its command is copied. Paste it in a terminal."
        case .copyFailed: "Couldn't copy the command."
        case .unknownApp: "Can't tell which app it runs in."
        case .notShown: "Its app didn't open."
        case .cannotRaise: "This desktop won't let the tracker switch windows."
        case .stillLoaded: "Codex still has this session open."
        case .unreadable: "Can't read Claude."
        case .orca: "Orca couldn't do that."
        }
    }

    var isOutOfSight: Bool {
        switch self {
        case .outOfSight, .jumpLost: true
        default: false
        }
    }
}

/// Sessions on their way out, and the way back.
public struct UndoToken: Sendable {
    public let ids: [String]
    /// When he tapped.
    let at: Date
    /// What went wrong, by session, once the delete is over. Nothing went wrong when he undid it in time.
    public let end: Task<[String: ActionError], Never>

    public init(ids: [String], at: Date, end: Task<[String: ActionError], Never>) {
        self.ids = ids
        self.at = at
        self.end = end
    }
}

/// Lets one action through at a time. Only actions that can recheck their target may wait.
public actor ActionGate {
    private var isHeld = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private let onHold: @Sendable (Bool) -> Void

    /// `onHold` hears true before an action starts and false once the next one may.
    public init(onHold: @escaping @Sendable (Bool) -> Void = { _ in }) {
        self.onHold = onHold
    }

    public func run<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, ActionError> {
        if isHeld { return .failure(.busy) }
        return await hold(work)
    }

    /// Waits for its turn. Only for work that checks everything again by itself.
    public func runInTurn<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, ActionError> {
        while isHeld { await withCheckedContinuation { waiting.append($0) } }
        return await hold(work)
    }

    private func hold<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, ActionError> {
        isHeld = true
        onHold(true)
        defer {
            isHeld = false
            onHold(false)
            waiting.forEach { $0.resume() }
            waiting = []
        }
        do {
            return .success(try await work())
        } catch let error as ActionError {
            return .failure(error)
        } catch LiveSessionsError.noOrca {
            return .failure(.orca("not running"))
        } catch OrcaError.refused(let code), OrcaError.unsent(let code) {
            return .failure(.orca(code))
        } catch {
            return .failure(.orca("\(error)"))
        }
    }
}

/// What he does to a session from the row. It waits for Orca on a queue of its own, like `Refresher`.
public actor Actions {
    private let queue = DispatchSerialQueue(label: "io.github.mikehuynh03.open-thread-tracker.actions")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let gate: ActionGate
    private let orca: any Orca
    private let hasOrca: @Sendable () -> Bool
    private let others: any OtherApps
    private let routes: AnswerRoutes
    private let claude: URL
    private let t3: T3Threads
    private let agents: (any AgentSessions)?
    private let memory: Memory
    private let process: @Sendable (Int32) throws -> ClaudeProcess?
    private let thread: @Sendable (String) -> SessionThread?
    private let transcripts: @Sendable (String) -> [URL]
    private let raiseOrca: @Sendable () async throws -> Void
    private let page: @Sendable (String) -> String?
    private let address: @Sendable (String) throws -> String
    private let limits: (run: Double, show: Double)
    private let undoTime: any Clock<Duration>
    private let clock: @Sendable () -> Date
    /// When each session was started that wasn't seen running. It may still be starting, and a second Claude would write to the same transcript.
    private var unconfirmed: [String: Date] = [:]
    /// The last answer sent to each session. Claude's files can take a moment to show it.
    private var answered: [String: (askID: String, at: Date, isConfirmed: Bool)] = [:]

    /// `thread` gives the thread of a session as the row shows it, and `transcripts` where its transcript is, if that is known. `raiseOrca` brings Orca in front of the other apps, which its own command doesn't.
    /// `page` gives the file of a session's Lavish page, and `address` where that is served.
    /// `agents` knows the sessions that aren't Claude's.
    /// `hasOrca` says whether Orca runs. `others` reaches the sessions in every other app, and `routes` take an answer there.
    /// `limits` says how many seconds a session gets to run, and then to be on show, or to go.
    /// `undoTime` counts the 8 seconds of a delete. While the Mac sleeps it stands still, so Undo is there when he is back.
    public init(orca: any Orca, hasOrca: @escaping @Sendable () -> Bool = { true }, others: any OtherApps, routes: AnswerRoutes = AnswerRoutes(), claude: URL, t3: T3Threads, agents: (any AgentSessions)? = nil, memory: Memory, process: @escaping @Sendable (Int32) throws -> ClaudeProcess?,
                thread: @escaping @Sendable (String) -> SessionThread?, transcripts: @escaping @Sendable (String) -> [URL] = { _ in [] },
                raiseOrca: @escaping @Sendable () async throws -> Void,
                page: @escaping @Sendable (String) -> String?, address: @escaping @Sendable (String) throws -> String = { try lavishAddress(of: $0) },
                onHold: @escaping @Sendable (Bool) -> Void = { _ in }, limits: (run: Double, show: Double) = (10, 3),
                undoTime: any Clock<Duration> = SuspendingClock(), clock: @escaping @Sendable () -> Date = { .now }) {
        gate = ActionGate(onHold: onHold)
        self.orca = orca
        self.hasOrca = hasOrca
        self.others = others
        self.routes = routes
        self.claude = claude
        self.t3 = t3
        self.agents = agents
        self.memory = memory
        self.process = process
        self.thread = thread
        self.transcripts = transcripts
        self.raiseOrca = raiseOrca
        self.page = page
        self.address = address
        self.limits = limits
        self.undoTime = undoTime
        self.clock = clock
    }

    /// Goes to the session's tab, or resumes a closed session in a new one. `withPage` shows the Lavish page of an open one beside it.
    public nonisolated func open(_ sessionID: String, withPage: Bool = false, reopen: Bool = true) async -> ActionError? {
        // Looked up at the tap. A pass that ends while this runs doesn't change what he tapped.
        let thread = thread(sessionID), page = withPage ? page(sessionID) : nil
        let result = await gate.run {
            guard let thread, let tapped = thread.sessions.first(where: { $0.facts.sessionID == sessionID }) else { throw ActionError.moved }
            guard reopen || tapped.live != nil else { throw ActionError.changed }
            try await self.open(tapped, in: thread, withPage: withPage, page: page)
        }
        if case .failure(let error) = result { return error }
        return nil
    }

    private func open(_ tapped: Session, in thread: SessionThread, withPage: Bool, page: String?) async throws {
        let id = tapped.facts.sessionID
        let (live, worktrees, inT3, _) = try readAgain(tapped)
        // Orca can take seconds to answer. T3 may have taken or deleted the session meanwhile.
        // The place of another agent's thread is its link already.
        if tapped.facts.agent == nil, live?.otherApp?.link?.scheme == "t3code" || live == nil && tapped.live == nil {
            let isT3s = inT3 != nil || tapped.facts.isInT3
            guard let threads = t3.current(now: clock()) ?? (isT3s ? nil : [:]) else { throw ActionError.unchecked }
            if let thread = threads[id] {
                return try await show(tapped, at: OtherApp(app: nil, link: thread.link), withPage: withPage, page: page)
            }
            guard !isT3s else { throw ActionError.moved }
        }
        var isPageOpen = false
        // Kept for the end: the session and its page can be there all the same.
        var notRaised: (any Error)?
        if let place = live?.otherApp { return try await show(tapped, at: place, withPage: withPage, page: page) }
        if let pane = live?.orca {
            try orca.show(pane.terminal)
            // Lavish can take a while to start and to load a page. He waits for it in Orca, not in the app he was in.
            do { try await raiseOrca() } catch { notRaised = error }
            if withPage {
                let asked = clock()
                let address = page.flatMap { try? address($0) }
                // By now the session can be elsewhere, and so can he. Then the page would pull him back.
                let now = try? readAgain(tapped).live
                let hasLeft = clock().timeIntervalSince(asked) > limits.show && now?.isFront == false
                if let now, !hasLeft {
                    isPageOpen = now.orca.flatMap { try? showPage(address, in: $0.worktreeID) } != nil
                    // Once more, so the keyboard ends in the session.
                    if let pane = try? readAgain(tapped).live?.orca { try? orca.show(pane.terminal) }
                }
            }
        } else {
            // Its button said Open, and a reopen costs more. The next pass offers that.
            guard tapped.live == nil else { throw ActionError.changed }
            if mayBeStarting(id) { throw ActionError.notConfirmed }
            let saved = try memory.change()
            if saved.app[id] != nil || saved.worktree[id] == nil || !hasOrca() { return try await resume(tapped, in: saved.app[id]) }
            let worktree = try worktreeToReopen(tapped.facts, among: worktrees, last: saved.worktree[id])
            try checkClosed(tapped)
            do {
                _ = try orca.create(worktree: worktree.id, command: resumeCommand(for: tapped.facts),
                                    title: saved.tabName[id] ?? thread.name)
            } catch where mayHaveWorked(error) {}
            unconfirmed[id] = clock()
            do { try await raiseOrca() } catch { notRaised = error }
        }
        guard try await wait(limits.run, for: tapped, until: { _ in true }) else { throw ActionError.notConfirmed }
        unconfirmed[id] = nil
        // Orca names the tab before it for a moment longer, and a pass would take that one as seen.
        _ = try await wait(limits.show, for: tapped, until: \.isFront)
        if let notRaised { throw notRaised }
        if withPage, !isPageOpen { throw ActionError.pageNotOpened }
    }

    private func show(_ tapped: Session, at place: OtherApp, withPage: Bool, page: String?) async throws {
        guard place.app != nil || place.link != nil else { throw ActionError.unknownApp }
        unconfirmed[tapped.facts.sessionID] = nil
        let folder = place.folder.flatMap { isAbsolute($0) ? $0 : nil } ?? tapped.facts.cwd
        // Kept for the end: his page can open all the same.
        var hidden: ActionError?
        do { try await others.show(place, folder: folder) } catch let error as ActionError where error.isOutOfSight { hidden = error } catch ActionError.cannotRaise { throw ActionError.cannotRaise } catch { throw ActionError.notShown }
        if hidden == nil {
            // Only Orca says which tab is on show. Here this is the one time it is known that he saw it.
            try memory.change { $0.seenAt[tapped.facts.sessionID] = max(clock(), tapped.facts.lastMessageAt.addingTimeInterval(0.001)) }
        }
        let isPageOpen = if withPage, let address = page.flatMap({ try? address($0) }) { (try? await others.browse(address)) != nil } else { !withPage }
        if let hidden { throw hidden }
        guard isPageOpen else { throw ActionError.pageNotOpened }
    }

    private func resume(_ tapped: Session, in app: String?) async throws {
        let id = tapped.facts.sessionID
        try checkFolder(tapped.facts)
        let started: Bool
        // Kept for the end: it runs all the same.
        var hidden: ActionError?
        try checkClosed(tapped)
        do {
            started = try await others.resume(id, command: resumeCommand(for: tapped.facts), folder: tapped.facts.cwd, in: app.map { URL(filePath: $0, directoryHint: .isDirectory) })
        } catch let error as ActionError where error.isOutOfSight {
            (started, hidden) = (true, error)
        } catch ActionError.copyFailed {
            throw ActionError.copyFailed
        } catch {
            unconfirmed[id] = clock()
            throw error as? ActionError ?? .notConfirmed
        }
        guard started else { throw ActionError.copied }
        unconfirmed[id] = clock()
        guard try await wait(limits.run, for: tapped, until: { _ in true }) else { throw ActionError.notConfirmed }
        unconfirmed[id] = nil
        if let hidden { throw hidden }
    }

    /// The last look before a closed session is started. A second one would write to the same file.
    private func checkClosed(_ tapped: Session) throws {
        let id = tapped.facts.sessionID
        guard let agent = tapped.facts.agent else { return try checkSession(id, isStill: nil, in: claude.appending(path: "sessions"), process: process) }
        let (live, _, _, found) = try readAgain(tapped)
        guard live == nil else { throw ActionError.moved }
        guard !found.timedOut else { throw ActionError.unchecked }
        let matches = found.facts.filter { $0.sessionID == id }
        guard matches.count == 1, let fresh = matches.first, fresh.agent == agent, !fresh.isInT3,
              fresh.cwd == tapped.facts.cwd else { throw ActionError.moved }
        if agent.id == "opencode" || agent.id == "gemini" {
            guard fresh.lastMessageAt == tapped.facts.lastMessageAt else { throw ActionError.changed }
            return
        }
        guard agent.id == "codex", found.known != nil else { throw ActionError.unchecked }
        guard let loaded = try? agents?.loaded() else { throw ActionError.unchecked }
        guard !loaded.contains(id) else { throw ActionError.stillLoaded }
    }

    /// The session has to be on show: Orca opens a new page on a side that isn't active.
    private func showPage(_ address: String?, in worktree: String) throws {
        guard let address else { throw ActionError.pageNotOpened }
        func tab() throws -> OrcaBrowserTab? {
            try orca.browserTabs().first { $0.worktreeID == worktree && $0.url.hasPrefix(address) }
        }
        if let tab = try tab() { return try orca.show(browserTab: tab.id, in: worktree) }
        do { try orca.createBrowserTab(address, in: worktree) } catch where mayHaveWorked(error) {
            guard try tab() != nil else { throw error }
        }
    }

    private func mayBeStarting(_ id: String) -> Bool {
        let now = clock()
        unconfirmed = unconfirmed.filter { now.timeIntervalSince($0.value) < 60 }
        return unconfirmed[id] != nil
    }

    /// Sends `text` to the session as his next message. `askID` is the reply he was looking at, or empty when there was none:
    /// once there is a newer one, or he has written there himself, nothing is sent.
    /// `target` is where the card said the answer goes, or nil for a session in Orca. It goes nowhere else.
    public nonisolated func answer(_ sessionID: String, askID: String, target: String? = nil, text: String) async -> ActionError? {
        let tapped = thread(sessionID)?.sessions.first { $0.facts.sessionID == sessionID }
        let result = await gate.runInTurn {
            guard let tapped else { throw ActionError.moved }
            try await self.answer(tapped, askID: askID, target: target, text: oneLine(text))
        }
        if case .failure(let error) = result { return error }
        return nil
    }

    // In Orca without an `await`, so nothing of ours can come between the last check and the send.
    private func answer(_ tapped: Session, askID: String, target: String?, text: String) async throws {
        let id = tapped.facts.sessionID
        guard !text.isEmpty else { throw ActionError.nothingToSend }
        let cutoff = clock().addingTimeInterval(-60)
        answered = answered.filter { $0.value.at > cutoff }
        if let last = answered[id], last.askID == askID { throw last.isConfirmed ? ActionError.askChanged : .notConfirmed }
        if tapped.facts.agent != nil, tapped.live?.codexNativeID == nil {
            guard target == nil else { throw ActionError.moved }
            return try await answerCodex(tapped, askID: askID, text: text)
        }

        guard let live = try readAgain(tapped).live else { throw ActionError.moved }
        // Outside Orca only the agent or host can accept a reply without typing into a draft.
        guard let pane = live.orca else {
            guard let target else { throw ActionError.notReady }
            guard let old = tapped.live?.otherApp else { throw ActionError.moved }
            return try await answer(live, at: old, askID: askID, target: target, text: text)
        }
        guard target == nil, let old = tapped.live?.orca else { throw ActionError.moved }
        guard leaf(pane.paneKey) == leaf(old.paneKey) else { throw ActionError.moved }
        guard live.isStatusKnown, live.status == .idle || live.status == .shell else { throw ActionError.notReady }
        guard try readTranscript(of: id).openReply?.id ?? "" == askID else { throw ActionError.askChanged }
        guard try isPromptEmpty(orca.screen(pane.terminal)) else { throw ActionError.promptNotEmpty }

        var sent: SendResult?
        try checkSession(id, isStill: live, in: claude.appending(path: "sessions"), process: process)
        do { sent = try orca.send(text, to: pane.terminal) } catch where mayHaveWorked(error) {}
        guard sent?.blocked == nil else { throw ActionError.notReady }
        let isConfirmed = sent?.stages.contains("turn_started") == true
        answered[id] = (askID, clock(), isConfirmed)
        guard isConfirmed else { throw ActionError.notConfirmed }
    }

    private func answerCodex(_ tapped: Session, askID: String, text: String) async throws {
        let id = tapped.facts.sessionID
        guard !isCodexCommand(text) else { throw ActionError.notReady }
        let pane = try paneToAnswer(tapped, askID: askID)
        let at = clock()
        var sent: SendResult?
        do { sent = try orca.send(text, to: pane.terminal) } catch where mayHaveWorked(error) {}
        guard sent?.blocked == nil else { throw ActionError.notReady }
        var isConfirmed = sent?.stages.contains("turn_started") == true
        answered[id] = (askID, clock(), isConfirmed)
        // Orca can hear of the turn from another pane, the one that Codex's daemon was started in. The session's file has his message all the same.
        let end = Date.now.addingTimeInterval(min(limits.run, 5))
        while !isConfirmed {
            if let writtenAt = try? agents?.check(id, orca: orca, now: clock()).facts.lastHumanAt, writtenAt >= at { isConfirmed = true; break }
            guard Date.now < end else { throw ActionError.notConfirmed }
            try await Task.sleep(for: .milliseconds(200))
        }
        answered[id] = (askID, clock(), isConfirmed)
    }

    /// The pane to type the answer into, after every check. Throws for any agent but Codex, and for a pane that is only a guess.
    private func paneToAnswer(_ tapped: Session, askID: String) throws -> OrcaSpot {
        guard tapped.facts.agent?.id == "codex", let old = tapped.live?.orca, tapped.live?.opensOnly == false else { throw ActionError.notReady }
        let (pane, now) = try checkPane(of: tapped, stillIn: old)
        guard now.live.isStatusKnown, now.live.status == .idle else { throw ActionError.notReady }
        guard now.facts.openReply?.id ?? "" == askID else { throw ActionError.askChanged }
        guard now.isPromptEmpty else { throw ActionError.promptNotEmpty }
        return pane
    }

    /// Another agent's session, read afresh. Throws unless it is proven to be in the pane he saw it in.
    private func checkPane(of tapped: Session, stillIn old: OrcaSpot) throws -> (pane: OrcaSpot, now: AgentNow) {
        guard let agents, hasOrca() else { throw LiveSessionsError.noOrca }
        let id = tapped.facts.sessionID, now: AgentNow
        // The words for `unreadable` are about Claude.
        do { now = try agents.check(id, orca: orca, now: clock()) } catch .unreadable { throw ActionError.unchecked }
        guard now.live.sessionID == id, now.facts.sessionID == id, !now.live.opensOnly,
              let pane = now.live.orca, leaf(pane.paneKey) == leaf(old.paneKey) else { throw ActionError.moved }
        return (pane, now)
    }

    private func answer(_ live: Live, at place: OtherApp, askID: String, target: String, text: String) async throws {
        let id = live.sessionID
        let reply = try checkReply(of: live, at: place, askID: askID)
        guard let route = routes.route(to: live, target: target) else { throw ActionError.moved }
        do {
            try await route.send(text, to: live, target: target, reply: reply) {
                _ = try await self.checkReply(of: live, at: place, askID: askID)
            }
        } catch ActionError.notConfirmed {
            answered[id] = (askID, clock(), false)
            throw ActionError.notConfirmed
        }
        answered[id] = (askID, clock(), true)
    }

    /// The reply he answers, as long as it is the last thing said there and the session has stopped in the same `place`.
    private func checkReply(of live: Live, at place: OtherApp, askID: String) throws -> Reply {
        let id = live.sessionID
        if let native = live.codexNativeID {
            let list = t3.others(now: clock())
            let matches = list.sessions.filter { $0.live.sessionID == id }
            guard list.known != nil, matches.count == 1, let one = matches.first,
                  // Only the link: `seenAt` changes when he only looks at the thread.
                  one.live.codexNativeID == native, one.live.otherApp?.link == place.link else { throw ActionError.moved }
            guard one.live.status == .idle else { throw ActionError.notReady }
            guard let reply = one.facts.openReply, reply.id == askID, !askID.isEmpty else { throw ActionError.askChanged }
            return reply
        }
        let reply = try readTranscript(of: id).openReply
        guard reply?.id ?? "" == askID else { throw ActionError.askChanged }
        guard let reply, !reply.id.isEmpty else { throw ActionError.notReady }
        let now = clock()
        try checkSession(id, isStillAt: place, in: claude.appending(path: "sessions"), t3: t3.all(now: now), now: now, process: process)
        return reply
    }

    /// Closes these sessions' panes and leaves them off the row from now on, but only after 8 seconds in which he can undo it.
    /// `asked` are the ones still doing something that he agreed to stop. Any other has to be as he saw it.
    public nonisolated func delete(_ sessionIDs: [String], asked: Set<String> = [], mayClose: Set<String>) -> UndoToken {
        let at = clock()
        let tapped = sessionIDs.map { id in
            (id, thread(id)?.sessions.first { $0.facts.sessionID == id && (!$0.canUsePane || mayClose.contains(id)) })
        }
        return UndoToken(ids: sessionIDs, at: at, end: Task { await self.finish(tapped, asked: asked, at: at) })
    }

    /// Works at any time. What is closed by then stays closed, and its photo comes back.
    public nonisolated func undo(_ token: UndoToken) {
        token.end.cancel()
        _ = try? memory.change { saved in
            for id in token.ids where saved.deletedAt[id] == token.at { saved.deletedAt[id] = nil }
        }
    }

    private func finish(_ tapped: [(id: String, session: Session?)], asked: Set<String>, at: Date) async -> [String: ActionError] {
        async let waited: Void = undoTime.sleep(for: .seconds(8))
        var prompts: [String: String] = [:]
        for (id, session) in tapped {
            guard let session, session.facts.agent == nil, let pane = session.live?.orca, let prompt = try? prompt(on: orca.screen(pane.terminal)) else { continue }
            // Read later than the tap, it may hold what he typed since.
            if clock().timeIntervalSince(at) < 0.5 { prompts[id] = prompt }
        }
        do { try await waited } catch { return [:] }

        let before = prompts
        let result = await gate.runInTurn {
            var failed: [String: ActionError] = [:]
            for (id, session) in tapped where !Task.isCancelled {
                do {
                    guard let session else { throw ActionError.moved }
                    try await self.delete(session, isAsked: asked.contains(id), at: at, prompt: before[id])
                } catch let error as ActionError {
                    failed[id] = error
                } catch OrcaError.unsent(let code) {
                    failed[id] = .orca(code)
                } catch {
                    failed[id] = .unchecked
                }
            }
            return failed
        }
        return (try? result.get()) ?? [:]
    }

    private func delete(_ tapped: Session, isAsked: Bool, at: Date, prompt: String?) async throws {
        let pane: OrcaSpot?
        do { pane = try paneToClose(tapped, isAsked: isAsked, since: at, prompt: prompt) } catch where Task.isCancelled { return }
        // The checks take a moment, and Undo works during them too.
        if Task.isCancelled { return }
        if let pane {
            // Without an `await` since the first check, so nothing of ours can come between.
            do { try orca.close(pane.terminal) } catch where mayHaveWorked(error) {
                guard await isGone(pane.paneKey) else { throw ActionError.notConfirmed }
            }
        }
        var isUndone = false
        try memory.change { saved in
            isUndone = Task.isCancelled
            if !isUndone { saved.deletedAt[tapped.facts.sessionID] = at }
        }
        if isUndone, pane != nil { throw ActionError.closedAlready }
    }

    /// Nil when there is nothing to close. Throws when he may have gone back to the session, or when anything can't be read.
    private func paneToClose(_ tapped: Session, isAsked: Bool, since at: Date, prompt before: String?) throws -> OrcaSpot? {
        let id = tapped.facts.sessionID
        guard let was = tapped.live else {
            if tapped.facts.agent != nil, try readAgain(tapped).live != nil { throw ActionError.changed }
            let now = clock()
            if try lookAgain(t3: t3.all(now: now), now: now).live.contains(where: { $0.sessionID == id }) { throw ActionError.changed }
            if mayBeStarting(id) { throw ActionError.notConfirmed }
            return nil
        }
        // It only leaves the row there, and goes on. Its window belongs to that app.
        guard tapped.canUsePane, let old = was.orca else { return nil }
        guard let live = try readAgain(tapped).live else { return nil }
        if tapped.facts.agent != nil {
            let (pane, now) = try checkPane(of: tapped, stillIn: old)
            guard now.live.isStatusKnown, now.live.status == .idle, now.isPromptEmpty,
                  now.facts.lastTypedAt ?? at <= at, now.facts.lastMessageAt <= at else { throw ActionError.changed }
            return pane
        }
        guard let pane = live.orca, leaf(pane.paneKey) == leaf(old.paneKey) else { throw ActionError.moved }
        guard live.isStatusKnown else { throw LiveSessionsError.unreadable }
        // One that had stopped by the tap, or stood at a menu, goes on only because he went back to it.
        let stopsWork = isAsked && (was.status == .busy || was.status == .shell)
        guard stopsWork || live.status == was.status && (was.status == .idle || was.status == .waiting && isAsked) else { throw ActionError.changed }
        let screen = try orca.screen(pane.terminal)
        let now = try prompt(on: screen)
        guard before.map({ $0 == now }) ?? isPromptEmpty(screen) else { throw ActionError.changed }
        // After the prompt, so an Enter between the two is in it. A menu he answered leaves only its result there, no words of his.
        let facts = try readTranscript(of: id)
        guard facts.lastTypedAt ?? at <= at, stopsWork || facts.lastMessageAt <= at else { throw ActionError.changed }
        try checkSession(id, isStill: live, in: claude.appending(path: "sessions"), process: process)
        return pane
    }

    private func isGone(_ paneKey: String) async -> Bool {
        let end = Date.now.addingTimeInterval(limits.show)
        while true {
            if let panes = try? orca.terminals().panes, !panes.contains(where: { leaf($0.paneKey) == leaf(paneKey) }) { return true }
            if Date.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// The session's transcript as it is on the disk right now.
    private func readTranscript(of id: String) throws -> Facts {
        func read(_ files: [URL]) throws -> Facts? {
            try files.compactMap { try readFacts($0, after: nil, from: 0).facts }.max { $0.lastMessageAt < $1.lastMessageAt }
        }
        // When it isn't where it was, it is looked for everywhere.
        if let facts = try? read(transcripts(id)) { return facts }
        let files = try transcriptFiles(in: claude.appending(path: "projects"), changedSince: .distantPast).files.filter { $0.lastPathComponent == "\(id).jsonl" }
        guard let facts = try read(files) else { throw LiveSessionsError.unreadable }
        return facts
    }

    /// False when the session isn't seen like that within `seconds`.
    private func wait(_ seconds: Double, for tapped: Session, until isDone: (Live) -> Bool) async throws -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while true {
            if let now = try? readAgain(tapped).live, isDone(now) { return true }
            if Date.now >= end { return false }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Where the tapped session runs right now, or nil when it is closed. Ask this just before anything that can't be undone.
    /// Throws `moved` when its pane holds another session now, or when it runs where no pane is known.
    private func readAgain(_ tapped: Session) throws -> (live: Live?, worktrees: [OrcaWorktree], inT3: T3Thread?, found: AgentsFound) {
        let id = tapped.facts.sessionID, at = clock(), threads = t3.all(now: at)
        let now = try lookAgain(t3: threads, now: at)
        var found = AgentsFound()
        if tapped.facts.agent != nil, let agents {
            found = agents.look(orca: hasOrca() ? orca : nil, taken: Set(now.live.compactMap { $0.orca.map { leaf($0.paneKey) } }), now: clock(), forAction: true)
        }
        let all = now.live + found.live
        let live = all.first { $0.sessionID == id }
        let pane = tapped.live?.orca.map { leaf($0.paneKey) }
        if live == nil {
            if now.running.values.contains(id), !now.closedInT3.contains(id) { throw ActionError.moved }
            if pane != nil, all.contains(where: { $0.orca.map { leaf($0.paneKey) } == pane }) { throw ActionError.moved }
        }
        return (live, now.worktrees, threads[id], found)
    }

    private func lookAgain(t3: [String: T3Thread], now: Date) throws -> (live: [Live], worktrees: [OrcaWorktree], running: [Int32: String], closedInT3: Set<String>) {
        let running = hasOrca()
        do {
            return try liveSessions(orca: running ? orca : nil, claudeSessionsFolder: claude.appending(path: "sessions"), t3: t3, now: now, process: process)
        } catch LiveSessionsError.unreadable {
            throw ActionError.unreadable
        } catch where !running {
            throw ActionError.unreadable
        }
    }
}

/// The worktree a closed session is resumed in: the closest one around its folder, and of two with the same path the one it last ran in.
func worktreeToReopen(_ facts: Facts, among worktrees: [OrcaWorktree], last: String?) throws(ActionError) -> OrcaWorktree {
    try checkFolder(facts)
    let closest = closestWorktrees(to: facts.cwd, among: worktrees)
    guard let worktree = closest.first(where: { $0.id == last }) ?? closest.first else { throw .noWorkspace }
    return worktree
}

func checkFolder(_ facts: Facts) throws(ActionError) {
    guard isAbsolute(facts.cwd), facts.cwd.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
          (try? URL(filePath: facts.cwd).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { throw .folderGone }
    let id = facts.ownID
    if let agent = facts.agent {
        guard !facts.isInT3, facts.sessionID == agent.id + ":" + id, facts.resumeProgram != nil else { throw .unreadable }
    }
    guard !id.isEmpty, !id.hasPrefix("-"), id.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { throw .unreadable }
}

extension Facts {
    /// The session's id as its agent knows it.
    var ownID: String { agent.map { String(sessionID.dropFirst($0.id.count + 1)) } ?? sessionID }
}

/// Codex runs a line that begins with `!` or `/`, and opens a list at a word with `@` or `$`, where Enter picks something.
private func isCodexCommand(_ text: String) -> Bool {
    // By scalars, because an accent after the sign makes another character of it.
    func begins(_ part: Substring, with signs: Set<Unicode.Scalar>) -> Bool { part.unicodeScalars.first.map(signs.contains) ?? false }
    return begins(text[...], with: ["!", "/"]) || text.split(whereSeparator: \.isWhitespace).contains { begins($0, with: ["@", "$"]) }
}

/// Claude's prompt is the last line that starts with `❯`. His earlier messages start with it too, but never stand alone.
private func isPromptEmpty(_ screen: OrcaScreen) -> Bool {
    (try? prompt(on: screen)) == "❯"
}

/// What stands in the prompt and isn't sent, or `❯` when it is empty. In a menu it is his last message instead.
private func prompt(on screen: OrcaScreen) throws -> String {
    guard screen.source == "screen" else { throw OrcaError.unreadable }
    if let draft = screen.draft, !draft.isEmpty { return draft }
    return screen.lines.last { $0.hasPrefix("❯") }?.trimmingCharacters(in: .whitespaces) ?? ""
}

/// Without line breaks and control characters, so nothing in it can act as a key.
private func oneLine(_ text: String) -> String {
    let parts = text.split { $0.unicodeScalars.contains { [.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) } }
    let line = parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    // Claude takes a backslash right before Enter as a line break, and would not send it.
    return line.hasSuffix("\\") ? line + " " : line
}

/// No other error proves that nothing happened. Orca can still give `terminal_handle_stale` after it has pressed Enter.
private func mayHaveWorked(_ error: any Error) -> Bool {
    if case OrcaError.unsent = error { false } else { true }
}
