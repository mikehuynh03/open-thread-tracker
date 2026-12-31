import Foundation
import Synchronization
import Testing
@testable import TrackerCore

private struct FixtureOrca: Orca {
    var active = "aaaa0001::/Users/sample/Work/garden"
    var statusKey = "tab-1:leaf-1"
    func worktrees() throws -> [OrcaWorktree] {
        [OrcaWorktree(id: "aaaa0001::/Users/sample/Work/garden", path: "/Users/sample/Work/garden", project: "garden", isActive: active.hasPrefix("aaaa"), statusLines: [statusKey: "Bed is ready"]),
         OrcaWorktree(id: "folder:bbbb0002", path: "/Users/sample/Work", project: "Work", isActive: active.hasPrefix("folder"), statusLines: [:])]
    }
    func terminals() throws -> OrcaTerminals {
        let garden = "aaaa0001::/Users/sample/Work/garden", pond = garden + "/.claude/worktrees/pond"
        return OrcaTerminals(
            panes: [OrcaPane(handle: "term_1", paneKey: "tab-1:leaf-1", worktreeID: garden, worktreePath: "/Users/sample/Work/garden"),
                    OrcaPane(handle: "term_2", paneKey: "tab-1:leaf-2", worktreeID: garden, worktreePath: "/Users/sample/Work/garden"),
                    OrcaPane(handle: "term_3", paneKey: "tab-2:leaf-3", worktreeID: garden, worktreePath: "/Users/sample/Work/garden"),
                    OrcaPane(handle: "term_4", paneKey: "tab-3:leaf-4", worktreeID: "folder:bbbb0002", worktreePath: "/Users/sample/Work"),
                    OrcaPane(handle: "term_5", paneKey: "tab-5:leaf-5", worktreeID: pond, worktreePath: "/Users/sample/Work/garden/.claude/worktrees/pond")],
            tabs: [OrcaTab(worktreeID: garden, id: "tab-1", title: "herb-bed-2 build", activeLeafID: "leaf-1", isActive: true),
                   OrcaTab(worktreeID: garden, id: "tab-2", title: "herb-bed-1", activeLeafID: "leaf-3", isActive: false),
                   OrcaTab(worktreeID: "folder:bbbb0002", id: "tab-3", title: nil, activeLeafID: "leaf-4", isActive: true),
                   OrcaTab(worktreeID: pond, id: "tab-5", title: "pond", activeLeafID: "leaf-5", isActive: true)])
    }
    func screen(_ terminal: String) throws -> OrcaScreen { fatalError() }
    func show(_ terminal: String) throws { fatalError() }
    func send(_ text: String, to terminal: String) throws -> SendResult { fatalError() }
    func close(_ terminal: String) throws { fatalError() }
    func create(worktree: String, command: String, title: String) throws -> String { fatalError() }
    func browserTabs() throws -> [OrcaBrowserTab] { fatalError() }
    func show(browserTab id: String, in worktree: String) throws { fatalError() }
    func createBrowserTab(_ url: String, in worktree: String) throws { fatalError() }
}

private struct Running {
    var pid: Int32, pane: String?, status = "idle", kind = "interactive", entrypoint = "cli", waitingFor: String? = nil
    var program = "Orca", app: String? = nil, tty = "ttys001", isForeground = true
    /// Seconds after 09:00:00 that the process started, and that its session file says it did.
    var start = 0, startInFile: Int?
}

private let warp = "warp://session/\(String(repeating: "0a", count: 16))"

private func time(_ second: Int) -> Date { Date(timeIntervalSince1970: 1_772_442_000 + Double(second)) }

#if os(Windows)
/// As .NET counts: tenths of a microsecond since the year 1, on the clock here.
private func localTicks(_ date: Date) -> String {
    String(Int64((date.timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT(for: date))) * 1e7) + 621_355_968_000_000_000)
}
#endif

/// How Claude writes that a process started then.
private func written(_ second: Int) -> String {
    #if os(macOS)
    "Mon Mar  2 09:00:\(String(format: "%02d", second)) 2026"
    #elseif os(Windows)
    localTicks(time(second))
    #else
    String(1_772_442_000 + second)
    #endif
}

private func live(_ running: [Running], orca: FixtureOrca? = FixtureOrca(), unreadable: [Int32] = [], t3: [String: T3Thread] = [:]) throws -> [Live] {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for one in running {
        var row: [String: Any] = ["pid": one.pid, "sessionId": "session-\(one.pid)", "status": one.status, "kind": one.kind, "entrypoint": one.entrypoint,
                                  "cwd": "/Users/sample/Work/garden", "procStart": written(one.startInFile ?? one.start), "peerFeatures": ["x"]]
        row["waitingFor"] = one.waitingFor
        try JSONSerialization.data(withJSONObject: row).write(to: folder.appending(path: "\(one.pid).json"))
    }
    try Data("secret".utf8).write(to: folder.appending(path: "10.abc.key"))
    for pid in unreadable { try Data("{\"pid\":".utf8).write(to: folder.appending(path: "\(pid).json")) }
    return try liveSessions(orca: orca, claudeSessionsFolder: folder, t3: t3, now: time(100)) { pid in
        guard let one = running.first(where: { $0.pid == pid }), let pane = one.pane else { return nil }
        return ClaudeProcess(environment: ["ORCA_PANE_KEY": pane, "TERM_PROGRAM": one.program, "WARP_FOCUS_URL": warp], tty: one.tty, isForeground: one.isForeground, startedAt: time(one.start),
                             app: URL(filePath: one.app ?? (one.program == "Orca" ? "/Applications/Orca.app" : zed)), parents: [one.pid, 5])
    }.live.sorted { $0.sessionID < $1.sessionID }
}

@Test func liveSessionIsJoinedToItsPane() throws {
    #expect(try live([Running(pid: 11, pane: "tab-1:leaf-1", status: "busy")]) == [
        Live(sessionID: "session-11", status: .busy, paneKey: "tab-1:leaf-1", terminal: "term_1", worktreeID: "aaaa0001::/Users/sample/Work/garden",
             project: "garden", tabName: "herb-bed-2 build", statusLine: "Bed is ready", isFront: true)])
}

@Test func deadAndOutsideOrcaAreDropped() throws {
    // A session elsewhere has no pane key, or one Orca doesn't list.
    #expect(try live([Running(pid: 11, pane: nil), Running(pid: 12, pane: "tab-8:leaf-8"), Running(pid: 13, pane: "tab-2:leaf-3")]).map(\.sessionID) == ["session-13"])
}

@Test func claudeStartedByAnotherSessionIsNotThatSession() throws {
    let own = Running(pid: 11, pane: "tab-1:leaf-1")
    #expect(try live([own, Running(pid: 12, pane: "tab-1:leaf-1", entrypoint: "sdk-cli")]).map(\.sessionID) == ["session-11"])
    #expect(try live([own, Running(pid: 12, pane: "tab-1:leaf-1", kind: "bg")]).map(\.sessionID) == ["session-11"])
}

@Test func claudeInAnotherAppDoesNotTakeThePaneItWasOpenedFrom() throws {
    let editor = Running(pid: 12, pane: "tab-1:leaf-1", program: "zed", tty: "ttys002", start: 9)
    let both = try live([Running(pid: 11, pane: "tab-1:leaf-1"), editor])
    #expect(both.map(\.orca?.terminal) == ["term_1", nil])
    #expect(both.map(\.otherApp?.name) == [nil, "Zed"])
    #expect(both.last?.otherApp?.parents == [12, 5])
    #expect(both.last?.project == "garden")
}

@Test func withoutOrcaTheOthersAreStillThere() throws {
    let zed = Running(pid: 12, pane: "", status: "busy", program: "zed")
    #expect(try live([zed], orca: nil).map(\.status) == [.busy])
    // One in a pane can't be placed then, and must not look closed.
    #expect(throws: LiveSessionsError.noOrca) { try live([zed, Running(pid: 11, pane: "tab-1:leaf-1")], orca: nil) }
}

@Test func onlyWarpItselfGivesALinkToThePane() throws {
    // An editor opened from Warp still has the variable, and it leads to another pane.
    let links = try live([Running(pid: 11, pane: "", program: "WarpTerminal", app: "/Applications/Warp.app"),
                          Running(pid: 12, pane: "", program: "zed"), Running(pid: 13, pane: "", program: "WarpTerminal")]).map(\.otherApp?.link?.absoluteString)
    #expect(links == [warp, nil, nil])
}

private func thread(_ name: String, isOpen: Bool = true) -> T3Thread {
    T3Thread(link: URL(string: "t3code://threads/env/\(name)")!, open: isOpen ? time(0)..<time(200) : nil)
}

@Test func aSessionInT3LeadsToItsThread() throws {
    // `t3 serve` can run in a pane of Orca, and its sessions inherit that pane.
    let both = try live([Running(pid: 11, pane: "tab-1:leaf-1"), Running(pid: 12, pane: "tab-1:leaf-1", status: "waiting", entrypoint: "t3-code", waitingFor: "input needed")],
                        t3: ["session-12": thread("plums")])
    #expect(both.map(\.orca?.terminal) == ["term_1", nil])
    #expect(both.last?.otherApp == OtherApp(app: nil, link: URL(string: "t3code://threads/env/plums")))
    #expect(both.last?.otherApp?.name == "T3 Code")
    #expect(both.last?.status == .waiting && both.last?.waitingFor == "input needed")
}

@Test func t3sOwnListDecidesWhatIsOpenThere() throws {
    let helper = Running(pid: 11, pane: "", entrypoint: "t3-code"), settled = Running(pid: 12, pane: "", entrypoint: "t3-code")
    #expect(try live([helper, settled], orca: nil, t3: ["session-12": thread("figs", isOpen: false)]).isEmpty)
    let late = T3Thread(link: URL(string: "t3code://threads/env/late")!, open: time(0)..<time(99))
    #expect(try live([], orca: nil, t3: ["a": late]).isEmpty)
}

/// T3 ends an idle Claude, and the question it asked is still his.
@Test func aThreadInT3StaysOpenWithoutAProcess() throws {
    let all = try live([], orca: nil, t3: ["a": thread("plums"), "b": thread("figs", isOpen: false)])
    #expect(all == [Live(sessionID: "a", status: .idle, spot: .app(OtherApp(app: nil, link: URL(string: "t3code://threads/env/plums"))), project: "")])
}

@Test func aThreadResumedInATerminalIsShownThere() throws {
    let all = try live([Running(pid: 11, pane: "tab-1:leaf-1")], t3: ["session-11": thread("plums")])
    #expect(all.map(\.orca?.terminal) == ["term_1"])
}

@Test func aThreadRunningInTheBackgroundDoesNotLookIdleInT3() throws {
    let job = Running(pid: 11, pane: "tab-1:leaf-1", kind: "bg")
    #expect(try live([job], t3: ["session-11": thread("plums")]).isEmpty)
}

@Test func aThreadInT3ThatCannotBeToldIsNotGuessed() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(#"{"pid":11,"sessionId":"a","kind":"interactive","entrypoint":"t3-code"}"#.utf8).write(to: folder.appending(path: "11.json"))
    var unsure: [String?] = []
    let found = try liveSessions(orca: nil, claudeSessionsFolder: folder, t3: ["a": thread("plums")], now: time(100), process: { _ in throw CommandTimeout() }) { _, id, _ in unsure.append(id) }
    #expect(found.live.isEmpty)
    #expect(unsure == ["a"])
}

@Test func inheritedOrcaVariablesDoNotTurnAnEditorIntoAPane() throws {
    let editor = Running(pid: 11, pane: "tab-1:leaf-1", app: zed)
    #expect(try live([editor]).first?.otherApp?.name == "Zed")
    #expect(try live([editor], orca: nil).first?.otherApp?.name == "Zed")
}

/// Orca starts its terminals from an app of its own inside its data folder. One that no app is around can still be Orca's.
@Test func orcasHelperAppIsOrca() throws {
    let helper = "/Users/sample/Library/Application Support/orca/daemon-host/macos/terminal-host-1/app.noindex/Orca Agents.app"
    #expect(try live([Running(pid: 11, pane: "tab-1:leaf-1", app: helper)]).first?.orca != nil)
}

@Test func aSuspendedSessionDoesNotOwnThePrompt() throws {
    #expect(try live([Running(pid: 11, pane: "tab-1:leaf-1", isForeground: false)]).isEmpty)
}

@Test func twoTerminalsClaimingOnePaneKeepTheOlderSession() throws {
    let younger = Running(pid: 11, pane: "tab-1:leaf-1", tty: "ttys002", start: 9)
    #expect(try live([younger, Running(pid: 12, pane: "tab-1:leaf-1", start: 5)]).map(\.sessionID) == ["session-12"])
    #expect(try live([younger, Running(pid: 12, pane: "tab-1:leaf-1", start: 9)]) == [])
}

@Test func oneTerminalWithTwoSessionsKeepsTheForegroundOne() throws {
    let older = Running(pid: 11, pane: "tab-1:leaf-1", isForeground: false, start: 1)
    #expect(try live([older, Running(pid: 12, pane: "tab-1:leaf-1", start: 5)]).map(\.sessionID) == ["session-12"])
    #expect(try live([older, Running(pid: 12, pane: "tab-1:leaf-1", isForeground: false, start: 5)]) == [])
    #expect(try live([Running(pid: 11, pane: "tab-1:leaf-1"), Running(pid: 12, pane: "tab-1:leaf-1", start: 5)]) == [])
    // The suspended one shows which terminal is the pane's own.
    #expect(try live([older, Running(pid: 12, pane: "tab-1:leaf-1", start: 5), Running(pid: 13, pane: "tab-1:leaf-1", tty: "ttys002", start: 3)]).map(\.sessionID) == ["session-12"])
}

@Test func sessionFollowsItsPaneToANewTab() throws {
    // The process keeps the key it started with.
    #expect(try live([Running(pid: 11, pane: "tab-old:leaf-1")]) == live([Running(pid: 11, pane: "tab-1:leaf-1")]))
    #expect(try live([Running(pid: 11, pane: "tab-old:leaf-1")]).first?.orca?.paneKey == "tab-1:leaf-1")
    var orca = FixtureOrca()
    orca.statusKey = "tab-old:leaf-1"
    #expect(try live([Running(pid: 11, pane: "tab-old:leaf-1")], orca: orca).first?.statusLine == "Bed is ready")
}

@Test func reusedPidDoesNotMatchTheOldSession() throws {
    #expect(try live([Running(pid: 11, pane: "tab-1:leaf-1", start: 9, startInFile: 2)]) == [])
}

@Test func unreadableSessionFileOfALiveClaudeThrows() throws {
    #expect(throws: LiveSessionsError.unreadable) { try live([Running(pid: 11, pane: "tab-1:leaf-1")], unreadable: [11]) }
    // Left behind by a process that is gone.
    #expect(try live([Running(pid: 11, pane: "tab-1:leaf-1")], unreadable: [99]).map(\.sessionID) == ["session-11"])
}

@Test func halfWrittenSessionFileIsReadAgain() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "11.json")
    try Data("{\"pid\":".utf8).write(to: file)
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 0.01)
        try? Data(#"{"pid":11,"sessionId":"session-11","kind":"interactive","entrypoint":"cli","procStart":"\#(written(0))"}"#.utf8).write(to: file, options: .atomic)
    }
    let found = try liveSessions(orca: FixtureOrca(), claudeSessionsFolder: folder) { _ in
        ClaudeProcess(environment: ["ORCA_PANE_KEY": "tab-1:leaf-1", "TERM_PROGRAM": "Orca"], tty: "ttys001", isForeground: true, startedAt: time(0), app: URL(filePath: "/Applications/Orca.app"))
    }.live
    #expect(found.map(\.sessionID) == ["session-11"])
}

@Test func processThatCannotBeLookedUpThrows() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(#"{"pid":11,"sessionId":"session-11","kind":"interactive","entrypoint":"cli"}"#.utf8).write(to: folder.appending(path: "11.json"))
    #expect(throws: CommandTimeout.self) { try liveSessions(orca: FixtureOrca(), claudeSessionsFolder: folder) { _ in throw CommandTimeout() } }
}

@Test func frontNeedsTheWorktreeTheTabAndTheHalf() throws {
    let all = [Running(pid: 11, pane: "tab-1:leaf-1"), Running(pid: 12, pane: "tab-1:leaf-2"), Running(pid: 13, pane: "tab-2:leaf-3"), Running(pid: 14, pane: "tab-3:leaf-4")]
    #expect(try live(all).filter(\.isFront).map(\.sessionID) == ["session-11"])
    #expect(try live(all, orca: FixtureOrca(active: "folder:bbbb0002")).filter(\.isFront).map(\.sessionID) == ["session-14"])
}

@Test func worktreeOrcaDoesNotListTakesTheProjectOfItsRepo() throws {
    let pond = try #require(try live([Running(pid: 15, pane: "tab-5:leaf-5")]).first)
    #expect(pond.project == "garden")
    #expect(!pond.isFront)
}

@Test func aStatusItDoesNotKnowIsIdle() throws {
    #expect(try live([Running(pid: 11, pane: "tab-1:leaf-1", status: "shell"), Running(pid: 13, pane: "tab-2:leaf-3", status: "dozing")]).map(\.status) == [.shell, .idle])
    let read = try live([Running(pid: 11, pane: "tab-1:leaf-1", status: "dozing"), Running(pid: 13, pane: "tab-2:leaf-3", status: "idle")])
    #expect(read.map(\.isStatusKnown) == [false, true])
}

@Test(arguments: ["permission prompt", "input needed"]) func aSessionAtAMenuSaysWhatItWaitsFor(reason: String) throws {
    let read = try live([Running(pid: 11, pane: "tab-1:leaf-1", status: "waiting", waitingFor: reason), Running(pid: 13, pane: "tab-2:leaf-3")])
    #expect(read.map(\.status) == [.waiting, .idle])
    #expect(read.map(\.waitingFor) == [reason, nil])
}

#if os(macOS)
@Test func processIsReadFromPs() throws {
    let start = "ttys009  S+   Mon Mar  2 09:00:05 2026     "
    let read = try #require(try parseProcess(start + "claude --plugin-dir /Users/sample/Library/Application Support/x say ORCA_PANE_KEY=fake:one HOME=/Users/sample TERM_PROGRAM=Some Terminal ORCA_PANE_KEY=tab-1:leaf-1 WARP_FOCUS_URL= SECRET=1\n"))
    #expect(read.tty == "ttys009")
    #expect(read.isForeground)
    #expect(read.startedAt == time(5))
    // Passwords and keys can be among the rest, so nothing else is kept.
    #expect(read.environment == ["ORCA_PANE_KEY": "tab-1:leaf-1", "TERM_PROGRAM": "Some Terminal", "WARP_FOCUS_URL": ""])
    #expect(try parseProcess("??       Ss   Mon Mar 12 09:00:05 2026     /Users/sample/.local/bin/claude A=1")?.isForeground == false)
}
#endif

@Test func anotherProgramOrNoneIsNotClaude() throws {
    #if os(macOS)
    #expect(try parseProcess("ttys009  S+   Mon Mar  2 09:00:05 2026     node server.js ORCA_PANE_KEY=tab-1:leaf-1") == nil)
    #expect(throws: LiveSessionsError.unreadable) { try parseProcess("claude A=1") }
    #endif
    #expect(try claudeProcess(pid: ProcessInfo.processInfo.processIdentifier) == nil)
    #expect(try claudeProcess(pid: 99_998) == nil)
}

#if os(macOS)
@Test func eachProcessIsLookedUpOnceUntilItEnds() throws {
    let asked = Mutex<[Int32]>([])
    let reader = ProcessReader { pid in
        asked.withLock { $0.append(pid) }
        let line = String(decoding: try runCommand("/usr/bin/env", ["TZ=UTC", "/bin/ps", "-o", "tty=,stat=,lstart=,command=", "-p", "\(pid)"], timeout: 5).output, as: UTF8.self)
        let columns = line.split(separator: " ", maxSplits: 7)
        return try parseProcess((columns[..<7] + ["claude TERM_PROGRAM=zed"]).joined(separator: " "))
    }
    let sleeper = Process()
    sleeper.executableURL = URL(filePath: "/bin/sleep")
    sleeper.arguments = ["30"]
    try sleeper.run()
    let pid = sleeper.processIdentifier
    let first = try reader.process(pid)
    #expect(first?.environment == ["TERM_PROGRAM": "zed"])
    #expect(try reader.process(pid) == first)
    #expect(asked.withLock { $0 } == [pid])
    sleeper.terminate()
    sleeper.waitUntilExit()
    #expect(try reader.process(pid) == nil)
}
#endif

@Test func aProcessThatIsNotClaudeIsAskedAboutAgain() throws {
    let asked = Mutex(0)
    let reader = ProcessReader { _ in asked.withLock { $0 += 1 }; return nil }
    let own = ProcessInfo.processInfo.processIdentifier
    #expect(try reader.process(own) == nil)
    #expect(try reader.process(own) == nil)
    #expect(asked.withLock { $0 } == 2)
}

/// What `liveSessions` says runs, with "a" in a pane and `more` next to it. pid 12 can't be looked up, and pid 13 is gone.
private func running(with more: String) throws -> Set<String> {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let own = #"{"pid":11,"sessionId":"a","kind":"interactive","entrypoint":"cli"}"#
    for (index, row) in [own, more].enumerated() { try Data(row.utf8).write(to: folder.appending(path: "\(index).json")) }
    let found = try liveSessions(orca: FixtureOrca(), claudeSessionsFolder: folder) { pid in
        if pid == 12 { throw LiveSessionsError.unreadable }
        return pid == 13 ? nil : ClaudeProcess(environment: ["ORCA_PANE_KEY": "tab-1:leaf-1", "TERM_PROGRAM": "Orca"], tty: "ttys001", isForeground: true, startedAt: time(0), app: URL(filePath: "/Applications/Orca.app"))
    }
    #expect(found.live.map(\.sessionID) == ["a"])
    return Set(found.running.values)
}

@Test func aClaudeWithoutAPaneOfItsOwnCountsAsRunning() throws {
    #expect(try running(with: #"{"pid":14,"sessionId":"b","kind":"bg","entrypoint":"cli"}"#) == ["a", "b"])
    #expect(try running(with: #"{"pid":14,"sessionId":"b","kind":"interactive","entrypoint":"sdk-cli","procStart":"\#(written(0))"}"#) == ["a", "b"])
    #expect(try running(with: #"{"pid":14,"sessionId":"b","kind":"bg","entrypoint":"cli","procStart":"\#(written(7))"}"#) == ["a"], "its number belongs to another now")
    #expect(try running(with: #"{"pid":13,"sessionId":"b","kind":"bg","entrypoint":"cli","procStart":"soon"}"#) == ["a"])
}

@Test func aBackgroundClaudeThatCannotBeCheckedHoldsUpNothing() throws {
    #expect(try running(with: #"{"pid":12,"sessionId":"b","kind":"bg","entrypoint":"cli"}"#) == ["a", "b"])
    #expect(try running(with: #"{"pid":14,"sessionId":"b","kind":"interactive","entrypoint":"sdk-cli","procStart":"soon"}"#) == ["a", "b"])
    #expect(throws: LiveSessionsError.unreadable) { try running(with: #"{"pid":14,"sessionId":"b","kind":"interactive","entrypoint":"cli","procStart":"soon"}"#) }
}
