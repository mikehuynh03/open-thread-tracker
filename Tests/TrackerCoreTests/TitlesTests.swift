import Foundation
import Testing
@testable import TrackerCore

private struct One {
    var id: String
    /// "name-N", said in its first message, or only by its tab.
    var said: String?
    var tab: String?
    var title: String?
    var line: String?
    var prompt = "Read \(handoff)"
    var wrote: [String] = []
}
private let handoff = "\(homeFolder)/.claude/handoffs/pond.md"

/// The thread these make together, oldest first.
private func thread(_ ones: [One], project: String = "claude") throws -> PageState.Thread {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let facts = ones.enumerated().map { index, one in
        let at = start.addingTimeInterval(Double(index) * 60)
        return Facts(sessionID: one.id, cwd: "/", firstPrompt: one.said.map { "You are session \($0)." } ?? one.prompt, startedAt: at, lastMessageAt: at,
                     lastHumanAt: at, lastHumanText: "Said last in \(one.id)", handoffsWritten: one.wrote, title: one.title)
    }
    let live = ones.map {
        Live(sessionID: $0.id, status: .idle, paneKey: $0.id, terminal: $0.id, worktreeID: "w", project: project, tabName: $0.tab, statusLine: nil, isFront: false)
    }
    let saved = Saved(statusLine: Dictionary(uniqueKeysWithValues: ones.compactMap { one in one.line.map { (one.id, $0) } }))
    let state = pageState(threads: buildThreads(facts: facts, live: live, worktrees: [], saved: saved, now: start), worktrees: [], saved: saved, pictures: [:],
                          now: start)
    #expect(state.threads.count == 1)
    return try #require(state.threads.first)
}

private func title(_ titles: String?..., name: String, project: String = "claude") throws -> String {
    try thread(titles.enumerated().map { One(id: "s\($0)", said: "\(name)-\($0 + 1)", title: $1) }, project: project).title
}

@Test func theNewestTitleThatSaysSomethingWins() throws {
    #expect(try title("Prune raspberry canes", "Fruit-garden-2 plan handoff", name: "fruit-garden") == "Prune raspberry canes")
    #expect(try title("Pond depth and lining", "Prune raspberry canes", name: "fruit-garden") == "Prune raspberry canes")
    #expect(try title("Pond depth and lining", nil, "Ok", name: "herb-bed") == "Pond depth and lining")
}

@Test func onlyTheNewestThreeAreAsked() throws {
    #expect(try title("Pond depth and lining", "Ok", "Ok", name: "herb-bed") == "Pond depth and lining")
    #expect(try title("Pond depth and lining", "Ok", "Ok", "Ok", name: "herb-bed") == "Herb bed")
}

@Test(arguments: [
    ("irrigation-audit", "water-butt", "Irrigation audit step 3", "Irrigation audit"),
    ("greenhouse-first-run", "greenhouse-vents", "Greenhouse first-run handoff fix", "Greenhouse first run"),
    ("herb-bed", "claude", "compost-test", "Herb bed"),
    ("herb-bed", "claude", "Ok", "Herb bed"),
    ("herb-bed", "claude", "Almost done?", "Herb bed"),
    ("herb-bed", "claude", "Pond V2 of the bed", "Herb bed"),
    ("mulch-fixes", "plum-api", "Mulch fixes handoff for plum-api", "Mulch fixes"),
    ("fern-mockups", "guide", "Fern Meadow website mockups", "Fern Meadow website mockups"),
])
func aTitleNeedsTwoNewWords(name: String, project: String, given: String, shown: String) throws {
    #expect(try title(given, name: name, project: project) == shown)
}

@Test func theOneThatOnlyWroteTheHandoffDoesNotNameTheThread() throws {
    let writer = One(id: "a", title: "Pond depth and lining", prompt: "Plan it", wrote: [handoff])
    let made = try thread([writer, One(id: "b", title: "Pond-2 plan handoff", prompt: "You are session pond-2. Read \(handoff)")])
    #expect(made.sessions.map(\.id) == ["a", "b"])
    #expect(made.title == "Pond")
}

@Test func theTabNumbersASessionToo() throws {
    #expect(try thread([One(id: "a", tab: "pond-1 plan", title: "Depth and lining", prompt: "Plan it"), One(id: "b", tab: "pond-2", title: "Ok", prompt: "Go")]).title == "Depth and lining")
}

@Test func withoutNumbersOnlyTheNewestIsAsked() throws {
    #expect(try thread([One(id: "a", title: "Depth and lining"), One(id: "b", title: "Ok")]).title == "Pond")
    #expect(try thread([One(id: "a", title: "Ok"), One(id: "b", title: "Depth and lining")]).title == "Depth and lining")
}

@Test func aThreadWithoutAGoodTitleKeepsItsName() throws {
    #expect(try thread([One(id: "a", title: "apple-trees", prompt: "Go")]).title == "Apple trees")
    #expect(try thread([One(id: "a", title: "water-butt fix", prompt: "Go")]).title == "Water-butt fix")
}

@Test func theLineSaysWhereItStopped() throws {
    func line(_ line: String?, title: String?) throws -> String? {
        try thread([One(id: "a", said: "herb-bed-1", line: "Older"), One(id: "b", said: "herb-bed-2", title: title, line: line)]).sessions.last?.line
    }
    #expect(try line("Soil ordered", title: "Pond depth and lining") == "Soil ordered")
    for none in [nil, "", "1 shell still running", "12 shells still running"] {
        #expect(try line(none, title: "Pond depth and lining") == "herb bed")
        #expect(try line(none, title: "Herb-bed-2 plan") == nil, "it would only say the title again")
    }
    #expect(try line("2 shells still running in the shed", title: nil) == "2 shells still running in the shed")
}

@Test func eachPhotoSaysWhatItsSessionWasAbout() throws {
    let made = try thread([One(id: "a", said: "herb-bed-1", title: "Pond depth and lining", line: "Lining picked"), One(id: "b", said: "herb-bed-2", title: "Ok", line: "1 shell still running"),
                           One(id: "c", said: "herb-bed-3", title: "Seeds for the spring", line: "Seeds ordered")])
    #expect(made.sessions.map(\.title) == ["Pond depth and lining", "Seeds for the spring", "Seeds for the spring"])
    #expect(made.sessions.map(\.line) == ["Lining picked", "Said last in b", "Seeds ordered"])
    let newest = try thread([One(id: "a", said: "herb-bed-1", title: "Pond depth and lining"), One(id: "b", said: "herb-bed-2", title: "Ok")])
    #expect(newest.sessions[1].title == newest.title && newest.sessions[1].line == "herb bed")
}
