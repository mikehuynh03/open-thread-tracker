import Foundation
import Synchronization
import Testing
@testable import TrackerCore

private let a = "01a2c570-35f2-7943-a144-0000000000aa", b = "01a2c570-35f2-7943-a144-0000000000bb", c = "01a2c570-35f2-7943-a144-0000000000cc"
private let garden = "/Users/sample/Work/garden"
private let empty = "› Ask Codex to do anything"

private func time(_ second: Int) -> Date { Date(timeIntervalSince1970: 1_772_442_000 + Double(second)) }
private func screen(_ lines: [String], source: String? = "screen", draft: String? = nil) -> OrcaScreen { OrcaScreen(lines: lines, source: source, draft: draft) }
private func idle(_ id: String) -> OrcaScreen { screen(["› water the herbs", "• Done.", empty, "  model · ~/garden · \(id)", "  ? for shortcuts"]) }
private let menu = screen(["› water the herbs", "  Would you like to run this?", "› 1. Yes, proceed (y)", "  2. No (esc)", "  Press enter to confirm or esc to cancel"])

private func terminal(_ pid: Int32, _ arguments: [String] = [], folder: String = garden, start: Int = 0, agent id: String = "codex") -> AgentProcess {
    AgentProcess(pid: pid, agent: agent(id), arguments: ["codex"] + arguments, folder: folder,
                 process: ClaudeProcess(environment: [:], tty: "ttys00\(pid)", isForeground: true, startedAt: time(start)))
}

private func session(_ id: String, start: Int = 1, folder: String = garden) -> CodexFiles.Session {
    CodexFiles.Session(facts: Facts(sessionID: "codex:\(id)", cwd: folder, firstPrompt: "water the herbs", startedAt: time(start), lastMessageAt: time(start)), isTurnOpen: false, changedAt: time(start))
}

private typealias Link = CodexLinks.Link

// MARK: The screen

@Test func theIdStandsUnderThePromptAlsoOverTwoRows() {
    #expect(CodexScreen.id(on: idle(a), among: [a, b]) == a)
    let wrapped = screen(["• Done.", empty, "  model · Context 34% left · 01a2c570-35f2-  ", "  7943-a144-0000000000aa", "  ← for agents"])
    #expect(CodexScreen.id(on: wrapped, among: [a, b]) == a)
    #expect(CodexScreen.id(on: idle(a), among: [b]) == nil)
    #expect(CodexScreen.id(on: idle(a), among: []) == nil)
}

@Test func onlyAWholeStatusFieldNamesTheSession() {
    let hints = "  ← for agents · ? for shortcuts"
    #expect(CodexScreen.id(on: screen([empty, "", "  \(a) · ~/garden", hints]), among: [a]) == a)
    #expect(CodexScreen.id(on: screen([empty, "  model ·", "  \(a)", hints]), among: [a]) == a)
    for rows in [["  model · ~/garden/\(a)"], ["  beds-\(a) · model"], ["  \(a) roses"],
                 ["  model · ~/garden/", "  \(a)"], ["  model · Prune", "  \(a) · ~/garden"]] {
        #expect(CodexScreen.id(on: screen([empty] + rows + [hints]), among: [a]) == nil)
    }
    #expect(CodexScreen.id(on: screen([empty, "  ~/garden/\(a) · \(b)", hints]), among: [a, b]) == b)
}

@Test func anIdAnywhereElseSaysNothing() {
    #expect(CodexScreen.id(on: screen(["› go on with \(a)", "• \(a) it is", empty, "  model · ~/garden"]), among: [a]) == nil)
    #expect(CodexScreen.id(on: screen(["› go on with", "  \(a)", "  model · ~/garden"]), among: [a]) == nil, "his own words, not sent yet")
    #expect(CodexScreen.id(on: screen([empty, "  \(a) · \(b)"]), among: [a, b]) == nil)
    #expect(CodexScreen.id(on: screen(idle(a).lines, source: "history"), among: [a]) == nil)
    #expect(CodexScreen.id(on: menu, among: [a]) == nil)
    #expect(CodexScreen.id(on: screen([]), among: [a]) == nil)
}

@Test func onlyThePlaceholderIsAnEmptyPrompt() {
    #expect(CodexScreen.isPromptEmpty(idle(a)))
    #expect(!CodexScreen.isPromptEmpty(screen(["• Working (12s • esc to interrupt)", empty, "  model"])))
    #expect(!CodexScreen.isPromptEmpty(menu))
    #expect(!CodexScreen.isPromptEmpty(screen([empty, "• Done.", "› and the roses", "  model"])))
    #expect(!CodexScreen.isPromptEmpty(screen(["› ", "  model"])))
    #expect(!CodexScreen.isPromptEmpty(screen(["$ ls"])))
    #expect(!CodexScreen.isPromptEmpty(screen(idle(a).lines, source: "history")))
    #expect(!CodexScreen.isPromptEmpty(screen(idle(a).lines, source: nil)))
    #expect(!CodexScreen.isPromptEmpty(screen(idle(a).lines, draft: "and the roses")))
    #expect(CodexScreen.isPromptEmpty(screen(idle(a).lines, draft: "")))
}

@Test func recalledImagesFillThePromptEvenWithoutWords() {
    for rows in [["  [Image #1]"], ["  [Image #1]", "  [Image #2]  ", "", "  "]] {
        let shown = screen(rows + [empty, "  model · \(a)"])
        #expect(!CodexScreen.isPromptEmpty(shown))
        #expect(CodexScreen.id(on: shown, among: [a]) == nil)
    }
    #expect(CodexScreen.isPromptEmpty(screen(["  [Image #1]", "• Roses.", "", empty])))
}

/// Codex 0.180 lets dots drift over the blank cells of a session without messages.
@Test func driftingDotsAreBlank() {
    let shown = screen(["   ⠈        ⠐ ⠐   ", "›⠁Ask Codex to do anything    ⠈  ⠁ ⠁", "     ⠠    ⠄⠂", "  model · ~/garden · 01a2c570-35f2-  ⠁", "⠂ 7943-a144-0000000000aa ⠄", "  ← for agents"])
    #expect(CodexScreen.isPromptEmpty(shown))
    #expect(CodexScreen.id(on: shown, among: [a, b]) == a)
    #expect(!CodexScreen.isPromptEmpty(screen(["  [Image #1]  ⠁", "  ⠐   ", empty])))
    #expect(!CodexScreen.isPromptEmpty(screen(["›⠁Ask Codex to water the herbs ⠁"])))
}

@Test func ultraUsesTheDoubleMarkForThePrompt() {
    let shown = screen(["› water the herbs", "  Press enter to confirm", "» Ask Codex to do anything", "  model · \(a)"])
    #expect(!CodexScreen.isAtMenu(shown))
    #expect(CodexScreen.isPromptEmpty(shown))
    #expect(CodexScreen.id(on: shown, among: [a]) == a)
    let draft = screen([empty, "» and the roses", "  model · \(a)"])
    #expect(!CodexScreen.isPromptEmpty(draft))
    #expect(CodexScreen.id(on: draft, among: [a]) == nil)
}

@Test func aMenuIsKnownByItsLastLine() {
    #expect(CodexScreen.isAtMenu(menu))
    #expect(CodexScreen.isAtMenu(screen(["› water the herbs", "  Question 1/1", "  › 1. Roses", "  tab to add notes | enter to submit answer | esc to interrupt"])))
    #expect(!CodexScreen.isAtMenu(idle(a)))
    #expect(!CodexScreen.isAtMenu(screen(["• It says: Press enter to confirm", empty, "  model"])))
    #expect(!CodexScreen.isAtMenu(screen(menu.lines, source: "history")))
}

// MARK: The links

/// One pass of a new reader over terminals that a daemon serves.
private func links(_ terminals: [AgentProcess], held: [Int32: Set<String>] = [:], served: Set<String> = [], sessions: [CodexFiles.Session],
                   screens: [Int32: OrcaScreen] = [:]) -> [Int32: Link] {
    let all = Dictionary(uniqueKeysWithValues: terminals.map { ($0.pid, held[$0.pid] ?? []) })
    return CodexLinks().links(of: terminals, held: all, served: served, sessions: byID(sessions), screen: { screens[$0.pid] }, uptime: 0)
}

private func byID(_ sessions: [CodexFiles.Session]) -> [String: CodexFiles.Session] {
    Dictionary(uniqueKeysWithValues: sessions.map { (String($0.facts.sessionID.dropFirst(6)), $0) })
}

@Test func onlyTheScreenMakesALinkCertain() {
    #expect(links([terminal(1)], held: [1: [a]], sessions: [session(a)], screens: [1: idle(a)]) == [1: Link(id: a, isCertain: true)])
    #expect(links([terminal(1)], served: [a, b], sessions: [session(a), session(b)], screens: [1: idle(b)]) == [1: Link(id: b, isCertain: true)])
    // A helper of the session is held too, and isn't one of his.
    #expect(links([terminal(1)], held: [1: [a, c]], sessions: [session(a)]) == [1: Link(id: a, isCertain: false)])
}

@Test func ofItsOwnLocksTheLastHumanMessageThenTheLaterStartWins() {
    var rose = session(a), fern = session(b, start: 2)
    func guess() -> Link? { links([terminal(1)], held: [1: [a, b, c]], sessions: [rose, fern])[1] }
    #expect(guess() == Link(id: b, isCertain: false))
    rose.facts.lastHumanAt = time(9)
    fern.facts.lastHumanAt = time(8)
    #expect(guess() == Link(id: a, isCertain: false))
    fern.facts.lastHumanAt = time(9)
    #expect(guess() == Link(id: b, isCertain: false))
    #expect(links([terminal(1)], held: [1: [a, b]], sessions: [rose, fern], screens: [1: idle(a)])[1] == Link(id: a, isCertain: true))
}

/// Opened from inside a pane, it names that pane, whose screen shows another session.
@Test func aCodexInAnInnerTerminalIsNotCertain() {
    let found = links([terminal(1), terminal(2)], held: [2: [b]], served: [a], sessions: [session(a), session(b)], screens: [1: idle(a), 2: idle(a)])
    #expect(found == [1: Link(id: a, isCertain: true), 2: Link(id: b, isCertain: false)])
}

@Test func oneThatHoldsItsOwnIsNeverGivenASessionOfTheDaemon() {
    #expect(links([terminal(1, ["resume", a])], held: [1: [c]], served: [a], sessions: [session(a)]) == [:])
    // Its locks couldn't be read.
    #expect(CodexLinks().links(of: [terminal(1, ["resume", a])], held: [:], served: [a], sessions: byID([session(a)]), screen: { _ in idle(a) }, uptime: 0) == [:])
}

@Test func theIdItWasResumedWithIsAGuess() {
    #expect(links([terminal(1, ["resume", "--yolo", a], start: 9)], served: [a, b], sessions: [session(a), session(b)]) == [1: Link(id: a, isCertain: false)])
    #expect(links([terminal(1, ["resume", a], start: 9)], served: [b], sessions: [session(b)]) == [:])
    #expect(links([terminal(1, ["resume", "--last"], start: 9)], served: [a], sessions: [session(a)]) == [:])
}

@Test func theOnlyNewSessionInItsFolderIsAGuess() {
    #expect(links([terminal(1)], served: [a, c], sessions: [session(a)]) == [1: Link(id: a, isCertain: false)])
    #expect(links([terminal(1)], served: [a, b], sessions: [session(a), session(b)]) == [:])
    #expect(links([terminal(1, start: 9)], served: [a], sessions: [session(a)]) == [:], "older than the process")
    #expect(links([terminal(1)], served: [a], sessions: [session(a, folder: "/Users/sample/Work/pond")]) == [:])
    #expect(links([terminal(1)], served: [], sessions: [session(a)]) == [:], "nobody has it open")
    // Another agent in the folder is no rival, and gets nothing itself.
    #expect(links([terminal(1), terminal(2, agent: "gemini")], served: [a], sessions: [session(a)]) == [1: Link(id: a, isCertain: false)])
}

@Test func twoInOneFolderAreNotGuessed() {
    let two = [terminal(1), terminal(2)], both = [session(a), session(b)]
    #expect(links(two, served: [a, b], sessions: both) == [:])
    #expect(links(two, served: [a], sessions: [session(a)]) == [:])
    // The screen tells one of them, and then only one is left for the other.
    #expect(links(two, served: [a, b], sessions: both, screens: [1: idle(a), 2: menu]) == [1: Link(id: a, isCertain: true), 2: Link(id: b, isCertain: false)])
    #expect(links(two, served: [a], sessions: [session(a)], screens: [1: idle(a)]) == [1: Link(id: a, isCertain: true)])
}

@Test func oneSessionNeverStandsInTwoTerminals() {
    let two = [terminal(1, ["resume", a]), terminal(2, ["resume", a])]
    #expect(links(two, served: [a], sessions: [session(a)]) == [:])
    #expect(links(two, served: [a], sessions: [session(a)], screens: [2: idle(a)]) == [2: Link(id: a, isCertain: true)])
    #expect(links(two, served: [a], sessions: [session(a)], screens: [1: idle(a), 2: idle(a)]) == [:])
    // The one that lost isn't guessed again by its folder.
    #expect(links([terminal(1, ["resume", a], folder: "/Users/sample"), terminal(2, ["resume", a])], served: [a], sessions: [session(a)]) == [:])
}

/// Passes of one reader over one terminal.
private final class Passes: Sendable {
    let reader = CodexLinks()
    let reads = Mutex(0)

    func pass(_ uptime: Double, _ shown: OrcaScreen?, served: Set<String>, held: Set<String> = [], start: Int = 0) -> Link? {
        reader.links(of: [terminal(1, start: start)], held: [1: held], served: served, sessions: byID([session(a, folder: "/")]),
                     screen: { _ in reads.withLock { $0 += 1 }; return shown }, uptime: uptime)[1]
    }
}

@Test func aNewSessionInTheTabTakesTheOldOneAway() {
    let passes = Passes()
    #expect(passes.pass(0, idle(a), served: [a]) == Link(id: a, isCertain: true))
    // The daemon keeps the old one for a minute, and the new one has no file yet.
    #expect(passes.pass(2, idle(b), served: [a, b]) == Link(id: b, isCertain: true))
    #expect(passes.pass(62, idle(b), served: [b]) == Link(id: b, isCertain: true))
    let own = Passes()
    #expect(own.pass(0, idle(a), served: [], held: [a]) == Link(id: a, isCertain: true))
    #expect(own.pass(2, idle(b), served: [], held: [a, b]) == Link(id: b, isCertain: true))
    // Without the id on the screen the old one is only a guess, though it is the only one with a file.
    #expect(Passes().pass(2, nil, served: [], held: [a, b]) == Link(id: a, isCertain: false))
}

@Test func aSwitchBetweenLoadedSessionsShowsWithinFifteenSeconds() {
    let passes = Passes(), first = Link(id: a, isCertain: true), second = Link(id: b, isCertain: true)
    #expect(passes.pass(0, idle(a), served: [a, b]) == first)
    #expect(passes.pass(14, idle(b), served: [a, b]) == first)
    #expect(passes.pass(15, idle(b), served: [a, b]) == second)
    #expect(passes.pass(30, menu, served: [a, b]) == second)
    #expect(passes.pass(31, idle(a), served: [a, b]) == second)
    #expect(passes.pass(45, screen(["› prune the roses"]), served: [a, b]) == second)
    #expect(passes.reads.withLock { $0 } == 4)
}

@Test func aMenuKeepsTheLinkButNotAsProof() {
    let passes = Passes()
    #expect(passes.pass(0, idle(a), served: [a]) == Link(id: a, isCertain: true))
    #expect(passes.pass(2, menu, served: [a, c]) == Link(id: a, isCertain: false))
    #expect(passes.pass(16, idle(a), served: [a, c]) == Link(id: a, isCertain: false))
    #expect(passes.pass(17, idle(a), served: [a, c]) == Link(id: a, isCertain: true))
    #expect(passes.pass(19, menu, served: [c]) == nil, "nobody has it open any more")
}

@Test func anotherProcessWithTheSameNumberStartsAnew() {
    let passes = Passes()
    #expect(passes.pass(0, idle(a), served: [a]) != nil)
    #expect(passes.pass(2, nil, served: [a], start: 1) == nil)
    #expect(passes.reads.withLock { $0 } == 2)
}

@Test func theScreenIsReadOnlyWhenSomethingCanHaveChanged() {
    let certain = Passes(), open = Passes(), none = Passes()
    for second in stride(from: 0.0, to: 60, by: 2) {
        _ = certain.pass(second, idle(a), served: [a])
        _ = open.pass(second, menu, served: [a])
        _ = none.pass(second, idle(a), served: [])
    }
    #expect(certain.reads.withLock { $0 } == 1)
    #expect(open.reads.withLock { $0 } == 4)
    #expect(none.reads.withLock { $0 } == 0)
}

// MARK: The locks

#if os(macOS)
@Test func onlyADescriptorThatDisappearedCanBeSkipped() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
    let locks = home.appending(path: "thread-writer-locks")
    try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true)
    let file = locks.appending(path: "\(a).lock")
    try Data().write(to: file)
    let open = try FileHandle(forReadingFrom: file)
    defer { try? open.close() }
    func read(_ error: Int32) throws -> Set<String> {
        try codexLocks(heldBy: getpid(), home: home) { _, _, _, _, _ in
            errno = error
            return 0
        }
    }
    for error in [EBADF, ENOENT, ESRCH] { #expect(try read(error).isEmpty) }
    for error in [EPERM, EIO, EINTR] { #expect(throws: LiveSessionsError.unreadable) { try read(error) } }
}

@Test func theLocksOfAProcessAreTheFilesItHasOpen() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)"), own = ProcessInfo.processInfo.processIdentifier
    #expect(try codexLocks(heldBy: own, home: home).isEmpty)
    let locks = home.appending(path: "thread-writer-locks")
    try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true)
    for name in ["\(a).lock", "\(b).lock", ".coordination.lock"] { try Data().write(to: locks.appending(path: name)) }
    #expect(try codexLocks(heldBy: own, home: home).isEmpty, "left behind")
    let open = try [a, ".coordination"].map { try FileHandle(forReadingFrom: locks.appending(path: "\($0).lock")) }
    #expect(try codexLocks(heldBy: own, home: home) == [a])
    try open.forEach { try $0.close() }
    #expect(try codexLocks(heldBy: own, home: home).isEmpty)
    #expect(throws: LiveSessionsError.unreadable) { try codexLocks(heldBy: Int32.max, home: home) }
}
#endif
