import Foundation
import Testing
@testable import TrackerCore

/// Minutes after a fixed start.
private func at(_ minutes: Double) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + minutes * 60) }
private func ask(_ question: String = "Plant it?") -> ForYou { .ask(question: question, answers: ["Yes", "Wait"]) }

/// A session he wrote in at `human`, that answered a minute after the start.
private func facts(_ id: String = "a", human: Double = 0, reply: Double = 1, replyID: String? = nil, forYou: ForYou? = ask(), last: Double? = nil) -> Facts {
    Facts(sessionID: id, cwd: "/Users/sample/Work/garden", firstPrompt: "Water the beds", startedAt: at(0), lastMessageAt: at(last ?? max(reply, human)),
          lastHumanAt: at(human), lastHumanText: "Water the beds", lastReply: Reply(id: replyID ?? "\(id)-reply", at: at(reply), forYou: forYou))
}

private func live(_ id: String = "a", _ status: ClaudeStatus = .idle, isInSight: Bool = false) -> Live {
    Live(sessionID: id, status: status, paneKey: "pane-\(id)", terminal: "term-\(id)", worktreeID: "tree", project: "allotment",
         tabName: nil, statusLine: nil, isFront: false, isInSight: isInSight)
}

private func elsewhere(_ place: OtherApp) -> Live { Live(sessionID: "a", status: .idle, spot: .app(place), project: "allotment") }

private func threads(_ facts: [Facts], _ live: [Live]) -> [SessionThread] {
    buildThreads(facts: facts, live: live, worktrees: [], saved: Saved(), now: at(60))
}

/// Session `a` in one look: at work, or with its last reply on screen.
private func busy() -> [SessionThread] { threads([facts()], [live("a", .busy)]) }
private func idle(_ one: Facts = facts()) -> [SessionThread] { threads([one], [live()]) }
private func menu() -> [SessionThread] { threads([facts(forYou: nil)], [live("a", .waiting)]) }

@Test func nothingIsNewAtTheFirstLookOrAfterAGreyRow() {
    var questions = NewQuestions()
    #expect(questions.look(at: idle()) == [])
    #expect(questions.look(at: idle()) == [])
    questions.forget()
    #expect(questions.look(at: idle()) == [])
    // Also another question than before the row went grey.
    questions.forget()
    #expect(questions.look(at: idle(facts(reply: 5, replyID: "later", forYou: ask("Water it?")))) == [])
    // The words from before stay old, also when the session was at work in the first look after it.
    questions = NewQuestions()
    #expect(questions.look(at: idle()) == [])
    questions.forget()
    #expect(questions.look(at: busy()) == [])
    #expect(questions.look(at: idle()) == [])
}

@Test func aQuestionIsNewOnce() {
    var questions = NewQuestions()
    #expect(questions.look(at: busy()) == [])
    #expect(questions.look(at: idle()) == ["a"])
    #expect(questions.look(at: idle()) == [])
}

@Test func aSessionThatOpensWithItsQuestionIsNotNew() {
    var questions = NewQuestions()
    #expect(questions.look(at: threads([facts()], [])) == [])
    #expect(questions.look(at: idle()) == [])
}

@Test func theSameWordsAfterABackgroundJobAreNotNew() {
    var questions = NewQuestions()
    #expect(questions.look(at: idle()) == [])
    #expect(questions.look(at: busy()) == [])
    #expect(questions.look(at: idle(facts(reply: 5, replyID: "later"))) == [])
}

@Test func theSameWordsAfterAMessageOfHisAreNew() {
    var questions = NewQuestions()
    #expect(questions.look(at: idle()) == [])
    #expect(questions.look(at: busy()) == [])
    #expect(questions.look(at: idle(facts(human: 3, reply: 5, replyID: "later"))) == ["a"])
}

@Test func anotherQuestionRightBehindTheFirstIsNew() {
    var questions = NewQuestions()
    #expect(questions.look(at: idle()) == [])
    #expect(questions.look(at: idle(facts(reply: 5, replyID: "later", forYou: ask("Water it?")))) == ["a"])
}

@Test func everyMenuIsNew() {
    var questions = NewQuestions()
    #expect(questions.look(at: busy()) == [])
    #expect(questions.look(at: menu()) == ["a"])
    #expect(questions.look(at: busy()) == [])
    #expect(questions.look(at: menu()) == ["a"])
    #expect(questions.look(at: menu()) == [])
}

@Test func theOneThatWaitsLongestComesFirst() {
    var questions = NewQuestions()
    // A menu has waited since the last message, not since the reply before it.
    let all = [facts("a", reply: 5), facts("b", reply: 3), facts("c", forYou: nil, last: 4)]
    #expect(questions.look(at: threads(all, [live("a", .busy), live("b", .busy), live("c", .busy)])) == [])
    #expect(questions.look(at: threads(all, [live("a"), live("b"), live("c", .waiting)])) == ["b", "c", "a"])
}

@Test(arguments: [nil, ForYou.nothing]) func aSessionThatOnlyStoppedIsNotNew(forYou: ForYou?) {
    var questions = NewQuestions()
    #expect(questions.look(at: busy()) == [])
    #expect(questions.look(at: idle(facts(forYou: forYou))) == [])
}

@Test(arguments: ["codex", "opencode", "gemini"]) func aQuestionOfAnotherAgentsSessionIsNews(id: String) {
    var card = facts("\(id):a")
    card.agent = agent(id)
    var questions = NewQuestions()
    #expect(questions.look(at: threads([card], [live("\(id):a", .busy)])) == [])
    #expect(questions.look(at: threads([card], [live("\(id):a")])) == ["\(id):a"])
}

@Test func inSightInOrcaIsTheOpenTabWithOrcaInFront() {
    func seen(isInSight: Bool, isOrcaInSight: Bool) -> Set<String> {
        inSight(threads([facts()], [live(isInSight: isInSight)]), front: FrontApp(app: URL(filePath: "/Applications/Orca.app"), isOrcaInSight: isOrcaInSight))
    }
    #expect(seen(isInSight: true, isOrcaInSight: true) == ["a"])
    #expect(seen(isInSight: false, isOrcaInSight: true) == [])
    #expect(seen(isInSight: true, isOrcaInSight: false) == [])
}

@Test func inSightInT3IsTheThreadHeLookedAtSinceItAsked() {
    let replied = at(1)
    func seen(_ seenAt: Date?, isT3: Bool = true) -> Set<String> {
        let place = OtherApp(app: nil, link: URL(string: "t3code://threads/env/plums"), seenAt: seenAt)
        return inSight(threads([facts()], [elsewhere(place)]), front: FrontApp(app: nil, isT3: isT3))
    }
    #expect(seen(replied.addingTimeInterval(0.01)) == ["a"])
    #expect(seen(replied.addingTimeInterval(-0.01)) == [])
    #expect(seen(nil) == [])
    #expect(seen(replied.addingTimeInterval(0.01), isT3: false) == [])
}

/// No turn ends at a menu, so T3 doesn't write then that he looks at it.
@Test func inSightInT3AtAMenuIsTheThreadHeOpenedLast() {
    func menuInT3(_ id: String, seenAt: Double?) -> Live {
        let place = OtherApp(app: nil, link: URL(string: "t3code://threads/env/\(id)"), seenAt: seenAt.map(at))
        return Live(sessionID: id, status: .waiting, spot: .app(place), project: "allotment")
    }
    let both = [facts("a", forYou: nil, last: 10), facts("b", forYou: nil, last: 10)]
    let shown = threads(both, [menuInT3("a", seenAt: 3), menuInT3("b", seenAt: 2)])
    #expect(inSight(shown, front: FrontApp(app: nil, isT3: true)) == ["a"])
    #expect(inSight(shown, front: FrontApp(app: nil)) == [])
    let unseen = threads(both, [menuInT3("a", seenAt: nil), menuInT3("b", seenAt: nil)])
    #expect(inSight(unseen, front: FrontApp(app: nil, isT3: true)) == [])
}

@Test func inSightElsewhereIsItsAppInFront() {
    func seen(in app: String?, front: String?) -> Set<String> {
        inSight(threads([facts()], [elsewhere(OtherApp(app: app.map { URL(filePath: $0, directoryHint: .isDirectory) }))]),
                front: FrontApp(app: front.map { URL(filePath: $0, directoryHint: .notDirectory) }))
    }
    #expect(seen(in: "/Applications/Warp.app", front: "/Applications/Warp.app") == ["a"])
    #expect(seen(in: "/Applications/Warp.app", front: "/Applications/Zed.app") == [])
    #expect(seen(in: nil, front: "/Applications/Zed.app") == [])
    #expect(seen(in: nil, front: nil) == [])
}

@Test func aGameIsKnownByItsCategoryOrTheAppAroundIt() {
    let categories = ["/Applications/League of Legends.app": "public.app-category.games", "/Applications/Notes.app": "public.app-category.productivity",
                      "/Applications/Jigsaw.app": "public.app-category.puzzle-games"]
    func game(_ path: String) -> Bool { isGame(URL(filePath: path)) { categories[$0.path] } }
    #expect(game("/Applications/League of Legends.app"))
    #expect(game("/Applications/League of Legends.app/Contents/LoL/League of Legends.app"))
    #expect(game("/Applications/Jigsaw.app"))
    #expect(!game("/Applications/Notes.app"))
    #expect(!game("/Applications/Spade.app"))
}

// None of these ever gets to "/".
@Test(arguments: ["file:tool", "file:", "file:../tool"]) func aPathWithoutAnAppEnds(_ path: String) throws {
    #expect(!isGame(try #require(URL(string: path))) { _ in "public.app-category.games" })
}
