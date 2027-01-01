import Foundation
import Testing
import TrackerCore

protocol ReadOnlyOrca: Orca {}

extension ReadOnlyOrca {
    func screen(_ terminal: String) throws -> OrcaScreen { fatalError() }
    func show(_ terminal: String) throws { fatalError() }
    func send(_ text: String, to terminal: String) throws -> SendResult { fatalError() }
    func close(_ terminal: String) throws { fatalError() }
    func create(worktree: String, command: String, title: String) throws -> String { fatalError() }
    func browserTabs() throws -> [OrcaBrowserTab] { fatalError() }
    func show(browserTab id: String, in worktree: String) throws { fatalError() }
    func createBrowserTab(_ url: String, in worktree: String) throws { fatalError() }
}

// The stand-ins are shell scripts. `aCommandRunsOnWindows` checks what is different there.
#if !os(Windows)
/// A stand-in for the `orca` command: prints a fixture and writes down its arguments, one per line.
private struct FakeCommand {
    let path: String
    init(_ body: String) throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.appending(path: "orca").path
        // Another program writes it. Linux doesn't start a file that is open for writing, and a program that another test starts just then gets a copy of all that is open here.
        let script = "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$0.args\"\n\(body)\n"
        try #require(try runCommand("/bin/sh", ["-c", #"printf %s "$1" > "$2" && chmod 755 "$2""#, "sh", script, path], timeout: 10).status == 0)
    }
    init(printing name: String, exit: Int = 0) throws {
        try self.init("cat '\(Bundle.module.resourceURL!.path)/Fixtures/\(name)'\nexit \(exit)")
    }
    var orca: OrcaCLI { OrcaCLI(path: path) }
    var arguments: [String] {
        get throws { try String(contentsOfFile: path + ".args", encoding: .utf8).split(separator: "\n").map(String.init) }
    }
}

@Test func orcaWorktrees() throws {
    let command = try FakeCommand(printing: "worktree-ps.json")
    let worktrees = try command.orca.worktrees()
    #expect(worktrees == [
        OrcaWorktree(id: "aaaa0001::/Users/sample/Work/garden", path: "/Users/sample/Work/garden", project: "garden", isActive: true, statusLines: ["tab-1:leaf-1": "Bed is ready", "tab-1:leaf-2": ""]),
        OrcaWorktree(id: "folder:bbbb0002", path: "/Users/sample/Work", project: "Work", isActive: false, statusLines: ["tab-3:leaf-4": "Waiting"]),
    ])
    #expect(try command.arguments == ["worktree", "ps", "--limit", "10000", "--json"])
}

@Test func orcaTerminalsReadsSplitWindowsAndSplitTabs() throws {
    let command = try FakeCommand(printing: "terminal-list.json")
    let terminals = try command.orca.terminals()
    #expect(terminals.panes.map(\.handle) == ["term_1", "term_2", "term_3", "term_4", "term_5"])
    #expect(terminals.panes[1] == OrcaPane(handle: "term_2", paneKey: "tab-1:leaf-2", worktreeID: "aaaa0001::/Users/sample/Work/garden", worktreePath: "/Users/sample/Work/garden"))
    #expect(terminals.tabs == [
        OrcaTab(worktreeID: "aaaa0001::/Users/sample/Work/garden", id: "tab-1", title: "herb-bed-2 build", activeLeafID: "leaf-1", isActive: true),
        OrcaTab(worktreeID: "aaaa0001::/Users/sample/Work/garden", id: "tab-2", title: "herb-bed-1", activeLeafID: "leaf-3", isActive: false),
        OrcaTab(worktreeID: "folder:bbbb0002", id: "tab-3", title: nil, activeLeafID: "leaf-4", isActive: true),
    ])
    #expect(try command.arguments == ["terminal", "list", "--include-visual-layouts", "--limit", "10000", "--json"])
}

@Test func orcaScreen() throws {
    let command = try FakeCommand(printing: "terminal-read.json")
    #expect(try command.orca.screen("term_1") == OrcaScreen(lines: ["Bed is ready", "❯ "], source: "screen", draft: "half typed"))
    #expect(try command.arguments == ["terminal", "read", "--terminal", "term_1", "--screen", "--json"])
}

@Test func orcaSendKeepsTheTextExact() throws {
    let command = try FakeCommand(printing: "terminal-send.json")
    let result = try command.orca.send("--wait $HOME 'a' = \"b\"", to: "term_1")
    #expect(result == SendResult(stages: ["input_accepted", "turn_started"], blocked: nil))
    // As two arguments, orca would read an answer that starts with -- as another option.
    #expect(try command.arguments == ["terminal", "send", "--terminal", "term_1", "--text=--wait $HOME 'a' = \"b\"", "--enter", "--wait-submit", "8", "--json"])
}

@Test func orcaSendThatIsNotAcceptedIsBlocked() throws {
    let command = try FakeCommand(#"echo '{"result":{"send":{"handle":"term_1","accepted":false,"bytesWritten":0,"refusedReason":"stopping"}}}'; exit 1"#)
    #expect(try command.orca.send("yes", to: "term_1") == SendResult(stages: [], blocked: "stopping"))
}

@Test func onlyOrcaItselfSaysThatNothingWasSent() throws {
    let answers = [#"{"requestSent":false,"nextSteps":["Wait"]}"#: OrcaError.unsent("runtime_unavailable"), #"{"effectsApplied":false}"#: .unsent("runtime_unavailable"),
                   #"{"requestSent":true}"#: .refused("runtime_unavailable"), #""words""#: .refused("runtime_unavailable")]
    for (data, error) in answers {
        let command = try FakeCommand(#"echo '{"ok":false,"error":{"code":"runtime_unavailable","message":"x","data":\#(data)}}'; exit 1"#)
        #expect(throws: error) { try command.orca.send("yes", to: "term_1") }
    }
}

@Test func orcaShowCloseCreate() throws {
    let show = try FakeCommand(printing: "terminal-switch.json")
    try show.orca.show("term_1")
    #expect(try show.arguments == ["terminal", "switch", "--terminal", "term_1", "--json"])

    let close = try FakeCommand(printing: "terminal-close.json")
    try close.orca.close("term_1")
    #expect(try close.arguments == ["terminal", "close", "--terminal", "term_1", "--json"])

    let create = try FakeCommand(printing: "terminal-create.json")
    #expect(try create.orca.create(worktree: "aaaa0001::/a b", command: "cd '/a b' && claude", title: "herb-bed-2") == "term_7")
    #expect(try create.arguments == ["terminal", "create", "--worktree", "id:aaaa0001::/a b", "--command=cd '/a b' && claude", "--title=herb-bed-2", "--focus", "--json"])
    _ = try create.orca.create(worktree: "folder:bbbb0002", command: "claude", title: "x")
    #expect(try create.arguments[3] == "folder:bbbb0002")
}

@Test func orcaBrowserTabs() throws {
    let list = try FakeCommand(#"echo '{"ok":true,"result":{"tabs":[{"browserPageId":"p1","index":0,"url":"http://localhost/a","worktreeId":"w::/a b","loaded":false},{"browserPageId":"p2","index":1,"url":"about:blank","worktreeId":null}]}}'"#)
    #expect(try list.orca.browserTabs() == [OrcaBrowserTab(id: "p1", url: "http://localhost/a", worktreeID: "w::/a b"), OrcaBrowserTab(id: "p2", url: "about:blank", worktreeID: nil)])
    #expect(try list.arguments == ["tab", "list", "--worktree", "all", "--json"])

    let done = try FakeCommand(#"echo '{"ok":true,"result":{"browserPageId":"p1"}}'"#)
    try done.orca.show(browserTab: "p1", in: "w::/a b")
    #expect(try done.arguments == ["tab", "switch", "--page", "p1", "--worktree", "id:w::/a b", "--focus", "--json"])
    try done.orca.createBrowserTab("http://localhost/a", in: "folder:f")
    #expect(try done.arguments == ["tab", "create", "--url", "http://localhost/a", "--worktree", "folder:f", "--split", "right", "--focus", "--json"])
}

@Test func orcaRefusalNamesItsCode() throws {
    let stale = try FakeCommand(printing: "terminal-stale.json", exit: 1)
    #expect(throws: OrcaError.refused("terminal_handle_stale")) { try stale.orca.show("term_1") }
    #expect(throws: OrcaError.refused("terminal_handle_stale")) { try stale.orca.send("yes", to: "term_1") }
    // It can come after Enter as well, so it is no proof that nothing was sent.
    let blocked = try FakeCommand(printing: "terminal-send-blocked.json", exit: 1)
    #expect(throws: OrcaError.refused("agent_prompt_blocked")) { try blocked.orca.send("yes", to: "term_1") }
    let garbage = try FakeCommand("echo not json")
    #expect(throws: OrcaError.unreadable) { try garbage.orca.worktrees() }
}

@Test func commandWithALargeAnswerDoesNotBlock() throws {
    let command = try FakeCommand("head -c 3000000 /dev/zero >&2; head -c 3000000 /dev/zero")
    let result = try runCommand(command.path, [], timeout: 5)
    #expect(result.output.count == 3_000_000)
    #expect(result.status == 0)
}

@Test func commandThatHangsIsStopped() throws {
    let command = try FakeCommand("exec sleep 30")
    let start = Date.now
    #expect(throws: CommandTimeout.self) { try runCommand(command.path, [], timeout: 0.3) }
    #expect(Date.now.timeIntervalSince(start) < 3)
}

@Test func aStoppedCommandLeavesNoOpenPipe() throws {
    // The child outlives the command and holds the pipe. Its late write only fails once our end is closed.
    let command = try FakeCommand("(trap '' PIPE; sleep 1; echo late 2>/dev/null || touch \"$0.closed\") &\nexec sleep 30")
    #expect(throws: CommandTimeout.self) { try runCommand(command.path, [], timeout: 0.3) }
    Thread.sleep(forTimeInterval: 1.5)
    #expect(FileManager.default.fileExists(atPath: command.path + ".closed"))
}

@Test func manyCommandsAtOnceDoNotStarveEachOther() async throws {
    let command = try FakeCommand("echo hi")
    try await withThrowingTaskGroup { group in
        for _ in 0..<60 { group.addTask { try runCommand(command.path, [], timeout: 5).status } }
        for try await status in group { #expect(status == 0) }
    }
}
#endif
