import Foundation
import Testing
@testable import TrackerCore

private let utc = { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!; return calendar }()
private func date(_ text: String) -> Date { try! Date("\(text):00Z", strategy: .iso8601) }
private let now = date("2026-03-10T09:00")
private let ask = ForYou.ask(question: "Plant <b>it</b>?", answers: ["Plant it", "Wait"])

private func facts(_ id: String, prompt: String = "Water the beds", at: Date = date("2026-03-10T08:00"), human: Date? = nil, text: String? = "Go on",
                   forYou: ForYou? = nil, cwd: String = "/", title: String? = nil, pages: [String] = []) -> Facts {
    Facts(sessionID: id, cwd: cwd, firstPrompt: prompt, startedAt: at, lastMessageAt: at, lastHumanAt: human ?? at.addingTimeInterval(-60), lastHumanText: text,
          lastReply: Reply(id: "\(id)-reply", at: at, forYou: forYou), title: title, pages: pages)
}

private func live(_ id: String, _ status: ClaudeStatus = .idle, front: Bool = false) -> Live {
    Live(sessionID: id, status: status, paneKey: "pane-\(id)", terminal: "term-\(id)", worktreeID: "tree", project: "allotment", tabName: nil,
         statusLine: nil, isFront: front)
}

private func page(_ facts: [Facts], _ live: [Live] = [], saved: Saved = Saved(), pictures: [String: String] = [:],
                  appIcons: [String: String] = [:], worktree: String = "/", projects: [PageState.Project] = [], here: String? = nil, openPages: Set<String> = []) -> PageState {
    let threads = buildThreads(facts: facts, live: live, worktrees: [], saved: saved, now: now)
    let worktrees = [OrcaWorktree(id: "tree", path: worktree, project: "allotment", isActive: true, statusLines: [:])]
    return pageState(threads: threads, worktrees: worktrees, saved: saved, pictures: pictures, appIcons: appIcons, projects: projects, here: here, openPages: openPages, now: now, calendar: utc)
}

private func only(_ facts: Facts, _ live: Live? = nil, saved: Saved = Saved()) throws -> PageState.Session {
    try #require(page([facts], live.map { [$0] } ?? [], saved: saved).threads.first?.sessions.first)
}

@Test func anOpenSessionHasTheNameAndIconOfItsApp() throws {
    func row(_ place: OtherApp, icons: [String: String]) -> PageState.Session {
        page([facts("a")], [Live(sessionID: "a", status: .busy, spot: .app(place), project: "allotment")], appIcons: icons).threads[0].sessions[0]
    }
    let inZed = OtherApp(app: URL(filePath: zed))
    let withIcon = row(inZed, icons: ["a": "0a1b.png"])
    #expect(withIcon.app == "Zed")
    #expect(withIcon.appIcon == "tracker://p/0a1b.png")
    let withoutIcon = row(inZed, icons: [:])
    #expect(withoutIcon.app == "Zed" && withoutIcon.appIcon == nil)
    #expect(row(OtherApp(app: nil), icons: ["a": "0a1b.png"]).appIcon == nil)
    let inOrca = page([facts("a")], [live("a")], appIcons: ["a": "0a1b.png"]).threads[0].sessions[0]
    #expect(inOrca.app == nil && inOrca.appIcon == "tracker://p/0a1b.png", "the page names Orca itself")
    let closed = page([facts("a")], [], appIcons: ["a": "0a1b.png"]).threads[0].sessions[0]
    #expect(closed.app == nil && closed.appIcon == nil)
}

@Test func onlyAnActionablePaneAllowsTerminalActions() throws {
    let question = facts("a", forYou: ask)
    let editor = Live(sessionID: "a", status: .idle, spot: .app(OtherApp(app: nil)), project: "allotment")
    #expect(try only(question).canUsePane == false)
    #expect(try only(question, editor).canUsePane == false)
    #expect(try only(question, live("a")).canUsePane == true)
    #expect(try only(question, live("a", .busy)).working)
}

@Test func thePageGetsTheAgreedJSON() throws {
    let state = page([facts("a", prompt: "You are session herb-bed-15.", forYou: ask, pages: ["/g/.lavish/beds.html"])], [live("a", front: true)],
                     saved: Saved(statusLine: ["a": "Bed is dug"]), pictures: ["a": "ab12.jpg"],
                     projects: [.init(name: "allotment", colour: "#123", ink: "#def", tile: "#456", letter: "A", icon: "tracker://p/f.svg")], here: "allotment",
                     openPages: ["/g/.lavish/beds.html"])
    let expected = """
    {"here":"allotment","projects":[{"name":"allotment","colour":"#123","ink":"#def","tile":"#456","letter":"A","icon":"tracker://p/f.svg"}],
     "threads":[{"key":"herb-bed","project":"allotment","title":"Herb bed","state":"needsYou","sessions":[
     {"id":"a","agent":"Claude","state":"needsYou","open":true,"canUsePane":true,"canReopen":true,"atMenu":false,"working":false,"reply":"a-reply","since":1773129600,"picture":"tracker://p/ab12.jpg","title":"Herb bed","line":"Bed is dug","day":"today","page":"beds",
      "ask":{"question":"Plant <b>it</b>?","answers":["Plant it","Wait"]}}]}]}
    """
    let made = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? NSDictionary
    #expect(try made == JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSDictionary)
}

@Test func thePageKeepsThreadOrder() {
    let state = page([facts("a", forYou: ask), facts("b", forYou: ask), facts("c", forYou: .nothing), facts("d")], [live("a"), live("b"), live("c"), live("d")])
    #expect(state.threads.map(\.state) == ["needsYou", "needsYou", "stopped", "resting"])
}

@Test func anAnsweredQuestionIsGone() throws {
    #expect(try only(facts("a", human: date("2026-03-10T08:30"), forYou: ask), live("a")).ask == nil)
}

@Test func onlyAnOpenSessionThatHasStoppedCanAsk() throws {
    #expect(try only(facts("a", forYou: ask)).ask == nil)
    #expect(try only(facts("a", forYou: ask), live("a", .busy)).ask == nil)
    #expect(try only(facts("a", forYou: ask), live("a", .shell)).ask != nil)
}

@Test func aReplyIdentifiesWhatHeCanAnswer() throws {
    #expect(try only(facts("a"), live("a")).reply == "a-reply")
    #expect(try only(facts("a", human: date("2026-03-10T08:30")), live("a")).reply == "", "he has written since")
}

@Test func anOlderSessionHeMovedOnFromAsksNothingAnyMore() throws {
    let state = page([facts("a", prompt: "You are session pond-1.", at: date("2026-03-10T05:10"), human: date("2026-03-10T05:00"), forYou: ask),
                      facts("b", prompt: "You are session pond-2.", forYou: .nothing)], [live("a"), live("b")])
    let old = try #require(state.threads.first?.sessions.first)
    #expect(old.state == "resting")
    #expect(old.ask == nil)
}

@Test func aSessionAtAMenuHasNoQuestion() throws {
    let session = try only(facts("a", forYou: ask), live("a", .waiting))
    #expect(session.atMenu)
    #expect(session.ask == nil)
    #expect(session.state == "needsYou")
}

@Test func whatADeleteWouldStopDoesNotFollowFromItsColour() throws {
    let done = facts("a", forYou: .nothing), asks = facts("a", forYou: ask)
    #expect(try only(done, live("a", .shell)).working && only(asks, live("a", .shell)).working)
    #expect(try only(asks, live("a", .waiting)).working && only(done, live("a", .busy)).working)
    #expect(try !only(asks, live("a")).working && !only(done).working)
}

@Test func sinceSaysHowLongItWaitsOrWorks() throws {
    func since(_ forYou: ForYou?, _ status: ClaudeStatus?) throws -> Double? {
        var made = facts("a", forYou: forYou)
        made.lastMessageAt = date("2026-03-10T08:10")
        made.turnStartedAt = date("2026-03-10T07:30")
        return try only(made, status.map { live("a", $0) }).since
    }
    #expect(try since(ask, .idle) == date("2026-03-10T08:00").timeIntervalSince1970, "the question")
    #expect(try since(ask, .waiting) == date("2026-03-10T08:10").timeIntervalSince1970, "the menu")
    #expect(try since(ask, .busy) == date("2026-03-10T07:30").timeIntervalSince1970, "the turn")
    #expect(try since(.nothing, .idle) == nil, "resting")
    #expect(try since(nil, .idle) == nil, "stopped")
    #expect(try since(ask, nil) == nil, "closed")
}

@Test func anOlderPhotoWithoutAStatusLineShowsHisLastMessage() throws {
    func line(_ text: String?) throws -> String? {
        try #require(page([facts("a", prompt: "You are session pond-1.", at: date("2026-03-10T07:00"), text: text), facts("b", prompt: "You are session pond-2.")]).threads.first?.sessions.first).line
    }
    #expect(try line("\n Go on with the pond\nand the shed") == " Go on with the pond")
    #expect(try line(String(repeating: "x", count: 300))?.count == 80)
    #expect(try line(nil) == nil)
}

@Test func daysReadAsHeWouldSayThem() throws {
    #expect(try only(facts("a", at: date("2026-03-10T00:05"))).day == "today")
    #expect(try only(facts("a", at: date("2026-03-09T23:55"))).day == "yesterday")
    #expect(try only(facts("a", at: date("2026-03-08T23:55"))).day == "Mar 8")
}

@Test func aClosedSessionCanReopenOnlyWhileItsFolderExists() throws {
    let existing = try only(facts("a", cwd: middle))
    #expect(existing.canReopen)
    #expect(existing.problem == nil)
    let missing = try only(facts("a", cwd: "/gone/for/good"))
    #expect(!missing.canReopen)
    #expect(missing.problem == "Its folder is gone")
    #expect(try !only(facts("a", cwd: aFile)).canReopen)
    #expect(try only(facts("a", cwd: "/gone/for/good"), live("a")).canReopen)
    #expect(page([facts("a", cwd: middle)], worktree: String(middle.dropLast())).threads[0].sessions[0].canReopen)
    let homeless = page([facts("a", cwd: middle)], saved: Saved(worktree: ["a": "tree"]), worktree: String(middle.dropLast())).threads[0].sessions[0]
    #expect(!homeless.canReopen)
    #expect(homeless.problem == "Orca has no workspace for it")
}

@Test func withoutASessionItsThreadHasTheStateOfTheRest() {
    let state = page([facts("a", prompt: "You are session pond-1.", forYou: ask), facts("b", prompt: "You are session pond-2.", at: date("2026-03-10T06:00")), facts("c", at: date("2026-03-10T07:00"), forYou: ask)],
                     [live("a"), live("b", .busy), live("c")])
    #expect(state.threads.map(\.key) == ["pond", "c"])
    let rest = state.without(["a"])
    #expect(rest.threads.map(\.key) == ["c", "pond"], "the most urgent first, as always")
    #expect(rest.threads.map(\.state) == ["needsYou", "running"])
    #expect(rest.threads[1].sessions.map(\.id) == ["b"])
    #expect(state.without(["c"]).threads == [state.threads[0]])
    #expect(state.without([]) == state)
}

@Test func withoutASessionOneThatOnlyStoppedStaysBeforeOneThatRuns() {
    let state = page([facts("a", forYou: ask), facts("b"), facts("c")], [live("a"), live("b"), live("c", .busy)])
    #expect(state.without(["a"]).threads.map(\.state) == ["stopped", "running"])
}

@Test func withoutItsNewestSessionAThreadIsCalledByTheOneBefore() {
    let state = page([facts("a", prompt: "You are session pond-1.", at: date("2026-03-10T06:00"), title: "Depth and lining"), facts("b", prompt: "You are session pond-2.", title: "Seeds for spring")],
                     saved: Saved(statusLine: ["a": "Lining picked", "b": "Seeds ordered"]))
    #expect(state.threads.map(\.title) == ["Seeds for spring"])
    let rest = state.without(["b"]).threads
    #expect(rest.map(\.title) == ["Depth and lining"] && rest.compactMap { $0.sessions.last?.line } == ["Lining picked"])
    let older = state.without(["a"]).threads
    #expect(older.map(\.title) == ["Seeds for spring"] && older.compactMap { $0.sessions.last?.line } == ["Seeds ordered"])
}

@Test func aSessionHasItsLatestPageThatIsStillOpen() throws {
    func page(_ open: Set<String>) throws -> String? {
        try #require(TrackerCoreTests.page([facts("a", pages: ["/g/old.html", "/g/beds.html", "/g/pond.html"])], [live("a")], openPages: open).threads.first?.sessions.first).page
    }
    #expect(try page(["/g/old.html", "/g/beds.html", "/g/other.html"]) == "beds")
    #expect(try page(["/g/other.html"]) == nil)
}

@Test func aSessionWithoutAPageHasTheOneOfTheNewestOtherInItsThread() {
    let sessions = page([facts("a", prompt: "You are session pond-1.", at: date("2026-03-10T05:00"), pages: ["/g/a.html"]),
                         facts("b", prompt: "You are session pond-2.", at: date("2026-03-10T06:00"), pages: ["/g/b.html"]),
                         facts("c", prompt: "You are session pond-3.", at: date("2026-03-10T07:00"), pages: ["/g/ended.html"]),
                         facts("d", at: date("2026-03-10T08:00"))], [live("c"), live("d")], openPages: ["/g/a.html", "/g/b.html"]).threads.flatMap(\.sessions)
    #expect(Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.page) }) == ["a": "a", "b": "b", "c": "b", "d": nil])
}

// MARK: What tracker:// may serve

private let web = URL(filePath: "/app/Web"), copies = URL(filePath: "/data/pictures")
private func served(_ url: String) -> String? { URL(string: url).flatMap { servedFile(for: $0, web: web, pictures: copies) }?.path }

@Test func onlyThePageAndThePicturesAreServed() {
    #expect(served("tracker://app/row.html") == "/app/Web/row.html")
    #expect(served("tracker://app/row.js") == "/app/Web/row.js")
    #expect(served("tracker://p/ab12.jpg") == "/data/pictures/ab12.jpg")
}

@Test(arguments: ["tracker://p/../state.json", "tracker://p/..%2Fstate.json", "tracker://p/%2E%2E/state.json", "tracker://p/..", "tracker://p/%2e%2e%2fa.jpg",
                  "tracker://p//etc/hosts", "tracker://p/%2Fetc%2Fhosts", "tracker://p/a/b.jpg", "tracker://p/", "tracker://p", "tracker://p/.hidden", "tracker://p/a%00.jpg",
                  "tracker://other/row.html", "tracker:///row.html", "file://app/row.html", "https://app/row.html", "tracker://app/../pictures/a.jpg"])
func noPathClimbsOut(url: String) {
    #expect(served(url) == nil)
}
