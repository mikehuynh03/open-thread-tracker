#if os(macOS)
import Foundation
import Synchronization
import Testing
@testable import TrackerCore

private let a = "01a2c570-35f2-7943-a144-0000000000aa", b = "01a2c570-35f2-7943-a144-0000000000bb"
private let noon = Date(timeIntervalSince1970: 1_772_452_800)
private func time(_ second: Double) -> Date { noon.addingTimeInterval(second) }

private func idle(_ id: String) -> OrcaScreen { screen("› water the herbs", "• Done.", "› Ask Codex to do anything", "  model · \(id)") }
private func running(_ id: String) -> OrcaScreen { screen("• Digging (12s • esc to interrupt)", "› Ask Codex to do anything", "  model · \(id)") }
private let menu = screen("› water the herbs", "› 1. Yes, proceed (y)", "  2. No (esc)", "  Press enter to confirm or esc to cancel")
private func screen(_ lines: String...) -> OrcaScreen { OrcaScreen(lines: lines, source: "screen", draft: nil) }

/// What Orca, the processes and their locks look like. The panes are `tab-1:leaf-1` and so on.
private final class Desk: Orca {
    struct State {
        var panes: [Int: String?] = [:]
        var screens: [Int: OrcaScreen] = [:]
        var reads: [String] = []
        var orcaWorks = true, processesWork = true
        var terminals: [AgentProcess] = []
        var hidden: [String: Set<String?>] = [:]
        var daemons: [Int32] = [], others: [Int32] = []
        var locks: [Int32: Set<String>] = [:]
        var unreadable: Set<Int32> = []
        var uptime = 1000.0
        /// Run before each reading of a screen.
        var onScreen: @Sendable () throws -> Void = {}
        /// Run at the start of each round.
        var onProcesses: @Sendable () -> Void = {}
    }
    let state = Mutex(State())

    func worktrees() throws -> [OrcaWorktree] {
        try state.withLock { state in
            guard state.orcaWorks else { throw OrcaError.unreadable }
            return [OrcaWorktree(id: "w", path: "/garden", project: "garden", isActive: true, statusLines: [:])]
        }
    }
    func terminals() throws -> OrcaTerminals {
        try state.withLock { state in
            guard state.orcaWorks else { throw OrcaError.unreadable }
            return OrcaTerminals(panes: state.panes.keys.map { OrcaPane(handle: "term-\($0)", paneKey: "tab-\($0):leaf-\($0)", worktreeID: "w", worktreePath: "/garden") }, tabs: [])
        }
    }
    func screen(_ terminal: String) throws -> OrcaScreen {
        try state.withLock { $0.onScreen }()
        return try state.withLock { state in
            state.reads.append(terminal)
            guard let screen = state.screens[Int(terminal.dropFirst(5))!] else { throw OrcaError.unreadable }
            return screen
        }
    }
    func show(_ terminal: String) throws { fatalError() }
    func send(_ text: String, to terminal: String) throws -> SendResult { fatalError() }
    func close(_ terminal: String) throws { fatalError() }
    func create(worktree: String, command: String, title: String) throws -> String { fatalError() }
    func browserTabs() throws -> [OrcaBrowserTab] { fatalError() }
    func show(browserTab id: String, in worktree: String) throws { fatalError() }
    func createBrowserTab(_ url: String, in worktree: String) throws { fatalError() }
}

private struct Shed {
    let desk = Desk()
    let t3: T3Desk
    let codex = FileManager.default.temporaryDirectory.appending(path: "tracker shed \(UUID().uuidString)")
    let agents: OtherAgents

    init(limit: Double = 20, readers: [String: OtherAgents.TerminalReader] = [:]) throws {
        t3 = try T3Desk()
        try t3.addTables()
        try FileManager.default.createDirectory(at: codex.appending(path: "sessions"), withIntermediateDirectories: true)
        try Data("[tui]\nstatus_line = [\"session-id\"]".utf8).write(to: codex.appending(path: "config.toml"))
        agents = OtherAgents(t3: T3Threads(home: t3.home), codex: codex, limit: limit, uptime: { [desk] in desk.state.withLock { $0.uptime } }, processes: { [desk] in
            desk.state.withLock { $0.onProcesses }()
            return try desk.state.withLock { state in
                guard state.processesWork else { throw LiveSessionsError.unreadable }
                return (state.terminals, state.daemons, state.others, state.hidden)
            }
        }, locks: { [desk] pid in
            try desk.state.withLock { state in
                guard !state.unreadable.contains(pid) else { throw LiveSessionsError.unreadable }
                return state.locks[pid]
            }
        }, readers: readers)
    }

    func set(_ change: (inout Desk.State) -> Void) { desk.state.withLock { change(&$0) } }

    /// A program in the pane with this number, or in Zed without one. A Codex holds `locks` itself.
    func run(_ pid: Int32, _ id: String = "codex", pane: Int? = nil, holds locks: Set<String> = [], start: Double = 0, with arguments: [String] = [], home: String? = nil, folder: String = "/garden") {
        var variables = pane.map { ["TERM_PROGRAM": "Orca", "ORCA_PANE_KEY": "tab-\($0):leaf-\($0)"] } ?? ["TERM_PROGRAM": "zed"]
        variables["CODEX_HOME"] = home
        let process = ClaudeProcess(environment: variables, tty: "ttys\(pid)", isForeground: true, startedAt: time(start),
                                    app: URL(filePath: pane == nil ? "/Applications/Zed.app" : "/Applications/Orca.app"), parents: [pid])
        set { state in
            state.terminals.append(AgentProcess(pid: pid, agent: agent(id), arguments: [id] + arguments, folder: folder, process: process))
            state.locks[pid] = locks
            if let pane, state.panes.index(forKey: pane) == nil { state.panes[pane] = .some(id) }
        }
    }

    func file(_ id: String, at clock: String = "12-00-00") -> URL { codex.appending(path: "sessions/rollout-2026-03-02T\(clock)-\(id).jsonl") }

    /// Adds to the session's file. It begins at noon.
    func write(_ id: String, _ events: (second: Double, payload: String)..., changed: Double? = nil) throws {
        let file = file(id), before = try? Data(contentsOf: file)
        func text(_ second: Double) -> String { time(second).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
        let start = #"{"type":"session_meta","timestamp":"\#(text(0))","payload":{"cwd":"/garden","originator":"codex-tui","source":"cli"}}"# + "\n"
        let lines = events.map { #"{"type":"event_msg","timestamp":"\#(text($0.second))","payload":\#($0.payload)}"# + "\n" }.joined()
        try ((before ?? Data(start.utf8)) + Data(lines.utf8)).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: time(changed ?? events.last?.second ?? 0)], ofItemAtPath: file.path)
    }

    func look(_ second: Double = 60, orca hasOrca: Bool = true, taken: Set<String> = []) -> AgentsFound {
        agents.look(orca: hasOrca ? desk : nil, taken: taken, now: time(second))
    }
    func check(_ id: String = a) throws(ActionError) -> AgentNow { try agents.check("codex:\(id)", orca: desk, now: time(60)) }
}

private let begins = #"{"type":"task_started","turn_id":"t1"}"#
private func his(_ text: String = "Water the herbs") -> String { #"{"type":"item_completed","item":{"type":"UserMessage","content":[{"type":"text","text":"\#(text)"}]}}"# }
private let ends = #"{"type":"task_complete","turn_id":"t1","last_agent_message":"Done.\n\nFor you: Cut them too? (Yes / No)"}"#

private extension AgentsFound {
    var ids: [String] { live.map(\.sessionID) }
    func live(_ id: String) -> Live? { live.first { $0.sessionID == id } }
}

// MARK: What is found

@Test func aCodexInAPaneHasItsOwnWordsAndState() throws {
    let shed = try Shed()
    shed.run(1, pane: 1, holds: [a])
    shed.set { $0.screens[1] = idle(a) }
    try shed.write(a, (1, begins), (2, his()))
    var found = shed.look(4)
    try #require(found.ids == ["codex:\(a)"] && found.facts.map(\.sessionID) == found.ids)
    #expect(found.live[0].status == .busy && found.live[0].isStatusKnown && !found.live[0].opensOnly)
    #expect(found.live[0].orca == OrcaSpot(paneKey: "tab-1:leaf-1", terminal: "term-1", worktreeID: "w") && found.live[0].project == "garden")
    #expect(found.known == ["codex:\(a)"])
    try shed.write(a, (9, ends))
    found = shed.look(10)
    #expect(found.live[0].status == .idle)
    #expect(found.facts[0].openReply?.forYou == .ask(question: "Cut them too?", answers: ["Yes", "No"]))
    #expect(shed.look(11) == found, "nothing happened, so nothing is drawn anew")
}

@Test func aCodexThatShowsAnUnknownSessionIsABareCard() throws {
    let shed = try Shed()
    shed.run(1, pane: 1, holds: [b])
    shed.set { $0.screens[1] = idle(b) }
    let found = shed.look()
    let live = try #require(found.live.first), facts = try #require(found.facts.first)
    #expect(live.sessionID == "codex:p1-1772452800" && live.opensOnly && !live.isStatusKnown && live.status == .idle)
    #expect(facts.title == "Codex session" && facts.agent?.name == "Codex" && facts.cwd == "/garden" && facts.lastHumanAt == nil)
    try shed.write(b, (2, his()))
    #expect(shed.look().ids == ["codex:\(b)"])
}

@Test func twoOfOneDaemonInOneFolderAreOnlyKnownByTheirScreens() throws {
    let shed = try Shed()
    try shed.write(a, (2, his()))
    try shed.write(b, (2, his("Cut the moss")))
    shed.run(1, pane: 1)
    shed.run(2, pane: 2)
    shed.set { ($0.daemons, $0.locks[9]) = ([9], [a, b]) }
    var found = shed.look()
    #expect(found.ids == ["codex:p1-1772452800", "codex:p2-1772452800"] && found.live.allSatisfy(\.opensOnly))
    #expect(found.facts.map(\.sessionID) == found.ids)
    #expect(found.known == ["codex:\(a)", "codex:\(b)"])
    shed.set { ($0.screens, $0.uptime) = ([1: idle(b), 2: menu], $0.uptime + 20) }
    found = shed.look()
    #expect(found.live("codex:\(b)")?.orca?.terminal == "term-1" && found.live("codex:\(b)")?.opensOnly == false)
    #expect(found.live("codex:\(a)")?.orca?.terminal == "term-2" && found.live("codex:\(a)")?.opensOnly == true, "the only one left, and still a guess")
}

@Test func aThreadNameAloneCannotProveTheSession() throws {
    let shed = try Shed(), config = shed.codex.appending(path: "config.toml")
    try shed.write(a, (2, his()))
    shed.run(1, pane: 1)
    shed.set { ($0.daemons, $0.locks[9], $0.screens[1]) = ([9], [a, b], idle("Roses · \(a)")) }
    try Data("[tui]\nstatus_line = [\n 'thread-name', # roses\n 'session-id',\n]".utf8).write(to: config)
    #expect(shed.look().live.first?.opensOnly == false)
    #expect(try shed.check().live.status == .idle)
    for text in ["# status_line = ['session-id']", "status_line = [ 'thread-name', # 'session-id'\n]", "status_line = ['other-session-id']\nitems = ['session-id']"] {
        try Data("[tui]\n\(text)".utf8).write(to: config)
        #expect(shed.look().live.first?.opensOnly == true)
        #expect(throws: ActionError.moved) { try shed.check() }
    }
    try FileManager.default.removeItem(at: config)
    #expect(shed.look().live.first?.opensOnly == true)
    #expect(throws: ActionError.moved) { try shed.check() }
}

/// `/statusline` takes the id off the line of one running session, and nothing on the disk says so.
@Test func aNewCodexInAFolderNamedLikeASessionOnlyOpens() throws {
    let shed = try Shed()
    try shed.write(a, (2, his()))
    shed.run(1, pane: 1, folder: "/garden/\(a)/beds")
    shed.set { ($0.daemons, $0.locks[9], $0.screens[1]) = ([9], [a], idle(a)) }
    #expect(shed.look().live("codex:\(a)")?.opensOnly == true)
    #expect(throws: ActionError.moved) { try shed.check() }
}

@Test func aCodexWithAFolderOfItsOwnOnlyOpens() throws {
    let shed = try Shed()
    try shed.write(a, (2, his()))
    shed.set { $0.screens[1] = idle(a) }
    for (home, opensOnly) in [(shed.codex.path, false), (shed.codex.path + "/", false), ("", false), ("/garden/codex", true)] {
        shed.set { $0.terminals = [] }
        shed.run(1, pane: 1, holds: [a], home: home)
        #expect(shed.look().live.first?.opensOnly == opensOnly, "\(home)")
        if opensOnly { #expect(throws: ActionError.moved) { try shed.check() } } else { #expect(try !shed.check().live.opensOnly) }
    }
}

@Test func aLoadedSessionThatCannotBeReadLeavesNothingProven() throws {
    let shed = try Shed()
    try shed.write(a, (2, his()))
    try shed.write(b, (2, his()))
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: shed.file(b).path)
    shed.run(1, pane: 1)
    shed.set { ($0.daemons, $0.locks[9], $0.screens[1]) = ([9], [a, b], idle(a)) }
    #expect(throws: ActionError.unreadable) { try shed.check() }
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: shed.file(b).path)
    #expect(try !shed.check().live.opensOnly)
}

@Test func aCheckReadsTheStatusLineEvenWithTheSameStamp() throws {
    let shed = try Shed(), config = shed.codex.appending(path: "config.toml")
    try shed.write(a, (2, his()))
    shed.run(1, pane: 1, holds: [a])
    shed.set { $0.screens[1] = idle(a) }
    try FileManager.default.setAttributes([.modificationDate: time(5)], ofItemAtPath: config.path)
    #expect(shed.look().live.first?.opensOnly == false)
    try Data("[tui]\nstatus_line = [\"git-branch\"]".utf8).write(to: config)
    try FileManager.default.setAttributes([.modificationDate: time(5)], ofItemAtPath: config.path)
    #expect(shed.look().live.first?.opensOnly == false)
    #expect(throws: ActionError.moved) { try shed.check() }
}

@Test func aSessionWithTwoFilesOnlyOpens() throws {
    let shed = try Shed()
    shed.run(1, pane: 1, holds: [a])
    shed.set { $0.screens[1] = idle(a) }
    try shed.write(a, (2, his()))
    try FileManager.default.copyItem(at: shed.file(a), to: shed.file("\(a)_\(b)", at: "12-30-00"))
    #expect(shed.look().live("codex:\(a)")?.opensOnly == true)
    #expect(try shed.check().live.opensOnly)
}

@Test func outsideOrcaASessionIsInItsApp() throws {
    let shed = try Shed()
    try shed.write(a, (2, his()))
    shed.run(1, holds: [a])
    let found = shed.look(orca: false)
    #expect(found.ids == ["codex:\(a)"])
    #expect(found.live.allSatisfy { $0.otherApp?.name == "Zed" && $0.project == "garden" })
    #expect(found.known == ["codex:\(a)"])
}

@Test func aCodexOnlyInstallShowsTheRightSessionWithoutClaude() async throws {
    let shed = try Shed()
    defer { try? FileManager.default.removeItem(at: shed.codex) }
    shed.run(1, holds: [a])
    try shed.write(a, (1, begins), (2, his()), (9, ends))
    let tracker = Refresher(orca: shed.desk, claude: shed.codex.appending(path: ".claude"),
                            memory: Memory(Store(folder: shed.codex.appending(path: "tracker"))),
                            pictures: shed.codex.appending(path: "pictures"), lavish: shed.codex.appending(path: "lavish"),
                            t3: T3Threads(home: shed.t3.home), agents: shed.agents, process: { _ in nil }, clock: { time(60) })
    let state = await tracker.pass(orcaIsRunning: false, orcaIsFront: false)
    let card = try #require(state?.threads.first?.sessions.first)
    #expect(card.agent == "Codex" && card.app == "Zed" && card.open)
    #expect(card.ask?.question == "Cut them too?" && card.answerTo == nil && card.canUsePane == false)
}

@Test func codexInT3OwnsItsNativeSessionEvenWhenTheTerminalFileIsPresent() throws {
    let shed = try Shed()
    try shed.write(a, (1, begins), (2, his()), (9, ends))
    try shed.t3.add(a, thread: "plums", driver: "codex")
    let found = shed.look(orca: false)
    #expect(found.ids == ["codex:t3:plums"])
    #expect(found.facts.map(\.sessionID) == found.ids)
}

@Test func cliSourcesDoNotShareAnIdentityOrAnError() throws {
    let fail = Mutex(true)
    @Sendable func match(_ process: AgentProcess, status: ClaudeStatus) -> OtherAgents.TerminalRow {
        let id = process.agent.id + ":garden"
        var facts = Facts(sessionID: id, cwd: "/garden", firstPrompt: "Basil", startedAt: noon, lastMessageAt: noon)
        facts.agent = process.agent
        return (facts, process.pid, status)
    }
    let shed = try Shed(readers: [
        "gemini": { terminals, _ in terminals.map { match($0, status: .busy) } },
        "opencode": { terminals, _ in
            if fail.withLock({ $0 }) { throw LiveSessionsError.unreadable }
            return terminals.map { match($0, status: .idle) }
        },
    ])
    defer {
        try? FileManager.default.removeItem(at: shed.codex)
        try? FileManager.default.removeItem(at: shed.t3.home)
    }
    shed.run(11, "gemini", pane: 3)
    shed.run(12, "opencode")
    let first = shed.look()
    #expect(first.historyIncomplete && first.live.count == 2)
    #expect(first.live("gemini:garden")?.status == .busy)
    fail.withLock { $0 = false }
    let next = shed.look()
    #expect(!next.historyIncomplete && next.ids == ["gemini:garden", "opencode:garden"])
    #expect(next.live("opencode:garden")?.otherApp?.parents == [12])
    #expect(next.live.allSatisfy { $0.opensOnly })
    #expect(shed.look(taken: ["leaf-3"]).ids == ["opencode:garden"])
    shed.run(13, "gemini")
    let ambiguous = shed.look()
    #expect(ambiguous.facts.allSatisfy { $0.sessionID != "gemini:garden" })
    #expect(ambiguous.live.count == 3)
}

@Test func terminalWrappersAreNotExtraCards() throws {
    let gemini = try #require(findAgent(path: "/opt/bin/node", arguments: ["node", "/opt/lib/@google/gemini-cli/bundle/gemini.js", "-i", "basil"], among: builtInAgents))
    #expect(gemini.agent.id == "gemini" && gemini.agent.isInteractive(gemini.rest))
    #expect(!gemini.agent.isInteractive(["-p", "basil"]))
    let opencode = try #require(findAgent(path: "/bin/opencode.exe", arguments: ["opencode", "run", "basil"], among: builtInAgents))
    #expect(opencode.agent.id == "opencode" && !opencode.agent.isInteractive(opencode.rest))
    func process(_ parents: [Int32]) -> ClaudeProcess {
        ClaudeProcess(environment: [:], tty: "ttys1", isForeground: true, startedAt: noon, parents: parents)
    }
    let owners = terminalOwners([1: (agent("gemini"), process([1])), 2: (agent("gemini"), process([2,1])), 3: (agent("opencode"), process([3,2,1]))])
    #expect(owners == [2])
}
#endif

#if os(macOS)
@Test(arguments: ["gemini", "opencode"])
func aHiddenAgentKeepsItsProjectOutOfResume(name: String) throws {
    let shed = try Shed(readers: [name: { _, _ in
        var facts = Facts(sessionID: name + ":" + a, cwd: "/garden", firstPrompt: "Basil", startedAt: noon, lastMessageAt: noon)
        facts.agent = agent(name)
        return [(facts, nil, nil)]
    }])
    defer {
        try? FileManager.default.removeItem(at: shed.codex)
        try? FileManager.default.removeItem(at: shed.t3.home)
    }
    shed.set { $0.hidden[name] = ["/garden"] }
    #expect(shed.look().facts.isEmpty)
    shed.set { $0.hidden[name] = [nil] }
    #expect(shed.look().facts.isEmpty)
    shed.set { $0.hidden[name] = ["/elsewhere"] }
    #expect(shed.look().facts.count == 1)
}
#endif
