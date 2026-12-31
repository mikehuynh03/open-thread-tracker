import Foundation
import Testing
@testable import TrackerCore

private let day = 24.0 * 3600
/// Minutes after a fixed start.
private func at(_ minutes: Double) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + minutes * 60) }
private let handoffs = "\(homeFolder)/.claude/handoffs"
private let ask = ForYou.ask(question: "Plant it?", answers: ["Plant it", "Wait"])

/// A session he wrote in once, at `start`, that answered a minute later.
private func facts(_ id: String, _ prompt: String = "Water the beds", start: Double = 0, human: Double? = nil, reply: Double? = nil,
                   forYou: ForYou? = nil, last: Double? = nil, cwd: String = "/Users/sample/Work/garden", wrote: [String] = [], title: String? = nil) -> Facts {
    Facts(sessionID: id, cwd: cwd, firstPrompt: prompt, startedAt: at(start), lastMessageAt: at(last ?? max(reply ?? start + 1, human ?? start)),
          lastHumanAt: at(human ?? start), lastHumanText: prompt, lastReply: Reply(id: "\(id)-reply", at: at(reply ?? start + 1), forYou: forYou),
          handoffsWritten: wrote, title: title)
}

private func live(_ id: String, _ status: ClaudeStatus = .idle, tab: String? = nil, project: String = "allotment") -> Live {
    Live(sessionID: id, status: status, paneKey: "pane-\(id)", terminal: "term-\(id)", worktreeID: "tree", project: project,
         tabName: tab, statusLine: nil, isFront: false)
}

/// `clears` holds, by the session that came after, the ones he cleared and when.
private func threads(_ facts: [Facts], _ live: [Live] = [], worktrees: [OrcaWorktree] = [], saved: Saved = Saved(), clears: [String: (String, Double)] = [:],
                     now: Double = 60) -> [SessionThread] {
    buildThreads(facts: facts, live: live, worktrees: worktrees, saved: saved, clears: clears.mapValues { Clear(sessionIDs: [$0.0], at: at($0.1)) }, now: at(now))
}

/// The state of one open session that is a thread of its own.
private func state(_ status: ClaudeStatus, _ forYou: ForYou?, human: Double = 0, reply: Double = 1, seen: Double? = nil) -> SessionState? {
    threads([facts("a", human: human, reply: reply, forYou: forYou)], [live("a", status)], saved: Saved(seenAt: seen.map { ["a": at($0)] } ?? [:]))
        .first?.sessions.first?.state
}

private func ids(_ threads: [SessionThread]) -> [[String]] { threads.map { $0.sessions.map(\.facts.sessionID) } }

// MARK: Cleared sessions

@Test func aClearedSessionLeavesUntilHeWritesInItAgain() {
    #expect(ids(threads([facts("a"), facts("b")], [live("a")], clears: ["new": ("a", 5)])) == [["b"]])
    #expect(ids(threads([facts("a", human: 5)], clears: ["new": ("a", 5)])) == [])
    #expect(ids(threads([facts("a", human: 9)], clears: ["new": ("a", 5)])) == [["a"]])
    // The later one of a clear and a delete counts.
    #expect(ids(threads([facts("a", human: 9)], saved: Saved(deletedAt: ["a": at(12)]), clears: ["new": ("a", 5)])) == [])
}

@Test func twoClearsInARowEndBoth() {
    let clears = ["b": ("a", 5.0), "c": ("b", 20.0)]
    #expect(ids(threads([facts("a"), facts("b", start: 6)], [live("c")], clears: clears)) == [])
    #expect(ids(threads([facts("a"), facts("c", start: 21)], [live("c")], clears: clears)) == [["c"]], "also when he wrote nothing in the one between")
}

@Test func aClearOfAnUnknownSessionChangesNothing() {
    #expect(ids(threads([facts("a")], clears: ["a": ("gone", 0)])) == [["a"]])
}

@Test func theSessionAfterAClearIsNotPartOfTheOldThread() {
    // It sits in the same tab, which may still have the old name.
    let old = facts("a", "You are session herb-bed-3."), tabs = Saved(tabName: ["a": "herb-bed-3 build"])
    let built = threads([facts("z", "You are session herb-bed-2.", start: -9), old, facts("new", "Fix the gate", start: 6)], [live("new", tab: "herb-bed-3 build")], saved: tabs, clears: ["new": ("a", 5)])
    #expect(ids(built).sorted { $0[0] < $1[0] } == [["new"], ["z"]])
    #expect(built.first { $0.key == "new" }?.name == "Fix the gate")
    let told = threads([old, facts("new", "You are session herb-bed-4.", start: 6)], [live("new", tab: "herb-bed-3 build")], saved: tabs, clears: ["new": ("a", 5)])
    #expect(told.map(\.name) == ["herb bed"])
    #expect(told.first?.sessions.map(\.number) == [4])
}

// MARK: Grouping

@Test(arguments: [
    ("You are session navigation-audit-15. Read \(handoffs)/audit.md first.", "navigation audit", 15),
    ("You are session greenhouse-first-run-8 fix. Read it.", "greenhouse first run", 8),
    ("Build the plan, then stop.\n\nYou are session herb-bed-3 build, running on Opus.", "herb bed", 3),
])
func nameAndNumberComeFromTheFirstMessage(prompt: String, name: String, number: Int) throws {
    let thread = try #require(threads([facts("a", prompt)]).first)
    #expect(thread.name == name)
    #expect(thread.sessions.map(\.number) == [number])
}

@Test func oneNameIsOneThreadOldestFirst() {
    let built = threads([facts("c", "You are session herb-bed-3.", start: 30), facts("a", "You are session herb-bed-1.", start: 10),
                         facts("x", "You are session pond-2.", start: 5), facts("b", "You are session herb-bed-2.", start: 20)])
    #expect(ids(built) == [["a", "b", "c"], ["x"]])
}

@Test func sameHandoffFileWithoutANameIsOneThread() {
    let built = threads([facts("a", "Read \(handoffs)/garden/pond-liner.md first and follow it."),
                         facts("b", "Go on with `~/.claude/handoffs/garden/pond-liner.md`.", start: 5),
                         facts("c", "Read ~/.claude/handoffs/garden/shed.md.", start: 9)])
    #expect(ids(built) == [["c"], ["a", "b"]])
    #expect(built.last?.name == "pond liner")
    #expect(built.last?.sessions.map(\.number) == [nil, nil])
}

@Test func anUnnamedSessionJoinsTheOneThreadThatUsesItsHandoffFile() {
    let built = threads([facts("a", "Read \(handoffs)/bed.md."), facts("b", "You are session herb-bed-2. Read \(handoffs)/bed.md.", start: 5)])
    #expect(ids(built) == [["a", "b"]])
    #expect(built.first?.name == "herb bed")
}

@Test func aHandoffFileOfTwoNamedThreadsMergesNeither() {
    let file = "Read \(handoffs)/guide.md"
    let built = threads([facts("a", "You are session pond-2. \(file)", start: 1), facts("b", "You are session shed-2. \(file)", start: 2),
                         facts("c", file, start: 3), facts("d", file, start: 4)])
    // The two without a name still started from the same file, so they are one thread.
    #expect(ids(built) == [["c", "d"], ["b"], ["a"]])
}

@Test func theTabNameCountsOnlyWithoutANameInTheFirstMessage() throws {
    let built = threads([facts("a", start: 1), facts("b", "You are session herb-bed-2.", start: 2), facts("c", start: 3)],
                        [live("a", tab: "herb-bed-1 plan"), live("b", tab: "pond-7"), live("c", tab: "Fix the shed-3 door")])
    #expect(ids(built) == [["c"], ["a", "b"]])
    #expect(built.last?.sessions.map(\.number) == [1, 2])
    #expect(built.first?.name == "Fix the shed-3 door")
}

@Test func theSessionThatWroteTheHandoffFileIsNumberOne() {
    let file = "\(handoffs)/bed.md"
    let second = facts("b", "You are session herb-bed-2. Read \(file)", start: 10, wrote: [file])
    let built = threads([facts("a", start: 1, wrote: [file]), second, facts("later", start: 20, wrote: [file])])
    #expect(ids(built) == [["later"], ["a", "b"]])
    #expect(built.last?.sessions.map(\.number) == [1, 2])
}

@Test func theWriterStaysOutWhenNumberOneIsTaken() {
    let file = "\(handoffs)/bed.md"
    let built = threads([facts("a", start: 1, wrote: [file]), facts("b", "You are session herb-bed-1. Read \(file)", start: 10)])
    #expect(ids(built) == [["b"], ["a"]])
}

@Test func aNamedWriterStaysInItsOwnThread() {
    let file = "\(handoffs)/bed.md"
    let built = threads([facts("a", "You are session pond-4.", start: 1, wrote: [file]), facts("b", "You are session herb-bed-2. Read \(file)", start: 10),
                         facts("c", start: 5, wrote: [file])])
    #expect(ids(built) == [["b"], ["c"], ["a"]])
}

@Test func aSessionThatStartedLaterDidNotBeginTheThread() {
    let file = "\(handoffs)/bed.md"
    let built = threads([facts("b", "You are session herb-bed-2. Read \(file)", start: 10), facts("a", start: 20, wrote: [file])])
    #expect(ids(built) == [["a"], ["b"]])
}

@Test func theWriterOfAFileOfTwoNamedThreadsJoinsNeither() {
    let file = "\(handoffs)/guide.md"
    let built = threads([facts("a", start: 1, wrote: [file]), facts("b", "You are session pond-2. Read \(file)", start: 10),
                         facts("c", "You are session shed-2. Read \(file)", start: 20)])
    #expect(ids(built) == [["c"], ["b"], ["a"]])
}

@Test func aFirstMemberThatWroteTheFileIsNumberOneIfThatIsFree() {
    let file = "\(handoffs)/bed.md"
    let first = facts("a", "Read \(file)", start: 1, wrote: [file])
    #expect(threads([first, facts("b", "You are session herb-bed-2. Read \(file)", start: 10)]).first?.sessions.map(\.number) == [1, 2])
    #expect(threads([first, facts("b", "You are session herb-bed-1. Read \(file)", start: 10)]).first?.sessions.map(\.number) == [nil, 1])
    // A number of its own stays.
    #expect(threads([facts("a", "You are session herb-bed-2. Read \(file)", wrote: [file])]).first?.sessions.map(\.number) == [2])
}

@Test func aWriterThatSharesItsOwnHandoffFileStaysThere() {
    let file = "\(handoffs)/bed.md"
    let built = threads([facts("a", "Read \(handoffs)/pond.md", start: 1, wrote: [file]), facts("b", "Read \(handoffs)/pond.md", start: 2),
                         facts("c", "You are session herb-bed-2. Read \(file)", start: 10)])
    #expect(ids(built) == [["c"], ["a", "b"]])
}

@Test(arguments: ["`herb-bed-3`", "\"herb-bed-3\"", "'herb-bed-3'", "**herb-bed-3 build**", "\u{201C}herb-bed-3\u{201D}"])
func theNameMayStandInQuotesOrMarks(name: String) {
    let thread = threads([facts("a", "You are session \(name). Read it.")]).first
    #expect(thread?.name == "herb bed")
    #expect(thread?.sessions.map(\.number) == [3])
}

@Test func namesMatchWhateverTheirCaseAndShowTheNewestSpelling() {
    let file = "\(handoffs)/bed.md"
    let built = threads([facts("a", "You are session herb-bed-1. Read \(file)", start: 1), facts("b", "You are session Herb-Bed-2. Read \(file)", start: 2),
                         facts("c", start: 3), facts("d", "Read \(file)", start: 4)], [live("c", tab: "HERB-bed-3 fix")])
    #expect(ids(built) == [["a", "b", "c", "d"]])
    #expect(built.first?.name == "HERB bed")
    #expect(built.first?.key == "herb-bed")
}

@Test func aTabNameWithoutALetterIsNoThreadName() {
    let built = threads([facts("a", start: 1), facts("b", start: 2)], [live("a", tab: "2026-12-24 notes"), live("b", tab: "2026-12-25 notes")])
    #expect(built.map(\.name) == ["2026-12-25 notes", "2026-12-24 notes"])
    #expect(built.flatMap(\.sessions).map(\.number) == [nil, nil])
}

@Test func aClosedSessionKeepsTheTabNameItLastHad() {
    let saved = Saved(tabName: ["a": "herb-bed-1 plan", "c": "Watering", "d": "old name"])
    let built = threads([facts("a", start: 1), facts("b", "You are session herb-bed-2.", start: 2), facts("c", start: 3), facts("d", start: 4)],
                        [live("d", tab: "new name")], saved: saved)
    #expect(ids(built) == [["d"], ["c"], ["a", "b"]])
    #expect(built.map(\.name) == ["new name", "Watering", "herb bed"])
    #expect(built.last?.sessions.map(\.number) == [1, 2])
}

@Test func theKeyIsTheNameElseTheFileElseTheSession() {
    let built = threads([facts("a", "You are session herb-bed-1.", start: 3), facts("b", "Read ~/.claude/handoffs/pond.md", start: 2), facts("c", start: 1)])
    #expect(built.map(\.key) == ["herb-bed", "\(handoffs)/pond.md", "c"])
}

@Test func sameNameAndNumberTwiceKeepsBothByStartTime() {
    let built = threads([facts("late", "You are session herb-bed-2.", start: 9), facts("early", "You are session herb-bed-2.", start: 3)])
    #expect(ids(built) == [["early", "late"]])
    #expect(built.first?.sessions.map(\.number) == [2, 2])
}

@Test func aSessionOnItsOwnIsNamedByItsTabOrItsFirstLine() {
    let prompt = "\n<pasted_content id=\"c1\">\nWater the beds\nand the pond"
    #expect(threads([facts("a", prompt)], [live("a", tab: "Watering")]).first?.name == "Watering")
    #expect(threads([facts("a", prompt)]).first?.name == "Water the beds")
    #expect(threads([facts("a", prompt, title: "Beds in spring")]).first?.name == "Beds in spring")
    #expect(threads([facts("a", prompt, title: "Beds in spring")], [live("a", tab: "Watering")]).first?.name == "Watering")
}

// MARK: States

@Test func busyIsRunning() {
    #expect(state(.busy, ask) == .running)
    #expect(state(.busy, nil) == .running)
}

@Test func stoppedWithAQuestionNeedsHim() {
    #expect(state(.idle, ask) == .needsYou)
    #expect(state(.shell, ask) == .needsYou)
    // Seeing a question is not answering it.
    #expect(state(.idle, ask, seen: 5) == .needsYou)
}

@Test func stoppedWithNothingRests() {
    #expect(state(.idle, .nothing) == .resting)
    #expect(state(.shell, .nothing) == .resting)
}

@Test func stoppedWithoutTheLineRunsWhileItsOwnJobGoesOn() {
    #expect(state(.shell, nil) == .running)
}

@Test func stoppedWithoutTheLineOnlyStoppedUntilHeOpensIt() {
    #expect(state(.idle, nil) == .stopped)
    #expect(state(.idle, nil, reply: 5, seen: 4) == .stopped)
    #expect(state(.idle, nil, reply: 5, seen: 5) == .stopped)
    #expect(state(.idle, nil, reply: 5, seen: 6) == .resting)
}

@Test func stoppedWithoutAnsweringHisLastMessageOnlyStoppedUntilHeOpensIt() {
    // A dialog, a crash, or nothing at all.
    for forYou in [ask, .nothing, nil] {
        #expect(state(.idle, forYou, human: 7, reply: 5) == .stopped)
        #expect(state(.idle, forYou, human: 7, reply: 5, seen: 6) == .stopped)
        #expect(state(.idle, forYou, human: 7, reply: 5, seen: 8) == .resting)
    }
}

@Test func stoppedWithNoReplyAtAllOnlyStoppedUntilHeOpensIt() {
    let silent = Facts(sessionID: "a", cwd: "/a", firstPrompt: "Water the beds", startedAt: at(0), lastMessageAt: at(3), lastHumanAt: at(3))
    #expect(threads([silent], [live("a")]).first?.state == .stopped)
    #expect(threads([silent], [live("a")], saved: Saved(seenAt: ["a": at(4)])).first?.state == .resting)
    #expect(threads([silent], [live("a", .shell)]).first?.state == .running)
}

@Test func aSessionAtAMenuNeedsHimUntilItGoesOn() {
    for forYou in [ask, .nothing, nil] {
        #expect(state(.waiting, forYou) == .needsYou)
        #expect(state(.waiting, forYou, human: 7, reply: 5) == .needsYou)
        // Opening it does not answer the menu.
        #expect(state(.waiting, forYou, human: 7, reply: 5, seen: 9) == .needsYou)
    }
}

@Test func onlyASessionAtAMenuIsAtAMenu() {
    let built = threads([facts("a", start: 5, forYou: ask), facts("b", start: 4, forYou: ask), facts("c", start: 3)], [live("a", .waiting), live("b")])
    #expect(built.flatMap(\.sessions).map(\.isAtMenu) == [true, false, false])
}

@Test func anAnsweredQuestionIsNotOpenAnyMore() {
    #expect(facts("a", reply: 5, forYou: ask).openReply?.forYou == ask)
    #expect(facts("a", human: 7, reply: 5, forYou: ask).openReply == nil)
    // The turn after his answer stopped without a line, with a job still going.
    #expect(state(.shell, ask, human: 7, reply: 5) == .running)
}

@Test func withoutAnOpenTabItRests() {
    #expect(threads([facts("a", forYou: ask)]).first?.state == .resting)
}

@Test func anOlderSessionCountsOnlyIfHeWroteInItAfterTheNextOneStarted() {
    func older(human: Double, reply: Double, _ status: ClaudeStatus = .idle) -> SessionState? {
        threads([facts("a", "You are session herb-bed-1.", human: human, reply: reply, forYou: ask),
                 facts("b", "You are session herb-bed-2.", start: 10, forYou: .nothing)], [live("a", status), live("b")]).first?.sessions.first?.state
    }
    #expect(older(human: 5, reply: 6) == .resting)
    #expect(older(human: 5, reply: 20) == .resting)
    #expect(older(human: 10, reply: 20) == .resting)
    #expect(older(human: 15, reply: 20) == .needsYou)
    #expect(older(human: 5, reply: 6, .shell) == .resting)
    // Mid-turn is running, whatever its place.
    #expect(older(human: 5, reply: 6, .busy) == .running)
    // At a menu it can't go on without him.
    #expect(older(human: 5, reply: 6, .waiting) == .needsYou)
}

@Test func aThreadTakesTheMostUrgentStateOfItsSessions() {
    let two = [facts("a", "You are session herb-bed-1.", human: 15, reply: 20, forYou: ask), facts("b", "You are session herb-bed-2.", start: 10, forYou: .nothing)]
    #expect(threads(two, [live("a"), live("b", .busy)]).first?.state == .needsYou)
    #expect(threads(two, [live("b", .busy)]).first?.state == .running)
}

// MARK: What stays, and in which order

@Test func aThreadWithEveryTabClosedLeavesAfterSevenDays() {
    let two = [facts("a", "You are session herb-bed-1."), facts("b", "You are session herb-bed-2.", start: 10, last: 20)]
    let week = 7 * day / 60
    #expect(threads(two, now: 20 + week - 1).count == 1)
    #expect(threads(two, now: 20 + week).isEmpty)
    #expect(ids(threads(two, [live("a")], now: 20 + week)) == [["a", "b"]])
}

@Test func aDeletedSessionIsGoneUntilHeWritesInItAgain() {
    let deleted = Saved(deletedAt: ["b": at(30)])
    let one = facts("a", "You are session herb-bed-1.")
    #expect(ids(threads([one, facts("b", "You are session herb-bed-2.", start: 10, reply: 40)], saved: deleted)) == [["a"]])
    #expect(ids(threads([one, facts("b", "You are session herb-bed-2.", start: 10, human: 31)], saved: deleted)) == [["a", "b"]])
    #expect(threads([facts("b")], [live("b")], saved: deleted).isEmpty)
}

@Test func aDeletedSessionHeNeverWroteInStaysGone() {
    let silent = Facts(sessionID: "a", cwd: "/a", firstPrompt: "Water the beds", startedAt: at(0), lastMessageAt: at(50))
    #expect(threads([silent], [live("a")]).count == 1)
    #expect(threads([silent], [live("a")], saved: Saved(deletedAt: ["a": at(30)])).isEmpty)
}

@Test func equalDatesKeepOneOrder() {
    let same = [facts("a"), facts("b"), facts("c")]
    #expect(ids(threads(same)) == [["a"], ["b"], ["c"]])
    #expect(ids(threads(same.reversed())) == [["a"], ["b"], ["c"]])
    let named = ["a", "b"].map { facts($0, "You are session herb-bed-2.") }
    #expect(ids(threads(named)) == [["a", "b"]])
    #expect(ids(threads(named.reversed())) == [["a", "b"]])
}

@Test func deletingTheNewestSessionDoesNotWakeTheOneBeforeIt() {
    let built = threads([facts("a", "You are session herb-bed-1.", forYou: ask), facts("b", "You are session herb-bed-2.", start: 10)],
                        [live("a")], saved: Saved(deletedAt: ["b": at(30)]))
    #expect(built.map(\.state) == [.resting])
}

@Test func needsYouComesFirstThenStoppedThenRunningThenRestingNewestMessageFirst() {
    let built = threads([facts("rest", start: 50, forYou: .nothing), facts("run-old", start: 1), facts("run-new", start: 40),
                         facts("ask-old", start: 2, forYou: ask), facts("ask-new", start: 3, forYou: ask), facts("closed", start: 45), facts("stopped", start: 4)],
                        [live("rest"), live("stopped"), live("run-old", .busy), live("run-new", .busy), live("ask-old"), live("ask-new")])
    #expect(ids(built) == [["ask-new"], ["ask-old"], ["stopped"], ["run-new"], ["run-old"], ["rest"], ["closed"]])
}

@Test func theNumberCountsWhatWaitsForHisAnswerAndNotWhatOnlyStopped() {
    let built = threads([facts("asks", forYou: ask), facts("menu"), facts("stopped"), facts("silent", human: 7, reply: 5)],
                        [live("asks"), live("menu", .waiting), live("stopped"), live("silent")])
    #expect(needsYouCount(built) == 2)
}

@Test func theNumberCountsThreadsNotSessions() {
    let built = threads([facts("a", "You are session herb-bed-1.", human: 15, reply: 20, forYou: ask),
                         facts("b", "You are session herb-bed-2.", start: 10, forYou: ask), facts("c", forYou: ask), facts("d")],
                        [live("a"), live("b"), live("c"), live("d", .busy)])
    #expect(needsYouCount(built) == 2)
}

// MARK: Project

private func worktree(_ path: String, _ project: String) -> OrcaWorktree {
    OrcaWorktree(id: "id::\(path)", path: path, project: project, isActive: false, statusLines: [:])
}

@Test func theProjectIsTheOneOfTheNewestSession() {
    let two = [facts("a", "You are session herb-bed-1."), facts("b", "You are session herb-bed-2.", start: 10)]
    #expect(threads(two, [live("a", project: "kitchen"), live("b", project: "allotment")]).first?.project == "allotment")
    #expect(threads(two, [live("a", project: "kitchen")]).first?.project == "garden")
}

@Test(arguments: [
    ("/a/b", "outer"), ("/a/b/deep/er", "outer"), ("/a/b/inner/x", "inner"), ("/a/bc", "bc"), ("/z/lonely", "lonely"),
])
func aClosedSessionTakesTheProjectOfTheClosestWorktree(cwd: String, project: String) {
    let trees = [worktree("/a/b", "outer"), worktree("/a/b/inner", "inner")]
    #expect(threads([facts("a", cwd: cwd)], worktrees: trees).first?.project == project)
    #expect(threads([facts("a", cwd: cwd)], worktrees: trees.reversed()).first?.project == project)
}

@Test func whatT3PutsBeforeAnAgentsMessageIsNoTitle() {
    let prompt = "[T3 Code: this message came through T3 Code's tools, not from the user typing in this chat.]\n\nPick the plums"
    #expect(threads([facts("a", prompt)]).first?.name == "Pick the plums")
}

@Test func aTerminalPromptAboutT3KeepsItsFirstLine() {
    let prompt = "[T3 Code: missing sessions] Check the list"
    #expect(threads([facts("a", prompt)]).first?.name == prompt)
}
