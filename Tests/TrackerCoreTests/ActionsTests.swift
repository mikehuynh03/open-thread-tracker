import Foundation
import Synchronization
import Testing
@testable import TrackerCore

private let start = Date(timeIntervalSince1970: 1_772_442_000)

/// A session that runs as pid 1 is in the pane `t1:1` with the handle `term_1`, and so on.
private final class FakeOrca: Orca {
    struct Desk {
        var worktrees: [(id: String, path: String)] = [("w", "/")]
        var onWorktrees: @Sendable () throws -> Void = {}
        var panes = [1, 2]
        var front = 2
        var works = true
        var calls: [String] = []
        /// Whether Orca was in front by the time the page was looked up.
        var wasRaisedFirst = false
        var raiseError: (any Error & Sendable)?
        /// Runs while the page's address is looked up.
        var onAddress: @Sendable () -> Void = {}
        /// `create` puts the new tab, the first one, on show. Then it runs this, and fails with `createError` if there is one.
        var onCreate: @Sendable () -> Void = {}
        var createError: (any Error & Sendable)?
        var screen = OrcaScreen(lines: ["❯ Dig a pond", "  Shall I line it?", "────", "❯\u{a0}", "────"], source: "screen", draft: nil)
        var screenError: (any Error & Sendable)?
        /// Runs in the middle of every `screen`.
        var onScreen: @Sendable () -> Void = {}
        var stages = ["input_accepted", "turn_started"]
        var blocked: String?
        var sendError: (any Error & Sendable)?
        /// What `close` throws, and whether the pane goes all the same.
        var closeError: (any Error & Sendable)?
        var closes = true
        var browserTabs: [OrcaBrowserTab] = []
        var browserError: (any Error & Sendable)?
        var createTabError: (any Error & Sendable)?
        /// Runs once a new browser tab is there.
        var onBrowserTab: @Sendable () -> Void = {}
        var now = start
    }
    let desk = Mutex(Desk())
    /// `show`, `send` and `close` hang as long as this is true.
    let isHeld = Mutex(false)
    let isActing = Mutex(false)
    private func hang() {
        isActing.withLock { $0 = true }
        while isHeld.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.005) }
    }

    func worktrees() throws -> [OrcaWorktree] {
        try desk.withLock { $0.onWorktrees }()
        return try desk.withLock { desk in
            guard desk.works else { throw OrcaError.unreadable }
            return desk.worktrees.map { OrcaWorktree(id: $0.id, path: $0.path, project: "garden", isActive: true, statusLines: [:]) }
        }
    }
    func terminals() throws -> OrcaTerminals {
        desk.withLock { desk in
            OrcaTerminals(panes: desk.panes.map { OrcaPane(handle: "term_\($0)", paneKey: "t\($0):\($0)", worktreeID: "w", worktreePath: "/") },
                          tabs: desk.panes.map { OrcaTab(worktreeID: "w", id: "t\($0)", title: nil, activeLeafID: "\($0)", isActive: $0 == desk.front) })
        }
    }
    func screen(_ terminal: String) throws -> OrcaScreen {
        desk.withLock { $0.onScreen }()
        return try desk.withLock { desk in
            if let error = desk.screenError { throw error }
            return desk.screen
        }
    }
    func show(_ terminal: String) throws {
        hang()
        desk.withLock {
            $0.calls.append("show \(terminal)")
            $0.front = Int(terminal.dropFirst(5))!
        }
    }
    func send(_ text: String, to terminal: String) throws -> SendResult {
        hang()
        return try desk.withLock { desk in
            desk.calls.append("send \(terminal) | \(text)")
            if let error = desk.sendError { throw error }
            return SendResult(stages: desk.stages, blocked: desk.blocked)
        }
    }
    func close(_ terminal: String) throws {
        hang()
        try desk.withLock { desk in
            desk.calls.append("close \(terminal)")
            if desk.closes { desk.panes.removeAll { "term_\($0)" == terminal } }
            if let error = desk.closeError { throw error }
        }
    }
    func create(worktree: String, command: String, title: String) throws -> String {
        let (created, error) = desk.withLock { desk in
            desk.calls.append("create \(worktree) | \(command) | \(title)")
            desk.front = 1
            return (desk.onCreate, desk.createError)
        }
        created()
        if let error { throw error }
        return "term_1"
    }
}

extension FakeOrca {
    func browserTabs() throws -> [OrcaBrowserTab] {
        try desk.withLock { desk in
            if let error = desk.browserError { throw error }
            return desk.browserTabs
        }
    }
    func show(browserTab id: String, in worktree: String) throws { desk.withLock { $0.calls.append("page \(id) in \(worktree)") } }
    func createBrowserTab(_ url: String, in worktree: String) throws {
        let (created, error) = desk.withLock { desk in
            desk.calls.append("new page \(url) in \(worktree)")
            return (desk.onBrowserTab, desk.createTabError)
        }
        created()
        if let error { throw error }
    }
}

/// A clock that moves only when a test says so.
private final class StillClock: Clock {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (one: Instant, other: Instant) -> Bool { one.offset < other.offset }
    }
    private struct Sleeper {
        let deadline: Instant
        let wake: CheckedContinuation<Void, any Error>
    }
    private struct Held {
        var now = Instant(offset: .zero)
        var sleepers: [UUID: Sleeper] = [:]
    }
    private let held = Mutex(Held())
    var now: Instant { held.withLock { $0.now } }
    private var sleepers: Int { held.withLock { $0.sleepers.count } }
    let minimumResolution = Duration.zero

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in add(Sleeper(deadline: deadline, wake: wake), id) }
        } onCancel: {
            held.withLock { _ = $0.sleepers.removeValue(forKey: id)?.wake.resume(throwing: CancellationError()) }
        }
    }
    private func add(_ sleeper: Sleeper, _ id: UUID) {
        held.withLock { held in
            if Task.isCancelled { sleeper.wake.resume(throwing: CancellationError()) } else { held.sleepers[id] = sleeper }
        }
    }
    /// Once this many wait on it.
    func advance(_ seconds: Double, sleepers count: Int = 1) async throws {
        for _ in 0..<400 where sleepers != count { try await Task.sleep(for: .milliseconds(5)) }
        #expect(sleepers == count)
        held.withLock { held in
            held.now = held.now.advanced(by: .seconds(seconds))
            for (id, sleeper) in held.sleepers where sleeper.deadline <= held.now {
                held.sleepers[id] = nil
                sleeper.wake.resume()
            }
        }
    }
}

#if os(macOS)
let zed = "/Applications/Zed.app"
#else
let zed = "/opt/zed/zed-editor"
#endif

private final class FakeApps: OtherApps {
    let calls = Mutex<[String]>([])
    /// Whether there is a window that can start a session again. It does this then.
    let onResume = Mutex<(@Sendable () -> Void)?>(nil)
    let works = Mutex(true)
    /// What went wrong on the way to the app's window.
    let hidden = Mutex<ActionError?>(nil)

    private func note(_ call: String) throws {
        calls.withLock { $0.append(call) }
        if !works.withLock({ $0 }) { throw CocoaError(.fileNoSuchFile) }
    }
    func show(_ place: OtherApp, folder: String) async throws {
        try note("show \(place.name)\(place.link.map { " by \($0)" } ?? "") at \(folder)")
        if let error = hidden.withLock({ $0 }) { throw error }
    }
    func resume(_ sessionID: String, command: String, folder: String, in app: URL?) async throws -> Bool {
        try note("resume \(sessionID) at \(folder) in \(app?.lastPathComponent ?? "any") | \(command)")
        guard let resumed = onResume.withLock({ $0 }) else { return false }
        resumed()
        if let error = hidden.withLock({ $0 }) { throw error }
        return true
    }
    func browse(_ address: String) async throws { try note("browse \(address)") }
}

/// The session "a" as the string last showed it: open in the first pane, or closed. "b" runs in the second one.
private struct Garden {
    let agents = FakeAgents()
    let route = FakeRoute()
    let orca = FakeOrca()
    let others = FakeApps()
    let undoTime = StillClock()
    let memory: Memory
    let sessions: URL
    let actions: Actions
    let t3: T3Desk

    /// `status` is what "a" was doing. `both` puts "b" on the string too, as the next session of the thread.
    init(shownOpen: Bool = false, page: String? = nil, status: ClaudeStatus = .idle, both: Bool = false, cwd: String = deep, saved: Saved = Saved(worktree: ["a": "w"]), limits: (run: Double, show: Double) = (10, 3),
         transcripts: [URL] = [], place: OtherApp? = nil, hasOrca: Bool = true, isInT3: Bool = false, card: (Facts, Live?)? = nil) throws {
        t3 = try T3Desk()
        let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-actions-\(UUID().uuidString)")
        let sessions = folder.appending(path: "claude/sessions")
        self.sessions = sessions
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        memory = Memory(Store(folder: folder.appending(path: "data")))
        try memory.change { $0 = saved }
        func facts(_ id: String, _ prompt: String) -> Facts {
            var facts = Facts(sessionID: id, cwd: cwd, firstPrompt: prompt, startedAt: start, lastMessageAt: start)
            facts.isInT3 = isInT3
            return facts
        }
        func live(_ id: String, _ pane: Int, _ status: ClaudeStatus) -> Live {
            if let place, id == "a" { return Live(sessionID: id, status: status, spot: .app(place), project: "garden") }
            return Live(sessionID: id, status: status, paneKey: "t\(pane):\(pane)", terminal: "term_\(pane)", worktreeID: "w", project: "garden", tabName: nil, statusLine: nil, isFront: false)
        }
        let thread = buildThreads(facts: card.map { [$0.0] } ?? (both ? [facts("a", "You are session pond-1."), facts("b", "You are session pond-2.")] : [facts("a", "Dig a pond")]),
                                  live: card.map { [$0.1].compactMap { $0 } } ?? (shownOpen ? [live("a", 1, status), live("b", 2, .idle)] : []), worktrees: [], saved: Saved(), now: start)[0]
        actions = Actions(orca: orca, hasOrca: { hasOrca }, others: others, routes: AnswerRoutes([route]), claude: folder.appending(path: "claude"), t3: T3Threads(home: t3.home), agents: agents, memory: memory,
                          process: { pid in ClaudeProcess(environment: ["ORCA_PANE_KEY": "t\(pid):\(pid)", "TERM_PROGRAM": pid < 9 ? "Orca" : "zed"], tty: "tty\(pid)", isForeground: true, startedAt: start,
                                                           app: URL(filePath: pid < 9 ? "/Applications/Orca.app" : zed), parents: [pid]) },
                          thread: { id in thread.sessions.contains { $0.facts.sessionID == id } ? thread : nil }, transcripts: { _ in transcripts }, raiseOrca: { [orca] in
                              // Orca isn't there at once.
                              try await Task.sleep(for: .milliseconds(20))
                              try orca.desk.withLock {
                                  $0.calls.append("raise")
                                  if let error = $0.raiseError { throw error }
                              }
                          },
                          page: { _ in page }, address: { [orca] page in
                              orca.desk.withLock { desk in
                                  desk.wasRaisedFirst = desk.calls.contains("raise")
                                  return desk.onAddress
                              }()
                              return "http://lavish\(page)"
                          }, limits: limits, undoTime: undoTime, clock: { [orca] in orca.desk.withLock { $0.now } })
        if hasOrca { try run("b", pid: 2) }
        set { $0.onCreate = { try? write("a", pid: 1, in: sessions) } }
    }

    func run(_ id: String, pid: Int, status: String? = "idle") throws { try write(id, pid: pid, status: status, in: sessions) }
    /// Adds a message to a transcript: his, or a reply with this id.
    func say(_ reply: String? = nil, in id: String = "a", at second: Double) throws {
        try add(#"{"type":"\#(reply == nil ? "user" : "assistant")","uuid":"\#(reply ?? "his")",TIME,"entrypoint":"cli","cwd":"/g",\#(reply == nil ? #""origin":{"kind":"human"},"# : "")"message":{"content":[{"type":"text","text":"Words"}]}}"#, to: id, at: second)
    }
    func add(_ line: String, to id: String = "a", at second: Double) throws {
        let folder = sessions.deletingLastPathComponent().appending(path: "projects/-g")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let time = start.addingTimeInterval(second).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let file = folder.appending(path: "\(id).jsonl")
        try (((try? Data(contentsOf: file)) ?? Data()) + Data((line.replacing("TIME", with: #""timestamp":"\#(time)""#) + "\n").utf8)).write(to: file)
    }
    func set(_ change: (inout FakeOrca.Desk) -> Void) { orca.desk.withLock { change(&$0) } }
    var calls: [String] { orca.desk.withLock { $0.calls } }
    var creates: Int { calls.count { $0.hasPrefix("create") } }
}

private func write(_ id: String, pid: Int, status: String? = "idle", in sessions: URL) throws {
    let words = Data(#"{"pid":\#(pid),"sessionId":"\#(id)",\#(status.map { #""status":"\#($0)","# } ?? "")"kind":"interactive","entrypoint":"cli"}"#.utf8)
    let file = sessions.appending(path: "\(pid).json")
    #if os(Windows)
    // A virus scanner can hold the old one for a moment, and then it can't be replaced.
    for _ in 0 ..< 100 {
        if (try? words.write(to: file, options: .atomic)) != nil { return }
        Thread.sleep(forTimeInterval: 0.01)
    }
    #endif
    try words.write(to: file, options: .atomic)
}

/// After any of these the command may have worked. Orca can give the ones about the terminal after it has pressed Enter, too.
private let unclear: [(any Error & Sendable)?] = [nil, CommandTimeout(), OrcaError.unreadable]
    + ["runtime_timeout", "runtime_unavailable", "invalid_runtime_response", "incompatible_runtime", "agent_prompt_blocked", "terminal_handle_stale", "unheard_of"].map(OrcaError.refused)

#if os(Windows)
private let reopened = "cd -LiteralPath 'C:/Windows/System32'; if ($?) { claude --resume 'a' }"
#else
private let reopened = "cd '/usr/bin' && claude --resume 'a'"
#endif

// MARK: Opening in Orca

@Test func openingShowsTheSessionsOwnPaneAndRaisesOrca() async throws {
    let garden = try Garden(shownOpen: true)
    try garden.run("a", pid: 1)
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls == ["show term_1", "raise"])
}

@Test func thePageOpensBetweenTwoShowsOfItsSession() async throws {
    // Orca puts a new page on a side that isn't active, so the session has to be. And the keyboard ends where the last one opens.
    let garden = try Garden(shownOpen: true, page: "/beds")
    try garden.run("a", pid: 1)
    #expect(await garden.actions.open("a", withPage: true) == nil)
    #expect(garden.calls == ["show term_1", "raise", "new page http://lavish/beds in w", "show term_1"])
    // Lavish can take a while to start, and he shouldn't wait for it in another app.
    #expect(garden.orca.desk.withLock { $0.wasRaisedFirst })
}

@Test func aSlowPageDoesNotPullHimBackFromAnotherTab() async throws {
    let garden = try Garden(shownOpen: true, page: "/beds", limits: (0.1, 0.1))
    try garden.run("a", pid: 1)
    let orca = garden.orca
    garden.set { $0.onAddress = { orca.desk.withLock { $0.now += 4; $0.front = 2 } } }
    #expect(await garden.actions.open("a", withPage: true) == .pageNotOpened)
    #expect(garden.calls == ["show term_1", "raise"])
}

@Test func noPageOpensForASessionThatMovedWhileLavishStarted() async throws {
    let garden = try Garden(shownOpen: true, page: "/beds", limits: (0.1, 0.1))
    try garden.run("a", pid: 1)
    let sessions = garden.sessions
    garden.set { $0.onAddress = { try? write("c", pid: 1, in: sessions) } }
    #expect(await garden.actions.open("a", withPage: true) == .notConfirmed)
    #expect(garden.calls == ["show term_1", "raise"])
}

@Test func thePageStillOpensWhenOrcaCannotBeRaised() async throws {
    let garden = try Garden(shownOpen: true, page: "/beds")
    try garden.run("a", pid: 1)
    garden.set { $0.raiseError = OrcaError.unreadable }
    #expect(await garden.actions.open("a", withPage: true) != nil, "and he hears of it")
    #expect(garden.calls == ["show term_1", "raise", "new page http://lavish/beds in w", "show term_1"])
}

@Test func aReopenedSessionThatRunsIsKnownToRunWhenOrcaCannotBeRaised() async throws {
    let garden = try Garden()
    garden.set { $0.raiseError = OrcaError.unreadable }
    #expect(await garden.actions.open("a") == .orca("\(OrcaError.unreadable)"))
    // It ended since. Opening it again is no second Claude, so it isn't refused.
    try FileManager.default.removeItem(at: garden.sessions.appending(path: "1.json"))
    garden.set { $0.raiseError = nil }
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.creates == 2)
}

@Test func aTabThatShowsThePageIsUsedAgain() async throws {
    let garden = try Garden(shownOpen: true, page: "/beds")
    try garden.run("a", pid: 1)
    garden.set { $0.browserTabs = [OrcaBrowserTab(id: "1", url: "http://lavish/herbs", worktreeID: "w"), OrcaBrowserTab(id: "2", url: "http://lavish/beds", worktreeID: "v"),
                                   OrcaBrowserTab(id: "3", url: "http://lavish/beds?at=2", worktreeID: "w")] }
    #expect(await garden.actions.open("a", withPage: true) == nil)
    #expect(garden.calls == ["show term_1", "raise", "page 3 in w", "show term_1"])
}

@Test func theSessionOpensWithoutAPageThatFails() async throws {
    let garden = try Garden(shownOpen: true, page: "/beds")
    try garden.run("a", pid: 1)
    garden.set { $0.browserError = CommandTimeout() }
    #expect(await garden.actions.open("a", withPage: true) == .pageNotOpened)
    #expect(garden.calls == ["show term_1", "raise", "show term_1"])

    // It ended since he saw the button.
    let ended = try Garden(shownOpen: true)
    try ended.run("a", pid: 1)
    #expect(await ended.actions.open("a", withPage: true) == .pageNotOpened)
    #expect(ended.calls == ["show term_1", "raise", "show term_1"])
}

@Test(arguments: [true, false])
func aSlowPageCountsAsOpenOnceItsTabIsThere(isThere: Bool) async throws {
    let garden = try Garden(shownOpen: true, page: "/beds")
    try garden.run("a", pid: 1)
    let orca = garden.orca
    garden.set { desk in
        desk.createTabError = CommandTimeout()
        desk.onBrowserTab = { if isThere { orca.desk.withLock { $0.browserTabs = [OrcaBrowserTab(id: "1", url: "http://lavish/beds", worktreeID: "w")] } } }
    }
    #expect(await garden.actions.open("a", withPage: true) == (isThere ? nil : .pageNotOpened))
    #expect(garden.calls == ["show term_1", "raise", "new page http://lavish/beds in w", "show term_1"])
}

@Test func theSessionStaysOpenWhenOrcaCannotBeReadAfterThePage() async throws {
    let garden = try Garden(shownOpen: true, page: "/beds")
    try garden.run("a", pid: 1)
    let orca = garden.orca
    garden.set { $0.onBrowserTab = {
        orca.desk.withLock { $0.works = false }
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.3)
            orca.desk.withLock { $0.works = true }
        }
    } }
    #expect(await garden.actions.open("a", withPage: true) == nil)
    #expect(garden.calls.first == "show term_1")
}

@Test func noPageOpensForASessionThatMoved() async throws {
    let garden = try Garden(shownOpen: true, page: "/beds")
    try garden.run("c", pid: 1)
    #expect(await garden.actions.open("a", withPage: true) == .moved)
    #expect(garden.calls == [])
}

@Test func aSessionThatMovedWhileItsPageOpenedIsLeftAlone() async throws {
    let garden = try Garden(shownOpen: true, page: "/beds", limits: (0.1, 0.1))
    try garden.run("a", pid: 1)
    let sessions = garden.sessions
    garden.set { $0.onBrowserTab = { try? write("c", pid: 1, in: sessions) } }
    #expect(await garden.actions.open("a", withPage: true) == .notConfirmed)
    #expect(garden.calls == ["show term_1", "raise", "new page http://lavish/beds in w"])
}

@Test func aSecondTapWhileOneRunsIsRefused() async throws {
    let garden = try Garden(shownOpen: true)
    try garden.run("a", pid: 1)
    garden.orca.isHeld.withLock { $0 = true }
    let first = Task { await garden.actions.open("a") }
    for _ in 0..<400 where !garden.orca.isActing.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
    #expect(await garden.actions.open("a") == .busy)
    garden.orca.isHeld.withLock { $0 = false }
    #expect(await first.value == nil)
    #expect(garden.calls == ["show term_1", "raise"])
    #expect(await garden.actions.open("a") == nil)
}

@Test func aPaneThatHoldsAnotherSessionNowIsLeftAlone() async throws {
    let garden = try Garden(shownOpen: true)
    try garden.run("c", pid: 1)
    #expect(await garden.actions.open("a") == .moved)
    #expect(garden.calls == [])
    #expect(await garden.actions.open("not on the string") == .moved)
}

// MARK: Other apps

@Test func aSessionThatRunsOutsideOrcaIsNotStartedTwice() async throws {
    let garden = try Garden()
    try garden.run("a", pid: 9)
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls == [])
    #expect(garden.others.calls.withLock { $0 } == ["show Zed at \(deep)"])
}

@Test(arguments: [true, false]) func aSessionInAnotherAppIsShownThereAndCountsAsSeen(hasOrca: Bool) async throws {
    let garden = try Garden(shownOpen: true, page: "/beds", place: OtherApp(app: URL(filePath: zed)), hasOrca: hasOrca)
    try garden.run("a", pid: 9)
    garden.set { $0.now += 10 }
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.others.calls.withLock { $0 } == ["show Zed at \(deep)"])
    #expect(try garden.memory.change().seenAt == ["a": start.addingTimeInterval(10)])
    #expect(await garden.actions.open("a", withPage: true) == nil)
    #expect(garden.others.calls.withLock { $0 }.last == "browse http://lavish/beds")
    #expect(garden.calls == [])
}

@Test func anAppThatDoesNotOpenIsSaidSoAndNothingCountsAsSeen() async throws {
    let garden = try Garden(shownOpen: true, place: OtherApp(app: URL(filePath: zed)))
    try garden.run("a", pid: 9)
    garden.others.works.withLock { $0 = false }
    #expect(await garden.actions.open("a") == .notShown)
    #expect(try garden.memory.change().seenAt == [:])
}

@Test func aSessionInAnotherAppIsNeverTypedIntoOrClosed() async throws {
    for status in [ClaudeStatus.idle, .busy, .waiting] {
        let garden = try Garden(shownOpen: true, status: status, place: OtherApp(app: URL(filePath: zed)))
        try garden.run("a", pid: 9, status: status.rawValue)
        try garden.say("r", at: 0)
        #expect(await garden.actions.answer("a", askID: "r", text: "Plant it") == .notReady)
        #expect(try await garden.delete("a") == [:])
        #expect(try garden.deletedAt.keys.sorted() == ["a"])
        #expect(garden.calls == [])
        #expect(garden.others.calls.withLock { $0 } == [])
    }
}

@Test(arguments: [ActionError.outOfSight("Zed"), .jumpLost("Zed")])
func anAppThatStaysOutOfSightIsNamedAndNothingCountsAsSeen(error: ActionError) async throws {
    let garden = try Garden(shownOpen: true, page: "/beds", place: OtherApp(app: URL(filePath: zed)))
    try garden.run("a", pid: 9)
    garden.others.hidden.withLock { $0 = error }
    #expect(await garden.actions.open("a") == error)
    #expect(await garden.actions.open("a", withPage: true) == error)
    #expect(garden.others.calls.withLock { $0 }.last == "browse http://lavish/beds", "his page opens all the same")
    #expect(try garden.memory.change().seenAt == [:])
}

@Test func aSessionStartedOutOfSightIsKnownToRun() async throws {
    let garden = try Garden(saved: Saved(app: ["a": "/Applications/Cursor.app"]))
    let sessions = garden.sessions
    garden.others.onResume.withLock { $0 = { try? write("a", pid: 9, in: sessions) } }
    garden.others.hidden.withLock { $0 = .outOfSight("Cursor") }
    #expect(await garden.actions.open("a") == .outOfSight("Cursor"))
    // Closed again, it can be started again at once. One in doubt couldn't for a minute.
    try FileManager.default.removeItem(at: sessions.appending(path: "9.json"))
    garden.others.hidden.withLock { $0 = nil }
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.others.calls.withLock { $0 }.count == 2)
}

@Test func aLostJumpReadsDifferentlyFromOneThatFailedOnce() {
    #expect(ActionError.outOfSight("Orca").message == "Couldn't go to Orca. Switch to it yourself.")
    #expect(ActionError.jumpLost("Orca").message == "macOS blocks the jump to Orca. Switch to it yourself.")
}

@Test func anEditorOpensTheCurrentFolderEvenIfTheTranscriptStartedElsewhere() async throws {
    let garden = try Garden(shownOpen: true, place: OtherApp(app: URL(filePath: zed)), hasOrca: false)
    try garden.run("lingering-orca", pid: 2)
    try Data(#"{"pid":9,"sessionId":"a","kind":"interactive","entrypoint":"cli","cwd":"\#(middle)"}"#.utf8)
        .write(to: garden.sessions.appending(path: "9.json"))
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.others.calls.withLock { $0 } == ["show Zed at \(middle)"])
}

// MARK: T3 Code

private let plums = URL(string: "t3code://threads/env-1/plums")!

@Test func anArchivedThreadOpensInT3WithoutItsFolderUntilDeleted() async throws {
    // A second Claude beside T3's would write to the same transcript, so none is started here. Its folder can be gone too.
    let closed = try Garden(cwd: "/no/such/folder", saved: Saved(), hasOrca: false, isInT3: true)
    try closed.t3.add("a", thread: "plums", used: start, archived: true)
    #expect(await closed.actions.open("a") == nil)
    #expect(closed.others.calls.withLock { $0 } == ["show T3 Code by \(plums) at /no/such/folder"])
    try closed.t3.add("a", thread: "plums", used: start, deleted: true)
    #expect(await closed.actions.open("a") == .moved)
}

@Test(arguments: [true, false]) func aTerminalTurnDoesNotLetTheTrackerStartT3sClaude(hasOrca: Bool) async throws {
    let garden = try Garden(hasOrca: hasOrca)
    try garden.t3.add("a", thread: "plums", used: start, archived: true)
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls.isEmpty)
    #expect(garden.others.calls.withLock { $0 } == ["show T3 Code by \(plums) at \(deep)"])
}

@Test func aThreadT3TakesWhileOrcaAnswersCannotBeStartedAgain() async throws {
    let garden = try Garden()
    garden.set { $0.onWorktrees = { try garden.t3.add("a", thread: "plums", used: start) } }
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls.isEmpty)
    #expect(garden.others.calls.withLock { $0 } == ["show T3 Code by \(plums) at \(deep)"])
}

@Test func aSettledThreadOpensInT3WhileItsClaudeIsStillThere() async throws {
    let garden = try Garden(isInT3: true)
    try garden.t3.add("a", thread: "plums", used: start, #"{"settledOverride":"settled"}"#)
    try Data(#"{"pid":1,"sessionId":"a","kind":"interactive","entrypoint":"t3-code"}"#.utf8).write(to: garden.sessions.appending(path: "1.json"))
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls.isEmpty)
    #expect(garden.others.calls.withLock { $0 } == ["show T3 Code by \(plums) at \(deep)"])
}

@Test func aSessionThatMovedToT3CannotTakeAnAnswerOrCloseItsOldPane() async throws {
    let garden = try grown()
    try garden.t3.add("a", thread: "plums", used: start)
    try Data(#"{"pid":1,"sessionId":"a","kind":"interactive","entrypoint":"t3-code","status":"idle"}"#.utf8).write(to: garden.sessions.appending(path: "1.json"))
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .notReady)
    #expect(try await garden.delete("a") == ["a": .moved])
    #expect(garden.calls.isEmpty)
}

@Test func aBrokenT3DoesNotStopTheSessionsOfATerminal() async throws {
    let garden = try Garden()
    try FileManager.default.removeItem(at: garden.t3.home.appending(path: "userdata/environment-id"))
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.creates == 1)
}

@Test func anUnreadableListIsNoReasonToStartAnotherClaude() async throws {
    let garden = try Garden(isInT3: true)
    try garden.t3.add("a", thread: "plums", used: start, archived: true)
    try FileManager.default.removeItem(at: garden.t3.home.appending(path: "userdata/environment-id"))
    #expect(await garden.actions.open("a") == .unchecked)
    #expect(garden.calls.isEmpty && garden.others.calls.withLock { $0 }.isEmpty)
}

@Test func aDeletedThreadCannotOpenByAnOldLink() async throws {
    let garden = try Garden(shownOpen: true, place: OtherApp(app: nil, link: plums), hasOrca: false, isInT3: true)
    try garden.run("lingering-orca", pid: 2)
    try garden.t3.add("a", thread: "plums", used: start)
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.others.calls.withLock { $0 } == ["show T3 Code by \(plums) at \(deep)"])
    try garden.t3.add("a", thread: "plums", used: start, deleted: true)
    try garden.t3.add("b", "{")
    #expect(await garden.actions.open("a") == .unchecked)
    #expect(garden.others.calls.withLock { $0.count } == 1)
}

// MARK: Reopening

@Test func aClaudeReadErrorWithoutOrcaNamesClaude() async throws {
    let garden = try Garden(hasOrca: false)
    try Data("{".utf8).write(to: garden.sessions.appending(path: "9.json"))
    #expect(await garden.actions.open("a")?.message == "Can't read Claude.")
}

@Test func aSessionClosedInAnotherAppIsStartedAgainThere() async throws {
    let garden = try Garden(saved: Saved(app: ["a": "/Applications/Cursor.app"]))
    let sessions = garden.sessions
    garden.others.onResume.withLock { $0 = { try? write("a", pid: 9, in: sessions) } }
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.others.calls.withLock { $0 } == ["resume a at \(deep) in Cursor.app | \(reopened)"])
    #expect(garden.calls == [])
}

@Test func withoutAWayToStartItTheCommandIsCopied() async throws {
    let unknown = try Garden(saved: Saved())
    #expect(await unknown.actions.open("a") == .copied)
    #expect(unknown.calls.isEmpty)
    let elsewhere = try Garden(saved: Saved(app: ["a": zed]))
    #expect(await elsewhere.actions.open("a") == .copied)
    // It can be asked for again at once: nothing was started.
    #expect(await elsewhere.actions.open("a") == .copied)
    // Nobody who has no Orca needs one for this.
    let none = try Garden(hasOrca: false)
    #expect(await none.actions.open("a") == .copied)
    #expect(none.others.calls.withLock { $0 } == ["resume a at \(deep) in any | \(reopened)"])
    let gone = try Garden(cwd: "/no/such/folder", hasOrca: false)
    #expect(await gone.actions.open("a") == .folderGone)
    #expect(gone.others.calls.withLock { $0 } == [])
}

@Test func twoCopiesCannotBeMistakenForOnePane() async throws {
    let garden = try asking()
    try garden.run("a", pid: 9)
    #expect(await garden.actions.open("a") == .moved)
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .moved)
    #expect(try await garden.delete("a") == ["a": .moved])
    #expect(garden.calls.isEmpty)
}

@Test func aChangedPaneIsCheckedAgainAfterReadingItsScreen() async throws {
    let garden = try asking()
    garden.set { $0.onScreen = { try? garden.run("c", pid: 1) } }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .moved)
    #expect(garden.calls.isEmpty)
}

@Test func aHideFromAnotherAppCannotCloseANewOrcaPane() async throws {
    let garden = try grown()
    let token = garden.actions.delete(["a"], mayClose: [])
    try await garden.undoTime.advance(8)
    #expect(await token.end.value == ["a": .moved])
    #expect(garden.calls.isEmpty)
}

@Test func theLastCheckBeforeClosingRejectsAReplacedPane() async throws {
    let garden = try grown()
    #expect(try await garden.delete("a") {
        garden.set { $0.onScreen = { try? garden.run("c", pid: 1) } }
    } == ["a": .moved])
    #expect(garden.calls.isEmpty)
}

@Test func aClickOnAnOpenCardNeverStartsAClosedSession() async throws {
    let garden = try Garden()
    #expect(await garden.actions.open("a", reopen: false) == .changed)
    #expect(garden.calls.isEmpty)
}

@Test func aReopenNeedsAnAbsoluteSingleLineFolder() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "garden\n\(UUID())")
    #if !os(Windows)
    // Windows allows no such name.
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #endif
    for path in ["", ".", folder.path] {
        let garden = try Garden(cwd: path, hasOrca: false)
        #expect(await garden.actions.open("a") == .folderGone)
        #expect(garden.others.calls.withLock { $0.isEmpty })
    }
}

@Test func aFailedEditorResumeDoesNotBlameOrcaOrStartTwice() async throws {
    let garden = try Garden(saved: Saved(app: ["a": zed]), hasOrca: false)
    garden.others.works.withLock { $0 = false }
    #expect(await garden.actions.open("a") == .notConfirmed)
    #expect(await garden.actions.open("a") == .notConfirmed)
    #expect(garden.others.calls.withLock { $0.count } == 1)
    #expect(!ActionError.notConfirmed.message.contains("Orca"))
}

@Test func nothingHappensWhenThePanesCannotBeRead() async throws {
    let garden = try Garden(shownOpen: true)
    garden.set { $0.works = false }
    guard case .orca = await garden.actions.open("a") else { return #expect(Bool(false)) }
    #expect(garden.calls == [])
}

@Test func aClosedSessionIsResumedInItsFolder() async throws {
    let garden = try Garden()
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls == ["create w | \(reopened) | Dig a pond", "raise"])
}

@Test func aTabHeClosedAMomentAgoIsNotReopenedUnasked() async throws {
    // Its button said Open, and nothing of what a reopen costs.
    let garden = try Garden(shownOpen: true)
    #expect(await garden.actions.open("a") == .changed)
    #expect(garden.calls == [])
}

@Test func reopeningGivesTheTabItsOldName() async throws {
    let garden = try Garden(saved: Saved(worktree: ["a": "w"], tabName: ["a": "herb-bed-2 build"]))
    _ = await garden.actions.open("a")
    #expect(garden.calls.first == "create w | \(reopened) | herb-bed-2 build")
}

@Test func reopeningOneThatIsLiveAlreadyOpensIt() async throws {
    let garden = try Garden()
    try garden.run("a", pid: 1)
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls == ["show term_1", "raise"])
}

@Test func reopeningEndsOnlyOnceTheSessionRuns() async throws {
    let garden = try Garden()
    let sessions = garden.sessions
    garden.set { $0.onCreate = {
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.5)
            try? write("a", pid: 1, in: sessions)
        }
    } }
    #expect(await garden.actions.open("a") == nil)
    // Or a second tap would start it twice.
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.creates == 1)
}

@Test func reopeningEndsOnlyOnceItsTabIsOnShow() async throws {
    let garden = try Garden()
    let sessions = garden.sessions, orca = garden.orca
    garden.set { $0.onCreate = {
        try? write("a", pid: 1, in: sessions)
        orca.desk.withLock { $0.front = 2 }
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.5)
            orca.desk.withLock { $0.front = 1 }
        }
    } }
    #expect(await garden.actions.open("a") == nil)
    #expect(orca.desk.withLock { $0.front } == 1)
}

@Test func aReopenedSessionInATabHeLeftAgainIsStillASuccess() async throws {
    let garden = try Garden(limits: (10, 0.1))
    let sessions = garden.sessions, orca = garden.orca
    garden.set { $0.onCreate = {
        try? write("a", pid: 1, in: sessions)
        orca.desk.withLock { $0.front = 2 }
    } }
    #expect(await garden.actions.open("a") == nil)
}

@Test(arguments: unclear)
func aReopenNobodySawRunIsNotStartedAgainForAMinute(error: (any Error & Sendable)?) async throws {
    let garden = try Garden(limits: (0.1, 0.1))
    garden.set { ($0.onCreate, $0.createError) = ({}, error) }
    #expect(await garden.actions.open("a") == .notConfirmed)
    #expect(await garden.actions.open("a") == .notConfirmed)
    garden.set { $0.now += 59 }
    #expect(await garden.actions.open("a") == .notConfirmed)
    #expect(garden.creates == 1)
    garden.set { $0.now += 2 }
    #expect(await garden.actions.open("a") == .notConfirmed)
    #expect(garden.creates == 2)
}

@Test func aReopenThatShowsUpLateIsOpenedAsUsual() async throws {
    let garden = try Garden(limits: (0.1, 0.1))
    garden.set { $0.onCreate = {} }
    #expect(await garden.actions.open("a") == .notConfirmed)
    try garden.run("a", pid: 1)
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls.suffix(2) == ["show term_1", "raise"])
    // It is known to have run, so once closed it can be reopened at once.
    try FileManager.default.removeItem(at: garden.sessions.appending(path: "1.json"))
    _ = await garden.actions.open("a")
    #expect(garden.creates == 2)
}

@Test func aTimeoutOfTheCommandIsNoErrorOnceTheSessionRuns() async throws {
    let garden = try Garden()
    garden.set { $0.createError = CommandTimeout() }
    #expect(await garden.actions.open("a") == nil)
}

@Test func aReopenThatOrcaRefusedCanBeTriedAgainAtOnce() async throws {
    let garden = try Garden()
    garden.set { $0.createError = OrcaError.unsent("runtime_unavailable") }
    #expect(await garden.actions.open("a") == .orca("runtime_unavailable"))
    garden.set { $0.createError = nil }
    #expect(await garden.actions.open("a") == nil)
}

@Test(arguments: [
    // The longest path wins, by whole folder names.
    ([("w1", top), ("folder:2", middle), ("w3", String(deep.dropLast()))], nil, "folder:2"),
    ([("w1", deep), ("w2", middle)], "w2", "w1"),
    // Two with one path: where it last ran, or else the first.
    ([("w0", top), ("folder:1", middle), ("folder:2", middle)], "folder:2", "folder:2"),
    ([("w0", top), ("folder:1", middle), ("folder:2", middle)], "w0", "folder:1"),
] as [([(String, String)], String?, String)])
func aSessionIsReopenedInTheClosestWorktree(worktrees: [(String, String)], last: String?, expected: String) async throws {
    let garden = try Garden(saved: Saved(worktree: ["a": last ?? "old"]))
    garden.set { $0.worktrees = worktrees }
    #expect(await garden.actions.open("a") == nil)
    #expect(garden.calls.first == "create \(expected) | \(reopened) | Dig a pond")
}

@Test func withoutAFolderOrAWorktreeNothingIsReopened() async throws {
    let gone = try Garden(cwd: "/gone/for/good")
    #expect(await gone.actions.open("a") == .folderGone)
    let homeless = try Garden()
    homeless.set { $0.worktrees = [("w", "/etc")] }
    #expect(await homeless.actions.open("a") == .noWorkspace)
    #expect(gone.calls + homeless.calls == [])
}

#if !os(Windows)
@Test func aQuoteInThePathReachesTheShellAsItIs() async throws {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "it's $HOME; \"here\" \(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let garden = try Garden(cwd: folder.path)
    #expect(await garden.actions.open("a") == nil)
    let command = try #require(garden.calls.first?.split(separator: " | ")[1])
    #expect(command.contains("/it'\\''s $HOME"))
    let ran = try runCommand("/bin/bash", ["-c", "claude() { echo \"$PWD\" \"$@\"; }; \(command)"], timeout: 5)
    #expect(String(decoding: ran.output, as: UTF8.self) == "\(folder.path) --resume a\n")
    let editor = try Garden(cwd: folder.path, hasOrca: false)
    #expect(await editor.actions.open("a") == .copied)
    #expect(editor.others.calls.withLock { $0.first?.hasSuffix(" | \(command)") } == true)
}
#endif

// MARK: Answering

/// "a" runs in the first pane and has just given the reply "r1".
private func asking() throws -> Garden {
    let garden = try Garden(shownOpen: true)
    try garden.run("a", pid: 1)
    try garden.say(at: 0)
    try garden.say("r1", at: 5)
    return garden
}

@Test(arguments: ["Plant it", "--wait $HOME 'a' = \"b\"", "/compact", "👩‍🌾 déjà"])
func anAnswerGoesToTheTappedPaneAsItIs(text: String) async throws {
    let garden = try asking()
    #expect(await garden.actions.answer("a", askID: "r1", text: text) == nil)
    #expect(garden.calls == ["send term_1 | \(text)"], "and Orca is not raised")
}

@Test(arguments: [
    (" Plant it \n", "Plant it"), ("one\ntwo\r\n\n three\u{2028}four", "one two  three four"), ("a\u{1b}[Ab\u{3}c\td\u{7f}", "a [Ab c d"),
    // Claude takes a backslash right before Enter as a line break, and nothing would be sent.
    ("this \\", "this \\ "),
])
func noKeypressCanHideInAnAnswer(text: String, sent: String) async throws {
    let garden = try asking()
    #expect(await garden.actions.answer("a", askID: "r1", text: text) == nil)
    #expect(garden.calls == ["send term_1 | \(sent)"])
}

@Test func anEmptyAnswerSendsNothing() async throws {
    let garden = try asking()
    #expect(await garden.actions.answer("a", askID: "r1", text: " \n\u{1b}") == .nothingToSend)
    #expect(garden.calls == [])
}

@Test func anAnswerToAnOlderReplyIsNotSent() async throws {
    let garden = try asking()
    #expect(await garden.actions.answer("a", askID: "r0", text: "Plant it") == .askChanged)
    try garden.say("r2", at: 9)
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .askChanged)
    #expect(garden.calls == [])
    #expect(await garden.actions.answer("a", askID: "r2", text: "Plant it") == nil)
}

@Test func theChecksReadTheKnownTranscriptAsItIsNow() async throws {
    let other = try asking()
    let known = other.sessions.deletingLastPathComponent().appending(path: "projects/-g/a.jsonl")
    // This one has no transcript in its own folders, so only the known one can answer.
    let garden = try Garden(shownOpen: true, transcripts: [known])
    try garden.run("a", pid: 1)
    try other.say("r2", at: 9)
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .askChanged)
    #expect(await garden.actions.answer("a", askID: "r2", text: "Plant it") == nil)
}

@Test func aTranscriptThatHasMovedIsLookedFor() async throws {
    let garden = try Garden(shownOpen: true, transcripts: [URL(filePath: "/nowhere/a.jsonl")])
    try garden.run("a", pid: 1)
    try garden.say(at: 0)
    try garden.say("r1", at: 5)
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == nil)
}

@Test func anAnswerIsNotSentOnceHeHasWrittenThereHimself() async throws {
    let garden = try asking()
    try garden.say(at: 9)
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .askChanged)
    #expect(garden.calls == [])
}

@Test func aSessionThatNeverRepliedCanBeToldMore() async throws {
    let garden = try Garden(shownOpen: true)
    try garden.run("a", pid: 1)
    try garden.say(at: 0)
    #expect(await garden.actions.answer("a", askID: "", text: "Go on") == nil)
    try garden.say("r1", at: 5)
    #expect(await garden.actions.answer("a", askID: "", text: "Still there?") == .askChanged)
    #expect(garden.calls == ["send term_1 | Go on"])
}

@Test(arguments: [
    OrcaScreen(lines: ["❯ half typed"], source: "screen", draft: nil), OrcaScreen(lines: ["❯"], source: "screen", draft: "half typed"),
    OrcaScreen(lines: ["❯"], source: "screen-unavailable", draft: nil), OrcaScreen(lines: ["❯"], source: "stream", draft: nil),
    OrcaScreen(lines: ["❯"], source: nil, draft: nil), OrcaScreen(lines: [], source: "screen", draft: nil),
    // His last message is still on the screen above a shell prompt, and above a menu.
    OrcaScreen(lines: ["❯ Dig", "────", "!", "────"], source: "screen", draft: nil),
    OrcaScreen(lines: ["❯ Dig", "────", "  Which colour?", "  ❯ 1. Red", "    2. Blue"], source: "screen", draft: nil),
])
func anAnswerNeedsAnEmptyPrompt(screen: OrcaScreen) async throws {
    let garden = try asking()
    garden.set { $0.screen = screen }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .promptNotEmpty)
    #expect(garden.calls == [])
}

// Claude may have a status this app doesn't know, or write none.
@Test(arguments: ["busy", "waiting", "dozing", nil])
func onlyASessionKnownToHaveStoppedGetsAnAnswer(status: String?) async throws {
    let garden = try asking()
    try garden.run("a", pid: 1, status: status)
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .notReady)
    #expect(garden.calls == [])
}

@Test func nothingIsSentWhenAnythingCannotBeRead() async throws {
    let noTranscript = try Garden(shownOpen: true)
    try noTranscript.run("a", pid: 1)
    guard case .orca = await noTranscript.actions.answer("a", askID: "", text: "Go on") else { return #expect(Bool(false)) }
    let noOrca = try asking()
    noOrca.set { $0.works = false }
    guard case .orca = await noOrca.actions.answer("a", askID: "r1", text: "Go on") else { return #expect(Bool(false)) }
    let noScreen = try asking()
    noScreen.set { $0.screenError = OrcaError.refused("terminal_gone") }
    #expect(await noScreen.actions.answer("a", askID: "r1", text: "Go on") == .orca("terminal_gone"))
    #expect(noTranscript.calls + noOrca.calls + noScreen.calls == [])
}

@Test func anAnswerNeverGoesToAnotherSessionOrAClosedOne() async throws {
    let garden = try asking()
    try garden.run("c", pid: 1)
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .moved)
    try FileManager.default.removeItem(at: garden.sessions.appending(path: "1.json"))
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .moved)
    #expect(await garden.actions.answer("not on the string", askID: "r1", text: "Plant it") == .moved)
    #expect(garden.calls == [])
}

@Test func anAnswerThatOrcaRefusedCanBeSentAgainAtOnce() async throws {
    let garden = try asking()
    garden.set { ($0.stages, $0.blocked) = ([], "not_writable") }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .notReady)
    garden.set { ($0.blocked, $0.sendError) = (nil, OrcaError.unsent("runtime_unavailable")) }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .orca("runtime_unavailable"))
    garden.set { ($0.stages, $0.sendError) = (["input_accepted", "turn_started"], nil) }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == nil)
}

@Test(arguments: unclear)
func anUnconfirmedAnswerIsNotSentAgainForAMinute(error: (any Error & Sendable)?) async throws {
    let garden = try asking()
    garden.set { ($0.stages, $0.sendError) = (["input_accepted"], error) }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .notConfirmed)
    garden.set { ($0.stages, $0.sendError, $0.now) = (["input_accepted", "turn_started"], nil, $0.now + 59) }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .notConfirmed)
    #expect(garden.calls.count == 1)
    garden.set { $0.now += 2 }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == nil)
    #expect(garden.calls.count == 2)
}

@Test func anUnconfirmedAnswerDoesNotHoldUpTheNextQuestion() async throws {
    let garden = try asking()
    garden.set { $0.stages = ["input_accepted"] }
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .notConfirmed)
    garden.set { $0.stages = ["input_accepted", "turn_started"] }
    try garden.say("r2", at: 9)
    #expect(await garden.actions.answer("a", askID: "r2", text: "Water it") == nil)
}

@Test(arguments: [false, true])
func anAnswerWaitsForTheActionBeforeIt(questionChanges: Bool) async throws {
    let garden = try asking()
    garden.orca.isHeld.withLock { $0 = true }
    let opening = Task { await garden.actions.open("a") }
    for _ in 0..<400 where !garden.orca.isActing.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
    #expect(garden.orca.isActing.withLock { $0 })
    let answer = Task { await garden.actions.answer("a", askID: "r1", text: "Plant it") }
    try await garden.settle()
    if questionChanges { try garden.say("r2", at: 9) }
    garden.orca.isHeld.withLock { $0 = false }
    #expect(await opening.value == nil)
    #expect(await answer.value == (questionChanges ? .askChanged : nil))
    #expect(garden.calls == ["show term_1", "raise"] + (questionChanges ? [] : ["send term_1 | Plant it"]))
}

@Test func twoQuickTapsSendOneAnswer() async throws {
    let garden = try asking()
    garden.orca.isHeld.withLock { $0 = true }
    let first = Task { await garden.actions.answer("a", askID: "r1", text: "Plant it") }
    for _ in 0..<400 where !garden.orca.isActing.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
    let second = Task { await garden.actions.answer("a", askID: "r1", text: "Plant it") }
    try await garden.settle()
    garden.orca.isHeld.withLock { $0 = false }
    #expect(await first.value == nil)
    #expect(await second.value == .askChanged)
    // Claude's own files can still say nothing of it.
    #expect(await garden.actions.answer("a", askID: "r1", text: "Plant it") == .askChanged)
    #expect(garden.calls == ["send term_1 | Plant it"])
}

// MARK: Deleting

/// "a" runs in the first pane, "b" in the second one, and both have replied. The tap comes 10 seconds after the start.
private func grown(status: ClaudeStatus = .idle, both: Bool = false, limits: (run: Double, show: Double) = (10, 3)) throws -> Garden {
    let garden = try Garden(shownOpen: true, status: status, both: both, limits: limits)
    try garden.run("a", pid: 1, status: status.rawValue)
    for id in ["a", "b"] {
        try garden.say(in: id, at: 0)
        try garden.say("r1", in: id, at: 5)
    }
    garden.set { $0.now += 10 }
    return garden
}

private extension Garden {
    /// Deletes these, lets something happen half-way through the 8 seconds, and gives what went wrong. `asked` are the running ones he was asked about.
    func delete(_ ids: String..., asked: Set<String> = [], meanwhile: () throws -> Void = {}) async throws -> [String: ActionError] {
        let token = actions.delete(ids, asked: asked, mayClose: Set(ids))
        try await undoTime.advance(4)
        try await settle()
        set { $0.now += 4 }
        try meanwhile()
        set { $0.now += 4 }
        try await undoTime.advance(4)
        return await token.end.value
    }
    /// Long enough for anything that would happen wrongly.
    func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }
    var deletedAt: [String: Date] { get throws { try Store(folder: sessions.deletingLastPathComponent().deletingLastPathComponent().appending(path: "data")).load().deletedAt } }
}
private let tap = start.addingTimeInterval(10)

@Test func aDeleteClosesNothingBeforeEightSeconds() async throws {
    let garden = try grown()
    let token = garden.actions.delete(["a"], mayClose: ["a"])
    try await garden.undoTime.advance(7.9)
    try await garden.settle()
    #expect(garden.calls == [])
    #expect(try garden.deletedAt == [:], "so after a quit the photo is back")
    garden.set { $0.now += 8 }
    try await garden.undoTime.advance(0.1)
    #expect(await token.end.value == [:])
    #expect(garden.calls == ["close term_1"])
    #expect(try garden.deletedAt == ["a": tap])
}

@Test func undoClosesNothing() async throws {
    let garden = try grown()
    let token = garden.actions.delete(["a"], mayClose: ["a"])
    try await garden.undoTime.advance(7.9)
    garden.actions.undo(token)
    #expect(await token.end.value == [:])
    try await garden.undoTime.advance(9, sleepers: 0)
    try await garden.settle()
    #expect(garden.calls == [])
    #expect(try garden.deletedAt == [:])
}

@Test func anUndoThatComesLateStillBringsThePhotoBack() async throws {
    let garden = try grown()
    let token = garden.actions.delete(["a"], mayClose: ["a"])
    try await garden.undoTime.advance(8)
    #expect(await token.end.value == [:])
    try garden.memory.change { $0.deletedAt["z"] = start }
    garden.actions.undo(token)
    #expect(try garden.deletedAt == ["z": start])
}

@Test func aSecondDeleteDuringTheFirstHasAnUndoOfItsOwn() async throws {
    for undone in [0, 1] {
        let garden = try grown(both: true)
        let first = garden.actions.delete(["a"], mayClose: ["a"])
        try await garden.undoTime.advance(5)
        let tokens = [first, garden.actions.delete(["b"], mayClose: ["b"])]
        try await garden.undoTime.advance(1, sleepers: 2)
        garden.actions.undo(tokens[undone])
        try await garden.undoTime.advance(8)
        for token in tokens { #expect(await token.end.value == [:]) }
        #expect(garden.calls == ["close term_\(2 - undone)"])
        #expect(try Array(garden.deletedAt.keys) == [undone == 0 ? "b" : "a"])
    }
}

@Test func otherActionsWorkDuringTheEightSeconds() async throws {
    let garden = try grown(both: true)
    let token = garden.actions.delete(["a"], mayClose: ["a"])
    try await garden.undoTime.advance(4)
    #expect(await garden.actions.open("b") == nil)
    garden.actions.undo(token)
}

@Test func aWholeThreadClosesEachOnItsOwn() async throws {
    let garden = try grown(both: true)
    #expect(try await garden.delete("a", "b") == [:])
    #expect(garden.calls == ["close term_1", "close term_2"])
    #expect(try garden.deletedAt == ["a": tap, "b": tap])

    let half = try grown(both: true)
    #expect(try await half.delete("a", "b") { try half.say(at: 14) } == ["a": .changed])
    #expect(half.calls == ["close term_2"])
    #expect(try half.deletedAt == ["b": tap])
}

@Test func aPaneThatChangedHandsIsNotClosed() async throws {
    let garden = try grown()
    // As after `/clear`, or `claude --resume` of another one in the same pane.
    #expect(try await garden.delete("a") { try garden.run("c", pid: 1) } == ["a": .moved])
    #expect(garden.calls == [])
    #expect(try garden.deletedAt == [:])
}

@Test func aSessionHeOpenedInAnotherPaneIsNotClosed() async throws {
    let garden = try grown()
    #expect(try await garden.delete("a") {
        try FileManager.default.removeItem(at: garden.sessions.appending(path: "1.json"))
        garden.set { $0.panes.append(3) }
        try garden.run("a", pid: 3)
    } == ["a": .moved])
    #expect(garden.calls == [])
}

@Test(arguments: [
    #"{"type":"user",TIME,"entrypoint":"cli","origin":{"kind":"human"},"message":{"content":"Wait"}}"#,
    // Still in the queue of a busy session, and with a picture, which leaves the words out.
    #"{"type":"queue-operation","operation":"enqueue",TIME,"content":"Wait"}"#, #"{"type":"queue-operation","operation":"enqueue",TIME}"#,
    #"{"type":"user",TIME,"entrypoint":"cli","message":{"content":"<command-name>/compact</command-name><command-args></command-args>"}}"#,
    #"{"type":"user",TIME,"entrypoint":"cli","message":{"content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#,
])
func whatHeTypedDuringTheWaitCancelsTheDelete(line: String) async throws {
    for status in [ClaudeStatus.idle, .busy] {
        let garden = try grown(status: status)
        #expect(try await garden.delete("a", asked: status == .busy ? ["a"] : []) { try garden.add(line, at: 14) } == ["a": .changed])
        #expect(garden.calls == [])
        #expect(try garden.deletedAt == [:])
    }
}

@Test func whatClaudeWritesItselfDoesNotCancelIt() async throws {
    let garden = try grown(status: .busy)
    #expect(try await garden.delete("a", asked: ["a"]) {
        try garden.say("r2", at: 14)
        try garden.add(#"{"type":"queue-operation","operation":"enqueue",TIME,"content":"<task-notification>done</task-notification>"}"#, at: 14)
        try garden.add(#"{"type":"user",TIME,"entrypoint":"cli","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#, at: 14)
    } == [:])
    #expect(garden.calls == ["close term_1"])
}

@Test func halfTypedWordsCancelTheDelete() async throws {
    let empty = OrcaScreen(lines: ["❯ Dig a pond", "❯\u{a0}"], source: "screen", draft: nil), draft = OrcaScreen(lines: ["❯\u{a0}"], source: "screen", draft: "Or a w")
    let longer = OrcaScreen(lines: ["❯\u{a0}"], source: "screen", draft: "Or a well"), inLine = OrcaScreen(lines: ["❯ Or a w"], source: "screen", draft: nil)
    for (before, after, stays) in [(empty, draft, true), (empty, inLine, true), (draft, longer, true), (draft, empty, true), (draft, draft, false), (empty, empty, false)] {
        let garden = try grown()
        garden.set { $0.screen = before }
        #expect(try await garden.delete("a") { garden.set { $0.screen = after } } == (stays ? ["a": .changed] : [:]), "\(before) \(after)")
        #expect(garden.calls == (stays ? [] : ["close term_1"]))
    }
}

@Test func wordsThatMayBeNewCancelTheDelete() async throws {
    let garden = try grown()
    garden.set { ($0.screenError, $0.screen) = (OrcaError.unreadable, OrcaScreen(lines: ["❯"], source: "screen", draft: "Or a well")) }
    #expect(try await garden.delete("a") { garden.set { $0.screenError = nil } } == ["a": .changed])
    #expect(garden.calls == [])
    // Not known at the tap, but nothing stands there now.
    garden.set { ($0.screenError, $0.screen) = (OrcaError.unreadable, OrcaScreen(lines: ["❯"], source: "screen", draft: "")) }
    garden.set { $0.now = tap }
    #expect(try await garden.delete("a") { garden.set { $0.screenError = nil } } == [:])
}

@Test func nothingIsClosedWhenAnythingCannotBeRead() async throws {
    let breaks: [(Garden) throws -> Void] = [
        { $0.set { $0.works = false } },
        { $0.set { $0.screenError = OrcaError.refused("terminal_gone") } },
        { $0.set { $0.screen = OrcaScreen(lines: ["❯"], source: "screen-unavailable", draft: nil) } },
        { try FileManager.default.removeItem(at: $0.sessions.deletingLastPathComponent().appending(path: "projects/-g/a.jsonl")) },
        { try $0.run("a", pid: 1, status: "dozing") },
        { try $0.run("a", pid: 1, status: nil) },
    ]
    for (index, spoil) in breaks.enumerated() {
        let garden = try grown()
        #expect(try await garden.delete("a") { try spoil(garden) } == ["a": .unchecked], "\(index)")
        #expect(garden.calls == [])
        #expect(try garden.deletedAt == [:])
    }
}

@Test(arguments: [(.idle, .idle, true), (.idle, .busy, false), (.idle, .waiting, false), (.idle, .shell, false),
                  // He is asked about one that is still doing something.
                  (.busy, .busy, true), (.busy, .idle, true), (.busy, .waiting, true), (.shell, .shell, true), (.shell, .busy, true), (.shell, .idle, true),
                  (.waiting, .waiting, true), (.waiting, .busy, false), (.waiting, .idle, false)] as [(ClaudeStatus, ClaudeStatus, Bool)])
func aSessionThatStartedAgainIsNotClosed(before: ClaudeStatus, after: ClaudeStatus, closes: Bool) async throws {
    let garden = try grown(status: before)
    #expect(try await garden.delete("a", asked: before == .idle ? [] : ["a"]) { try garden.run("a", pid: 1, status: after.rawValue) } == (closes ? [:] : ["a": .changed]))
    #expect(garden.calls == (closes ? ["close term_1"] : []))
}

@Test func aRunningSessionHeWasNotAskedAboutIsNotClosed() async throws {
    // The string still showed it as stopped when he tapped.
    for status in [ClaudeStatus.busy, .shell, .waiting] {
        let garden = try grown(status: status)
        #expect(try await garden.delete("a") == ["a": .changed])
        #expect(try await garden.delete("a", asked: ["b"]) == ["a": .changed])
        #expect(garden.calls == [])
    }
}

@Test func aYesCountsOnlyForASessionThatStillDidSomethingAtTheTap() async throws {
    // It stopped while the question was open. Then he went back to it, or something started there.
    let grew = try grown()
    #expect(try await grew.delete("a", asked: ["a"]) {
        try grew.add(#"{"type":"user",TIME,"entrypoint":"cli","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#, at: 14)
    } == ["a": .changed])
    let working = try grown()
    #expect(try await working.delete("a", asked: ["a"]) { try working.run("a", pid: 1, status: "busy") } == ["a": .changed])
    #expect(grew.calls + working.calls == [])
    #expect(try grew.deletedAt.isEmpty && working.deletedAt.isEmpty)
}

@Test func aMenuHeAnswersAfterAYesKeepsTheTab() async throws {
    // The next menu may be open already, so the status alone doesn't tell.
    let garden = try grown(status: .waiting)
    #expect(try await garden.delete("a", asked: ["a"]) {
        try garden.add(#"{"type":"user",TIME,"entrypoint":"cli","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#, at: 14)
    } == ["a": .changed])
    #expect(garden.calls == [])
    #expect(try garden.deletedAt == [:])
}

@Test(arguments: [ClaudeStatus.busy, .shell])
func whatItWritesAfterAYesDoesNotCancelIt(status: ClaudeStatus) async throws {
    let garden = try grown(status: status)
    #expect(try await garden.delete("a", asked: ["a"]) { try garden.say("r2", at: 14) } == [:])
    #expect(garden.calls == ["close term_1"])
}

@Test func undoDuringTheLastChecksClosesNothing() async throws {
    // Also when the checks would have found something: he took it back, so there is nothing to tell him.
    for draft in [nil, "Or a well"] {
        let garden = try grown()
        let actions = garden.actions, token = actions.delete(["a"], mayClose: ["a"])
        try await garden.undoTime.advance(4)
        try await garden.settle()
        garden.set { $0.screen = OrcaScreen(lines: ["❯"], source: "screen", draft: draft) }
        garden.set { $0.onScreen = { actions.undo(token) } }
        try await garden.undoTime.advance(4)
        #expect(await token.end.value == [:])
        #expect(garden.calls == [])
        #expect(try garden.deletedAt == [:])
    }
}

@Test func anEnterBetweenTheLastTwoLooksIsSeen() async throws {
    let garden = try grown()
    #expect(try await garden.delete("a") { garden.set { $0.onScreen = { try? garden.say(at: 18) } } } == ["a": .changed])
    #expect(garden.calls == [])
}

@Test func aPromptReadLateDoesNotCountAsTheOneAtTheTap() async throws {
    let garden = try grown(), orca = garden.orca
    garden.set { $0.screen = OrcaScreen(lines: ["❯"], source: "screen", draft: "Or a well") }
    garden.set { $0.onScreen = { orca.desk.withLock { $0.now += 0.6 } } }
    #expect(try await garden.delete("a") == ["a": .changed])
    #expect(garden.calls == [])
}

@Test func aSessionThatMayBeStartingKeepsItsPhoto() async throws {
    let garden = try Garden(limits: (0.1, 0.1))
    garden.set { $0.onCreate = {} }
    #expect(await garden.actions.open("a") == .notConfirmed)
    #expect(try await garden.delete("a") == ["a": .notConfirmed])
    #expect(try garden.deletedAt == [:])
    garden.set { $0.now += 60 }
    #expect(try await garden.delete("a") == [:])
}

@Test func aClosedSessionIsOnlyMarked() async throws {
    let garden = try Garden()
    garden.set { $0.now += 10 }
    #expect(try await garden.delete("a") == [:])
    #expect(try garden.deletedAt == ["a": tap])
    // He resumed it himself, in another app or in Orca.
    let outside = try Garden()
    try outside.run("a", pid: 9)
    #expect(try await outside.delete("a") == ["a": .changed])
    let resumed = try Garden()
    #expect(try await resumed.delete("a") { try resumed.run("a", pid: 1) } == ["a": .changed])
    #expect(try resumed.deletedAt == [:])
    #expect(garden.calls + outside.calls + resumed.calls == [])
}

@Test func aTabHeClosedHimselfDuringTheWaitIsOnlyMarked() async throws {
    let garden = try grown()
    #expect(try await garden.delete("a") { garden.set { $0.panes = [2] } } == ["a": .moved], "Claude still runs, nobody knows where")
    garden.set { $0.now = tap }
    #expect(try await garden.delete("a") { try FileManager.default.removeItem(at: garden.sessions.appending(path: "1.json")) } == [:])
    #expect(garden.calls == [])
    #expect(try garden.deletedAt == ["a": tap])
}

@Test(arguments: unclear.compactMap { $0 })
func aCloseIsCalledFailedOnlyWhileThePaneIsStillThere(error: any Error & Sendable) async throws {
    let garden = try grown(limits: (0.1, 0.1))
    garden.set { $0.closeError = error }
    #expect(try await garden.delete("a") == [:])
    #expect(try garden.deletedAt == ["a": tap])

    let stuck = try grown(limits: (0.1, 0.1))
    stuck.set { ($0.closeError, $0.closes) = (error, false) }
    #expect(try await stuck.delete("a") == ["a": .notConfirmed])
    #expect(stuck.calls == ["close term_1"], "and not tried again")
    #expect(try stuck.deletedAt == [:])
}

@Test func aCloseThatOrcaRefusedBringsThePhotoBack() async throws {
    let garden = try grown()
    garden.set { ($0.closeError, $0.closes) = (OrcaError.unsent("runtime_unavailable"), false) }
    #expect(try await garden.delete("a") == ["a": .orca("runtime_unavailable")])
    #expect(try garden.deletedAt == [:])
}

@Test func aDeleteWaitsForTheActionBeforeItAndThenChecks() async throws {
    for types in [false, true] {
        let garden = try grown(both: true)
        let token = garden.actions.delete(["a"], mayClose: ["a"])
        try await garden.undoTime.advance(7)
        garden.orca.isHeld.withLock { $0 = true }
        let opening = Task { await garden.actions.open("b") }
        for _ in 0..<400 where !garden.orca.isActing.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
        try await garden.undoTime.advance(1)
        try await garden.settle()
        if types { try garden.say(at: 19) }
        garden.orca.isHeld.withLock { $0 = false }
        #expect(await opening.value == nil)
        #expect(await token.end.value == (types ? ["a": .changed] : [:]))
        #expect(garden.calls == ["show term_2", "raise"] + (types ? [] : ["close term_1"]))
    }
}

@Test func anUndoWhileTheTabsCloseSavesTheRest() async throws {
    let garden = try grown(both: true)
    garden.orca.isHeld.withLock { $0 = true }
    let token = garden.actions.delete(["a", "b"], mayClose: ["a", "b"])
    try await garden.undoTime.advance(8)
    for _ in 0..<400 where !garden.orca.isActing.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
    garden.actions.undo(token)
    garden.orca.isHeld.withLock { $0 = false }
    #expect(await token.end.value == ["a": .closedAlready])
    #expect(garden.calls == ["close term_1"])
    #expect(try garden.deletedAt == [:])
}

@Test func theGateIsFreeAgainAfterAnError() async {
    let gate = ActionGate()
    #expect(await gate.run { throw OrcaError.refused("terminal_gone") } as Result<Int, ActionError> == .failure(.orca("terminal_gone")))
    #expect(await gate.run { throw ActionError.askChanged } as Result<Int, ActionError> == .failure(.askChanged))
    #expect(await gate.run { 1 } == .success(1))
}

@Test func theGateTellsWhileItIsHeld() async {
    let told = Mutex<[Bool]>([])
    let gate = ActionGate { isHeld in told.withLock { $0.append(isHeld) } }
    _ = await gate.run {
        #expect(told.withLock { $0 } == [true])
        #expect(await gate.run { 1 } == .failure(.busy))
        #expect(told.withLock { $0 } == [true], "a refused one changes nothing")
    }
    #expect(told.withLock { $0 } == [true, false])
}

private final class FakeAgents: AgentSessions {
    struct Desk {
        var found = AgentsFound()
        var loaded: Set<String>? = []
        /// What `check` gives. Without one it isn't proven to be anywhere.
        var now: AgentNow?
        var error: ActionError?
        var looks = 0, checks = 0
        var taken: Set<String> = []
        /// Run before `look` and `check` answer, with how often each was asked.
        var onLook: @Sendable (Int) -> Void = { _ in }
        var onCheck: @Sendable (Int) -> Void = { _ in }
    }
    let desk = Mutex(Desk())

    func look(orca: (any Orca)?, taken: Set<String>, now: Date, forAction: Bool) -> AgentsFound {
        #expect(forAction)
        let (looked, count) = desk.withLock { $0.looks += 1; $0.taken = taken; return ($0.onLook, $0.looks) }
        looked(count)
        return desk.withLock { $0.found }
    }
    func loaded() throws(ActionError) -> Set<String> {
        guard let ids = desk.withLock({ $0.loaded }) else { throw .unreadable }
        return ids
    }
    func check(_ id: String, orca: any Orca, now: Date) throws(ActionError) -> AgentNow {
        let (checked, count) = desk.withLock { $0.checks += 1; return ($0.onCheck, $0.checks) }
        checked(count)
        let (answer, error) = desk.withLock { ($0.now, $0.error) }
        if let error { throw error }
        guard let answer else { throw .moved }
        return answer
    }
}

/// Takes an answer for any session once a test gives it a target.
private final class FakeRoute: AnswerRoute {
    struct Desk {
        var target: String?
        var calls: [String] = []
        /// Runs once the route has made sure of the target.
        var beforeRecheck: @Sendable () throws -> Void = {}
        var error: (any Error & Sendable)?
    }
    let desk = Mutex(Desk())

    func ready(among live: [Live]) -> [String: String] {
        guard let target = desk.withLock({ $0.target }) else { return [:] }
        return Dictionary(uniqueKeysWithValues: live.map { ($0.sessionID, target) })
    }
    func send(_ text: String, to live: Live, target: String, reply: Reply, recheck: @Sendable () async throws -> Void) async throws {
        try desk.withLock { $0.beforeRecheck }()
        try await recheck()
        try desk.withLock { desk in
            desk.calls.append("\(live.sessionID) at \(target) after \(reply.id) | \(text)")
            if let error = desk.error { throw error }
        }
    }
}

// MARK: Answering outside Orca

/// "a" runs in Zed as pid 9, has just given the reply "r1", and a route reaches it at "now".
private func askingInZed(hasOrca: Bool = true, place: OtherApp = OtherApp(app: URL(filePath: zed), parents: [9])) throws -> Garden {
    let garden = try Garden(shownOpen: true, place: place, hasOrca: hasOrca)
    try garden.run("a", pid: 9)
    try garden.say(at: 0)
    try garden.say("r1", at: 5)
    garden.route.desk.withLock { $0.target = "now" }
    return garden
}

private extension Garden {
    var routed: [String] { route.desk.withLock { $0.calls } }
    func answer(_ text: String = "Plant it", askID: String = "r1", target: String? = "now") async -> ActionError? {
        await actions.answer("a", askID: askID, target: target, text: text)
    }
}

@Test(arguments: [true, false], ["idle", "shell"])
func anAnswerOutsideOrcaGoesByTheRoute(hasOrca: Bool, status: String) async throws {
    let garden = try askingInZed(hasOrca: hasOrca)
    try garden.run("lingering-orca", pid: 2)
    try garden.run("a", pid: 9, status: status)
    #expect(await garden.answer(" Plant\nit ") == nil)
    #expect(garden.routed == ["a at now after r1 | Plant it"])
    #expect(garden.calls.isEmpty && garden.others.calls.withLock { $0 }.isEmpty)
}

@Test func anAnswerGoesOnlyToTheTargetOfItsCard() async throws {
    let garden = try askingInZed()
    #expect(await garden.answer(target: nil) == .notReady)
    #expect(await garden.answer(target: "before") == .moved)
    garden.route.desk.withLock { $0.target = nil }
    #expect(await garden.answer() == .moved)
    #expect(garden.routed.isEmpty)
    garden.route.desk.withLock { $0.target = "now" }
    #expect(await garden.answer() == nil, "none of these keeps it back")
}

// MARK: Other agents

private func facts(_ id: String, inT3: Bool = false, cwd: String = "/usr/bin", replied: String? = "r1") -> Facts {
    var facts = Facts(sessionID: id, cwd: cwd, firstPrompt: "Prune the plums", startedAt: start, lastMessageAt: start.addingTimeInterval(5), lastHumanAt: start,
                      lastReply: replied.map { Reply(id: $0, at: start.addingTimeInterval(5), forYou: .nothing) })
    facts.agent = agent(String(id.prefix { $0 != ":" }))
    facts.isInT3 = inT3
    facts.lastTypedAt = start
    return facts
}

private func live(_ id: String, pane: Int = 1, _ status: ClaudeStatus = .idle, isKnown: Bool = true, opensOnly: Bool = false, at place: OtherApp? = nil) -> Live {
    let spot = place.map(Spot.app) ?? .orca(OrcaSpot(paneKey: "t\(pane):\(pane)", terminal: "term_\(pane)", worktreeID: "w"))
    var live = Live(sessionID: id, status: status, isStatusKnown: isKnown, spot: spot, project: "garden")
    live.opensOnly = opensOnly
    return live
}

private let plum = "codex:01a2c570-35f2-7943-a144-0000000000aa"


/// Codex's session on the string, open in the first pane or closed, 10 seconds after its start. It is still as the string shows it.
private func orchard(_ shown: Live? = live(plum), _ card: Facts = facts(plum), saved: Saved = Saved(), limits: (run: Double, show: Double) = (10, 0.1), hasOrca: Bool = true) throws -> Garden {
    let garden = try Garden(saved: saved, limits: limits, hasOrca: hasOrca, card: (card, shown))
    garden.agents.desk.withLock {
        $0.found = AgentsFound(facts: [card], live: shown.map { [$0] } ?? [])
        $0.loaded = shown == nil ? [] : [card.sessionID]
        $0.now = shown.map { AgentNow(live: $0, facts: card, isPromptEmpty: true) }
    }
    garden.set {
        $0.now += 10
        $0.onCreate = { [agents = garden.agents] in agents.desk.withLock { $0.found.live = [live(card.sessionID, opensOnly: true)] } }
    }
    return garden
}

/// T3 writes when he looks at a thread, which he may do between the card and the answer.
@Test func aLookAtACodexThreadInT3DoesNotStopItsAnswer() async throws {
    let id = "codex:t3:mcp:ferns"
    let desk = try T3Desk()
    try desk.addTables()
    try desk.add("native-1", thread: "mcp:ferns", driver: "codex", used: start)
    try desk.turn(1, "completed", in: "mcp:ferns", minute: 1)
    try desk.say("For you: Water both? (Yes / No)", in: "mcp:ferns", run: 1, minute: 2)
    let shown = try #require(T3Threads(home: desk.home).others(now: start).sessions.first)
    let garden = try Garden(card: (shown.facts, shown.live))
    try FileManager.default.removeItem(at: garden.t3.home)
    try FileManager.default.copyItem(at: desk.home, to: garden.t3.home)
    try garden.t3.run(#"UPDATE orchestration_v2_projection_threads SET payload_json = '{"lastVisitedAt":"2026-03-02T09:00:00.000Z"}'"#)
    garden.agents.desk.withLock { $0.found = AgentsFound(facts: [shown.facts], live: [shown.live]) }
    garden.route.desk.withLock { $0.target = "there" }
    let reply = try #require(shown.facts.openReply)
    #expect(await garden.actions.answer(id, askID: reply.id, target: "there", text: "Yes") == nil)
    #expect(garden.route.desk.withLock { $0.calls }.count == 1)
}

private extension Garden {
    /// What the check right before an answer or a close finds.
    func prove(_ live: Live = live(plum), _ facts: Facts = facts(plum), isPromptEmpty: Bool = true) {
        agents.desk.withLock { $0.now = AgentNow(live: live, facts: facts, isPromptEmpty: isPromptEmpty) }
    }
}

@Test func anAnswerGoesToAProvenCodex() async throws {
    let garden = try orchard()
    #expect(await garden.actions.answer(plum, askID: "r1", text: "Plant it, 3 / 4 deep!\n") == nil)
    #expect(await garden.actions.answer(plum, askID: "r1", text: "Plant it") == .askChanged, "and only once")
    #expect(garden.calls == ["send term_1 | Plant it, 3 / 4 deep!"])
    #expect(garden.agents.desk.withLock { $0.checks } == 1)
}

@Test func anAnswerToACodexThatIsNotProvenIsNotSent() async throws {
    let refused: [(ActionError, (Garden) -> Void)] = [
        (.moved, { $0.prove(live(plum, opensOnly: true)) }), (.moved, { $0.prove(live(plum, pane: 2)) }),
        (.moved, { $0.prove(live(plum, at: OtherApp(app: URL(filePath: zed)))) }), (.moved, { $0.prove(live("codex:pear")) }),
        (.moved, { $0.prove(live(plum), facts("codex:pear")) }), (.moved, { $0.agents.desk.withLock { $0.now = nil } }),
        (.unchecked, { $0.agents.desk.withLock { $0.error = .unreadable } }),
        (.notReady, { $0.prove(live(plum, .busy)) }), (.notReady, { $0.prove(live(plum, .waiting)) }), (.notReady, { $0.prove(live(plum, isKnown: false)) }),
        (.askChanged, { $0.prove(live(plum), facts(plum, replied: "r2")) }), (.askChanged, { $0.prove(live(plum), facts(plum, replied: nil)) }),
        // Words in the prompt, or a menu.
        (.promptNotEmpty, { $0.prove(isPromptEmpty: false) }),
    ]
    for (index, (error, spoil)) in refused.enumerated() {
        let garden = try orchard()
        spoil(garden)
        #expect(await garden.actions.answer(plum, askID: "r1", text: "Plant it") == error, "\(index)")
        #expect(garden.calls == [])
    }
}

@Test func onlyACodexThatWasCertainAtTheTapTakesAnswers() async throws {
    // The check would find each of them in the first pane.
    for shown in [live(plum, opensOnly: true), live("gemini:1"), live(plum, at: OtherApp(app: URL(filePath: zed))), nil] {
        let id = shown?.sessionID ?? plum
        let garden = try orchard(shown, facts(id))
        garden.prove(live(id), facts(id))
        #expect(await garden.actions.answer(id, askID: "r1", text: "Plant it") == .notReady)
        #expect(garden.calls == [] && garden.others.calls.withLock { $0 } == [])
    }
    let noOrca = try orchard(hasOrca: false)
    #expect(await noOrca.actions.answer(plum, askID: "r1", text: "Plant it") == .orca("not running"))
    #expect(noOrca.calls == [])
}

@Test(arguments: ["!ls", " /quit", "/", "\n!", "Look at @beds", "@", "Pay $5", "one\n$two", "a\u{a0}@b", "/\u{301}x", "Dig @\u{301}x"])
func nothingThatCodexWouldRunOrLookUpIsSent(text: String) async throws {
    let garden = try orchard()
    #expect(await garden.actions.answer(plum, askID: "r1", text: text) == .notReady)
    #expect(garden.calls == [] && garden.agents.desk.withLock { $0.checks } == 0)
}


#if os(macOS)
@Test func codexResumesWithItsOwnIDAndOnlyOnce() async throws {
    let app = try orchard(nil, saved: Saved(app: [plum: zed]))
    app.agents.desk.withLock { $0.loaded = [plum] }
    #expect(await app.actions.open(plum) == .stillLoaded)
    #expect(app.others.calls.withLock { $0.isEmpty })
    app.agents.desk.withLock { $0.loaded = [] }
    #expect(await app.actions.open(plum) == .copied)
    #expect(app.others.calls.withLock { $0 } == ["resume \(plum) at /usr/bin in Zed.app | cd '/usr/bin' && codex resume '01a2c570-35f2-7943-a144-0000000000aa'"])
    let pane = try orchard(nil, saved: Saved(worktree: [plum:"w"]))
    #expect(await pane.actions.open(plum) == nil)
    #expect(pane.calls == ["create w | cd '/usr/bin' && codex resume '01a2c570-35f2-7943-a144-0000000000aa' | Prune the plums", "raise"])
}
#endif

#if !os(Windows)
@Test(arguments: [
    ("gemini", "01a2c570-35f2-7943-a144-0000000000aa", "gemini --resume"),
    ("opencode", "ses_1234567890abcdefghijklmnop", "opencode --session"),
])
func cliResumesOnlyTheSameClosedSession(name: String, native: String, command: String) async throws {
    let id = name + ":" + native, card = facts(id)
    let closed = try orchard(nil, card, hasOrca: false)
    #expect(await closed.actions.open(id) == .copied)
    #expect(closed.others.calls.withLock { $0 } == ["resume \(id) at /usr/bin in any | cd '/usr/bin' && \(command) '\(native)'"])

    let moved = try orchard(nil, card, hasOrca: false)
    moved.agents.desk.withLock { $0.found.facts = [facts(id, cwd: "/")] }
    #expect(await moved.actions.open(id) == .moved)
    moved.agents.desk.withLock { $0.found.facts = [card, card] }
    #expect(await moved.actions.open(id) == .moved)
    moved.agents.desk.withLock { $0.found.facts = [card]; $0.found.facts[0].lastMessageAt += 1 }
    #expect(await moved.actions.open(id) == .changed)
    #expect(moved.others.calls.withLock { $0.isEmpty })
    #expect(throws: ActionError.unreadable) { try checkFolder(facts(id + "; echo bad")) }

    let open = try orchard(live(id, opensOnly: true), card)
    #expect(await open.actions.open(id) == nil)
    #expect(await open.actions.answer(id, askID: "r1", text: "Yes") == .notReady)
    let token = open.actions.delete([id], mayClose: [])
    try await open.undoTime.advance(8)
    #expect(await token.end.value.isEmpty)
    #expect(open.calls == ["show term_1", "raise"])
}
#endif
