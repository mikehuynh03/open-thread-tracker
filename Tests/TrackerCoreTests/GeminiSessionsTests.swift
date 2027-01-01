#if !os(Windows)
import Foundation
import Testing
@testable import TrackerCore

private let noon = Date(timeIntervalSince1970: 1_772_452_800)
private func text(_ second: Double) -> String { noon.addingTimeInterval(second).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
private func id(_ letter: Character) -> String { String(repeating: letter, count: 8) + "-0000-4000-8000-000000000000" }
private typealias Object = [String: Any]

/// A home with Gemini's files, in the shape 0.38.2 gives them. Nothing of it stays behind.
private final class Desk {
    let home = FileManager.default.temporaryDirectory.appending(path: "tracker gemini \(UUID().uuidString)")
    let gemini: GeminiSessions
    private var logs: [String: [Object]] = [:]

    init() throws {
        gemini = GeminiSessions(home: home)
        try project("garden")
    }
    deinit { try? FileManager.default.removeItem(at: home) }

    func folder(_ name: String = "garden") -> URL { home.appending(path: ".gemini/tmp/\(name)") }

    func project(_ name: String, root: String? = nil) throws {
        try FileManager.default.createDirectory(at: folder(name).appending(path: "chats"), withIntermediateDirectories: true)
        try Data((root ?? "/\(name)").utf8).write(to: folder(name).appending(path: ".project_root"))
    }

    func file(_ letter: Character, in name: String = "garden", from second: Double = 0, as type: String = "json") -> URL {
        let minute = text(second).prefix(16).replacing(":", with: "-")
        return folder(name).appending(path: "chats/session-\(minute)-\(id(letter).prefix(8)).\(type)")
    }

    func session(_ letter: Character, in name: String = "garden", from second: Double = 0, kind: String = "main", summary: String? = nil, changed: Double? = nil,
                 _ messages: Object...) throws {
        var all: Object = ["sessionId": id(letter), "projectHash": "h", "startTime": text(second), "lastUpdated": text(second), "kind": kind, "messages": messages]
        all["summary"] = summary
        try write(JSONSerialization.data(withJSONObject: all, options: .prettyPrinted), to: file(letter, in: name, from: second), changed: changed ?? second)
    }

    func write(_ data: Data, to file: URL, changed second: Double) throws {
        try data.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: noon.addingTimeInterval(second)], ofItemAtPath: file.path)
    }

    /// What was typed in one process.
    func typed(_ run: Character, in name: String = "garden", _ entries: (Double, String)...) throws {
        logs[name, default: []] += entries.enumerated().map { ["sessionId": id(run), "messageId": $0, "type": "user", "message": $1.1, "timestamp": text($1.0)] }
        try JSONSerialization.data(withJSONObject: logs[name]!).write(to: folder(name).appending(path: "logs.json"))
    }

    func look(_ terminals: AgentProcess..., at second: Double = 600) throws -> [String: GeminiSessions.Found] {
        let found = try gemini.read(terminals: terminals, now: noon.addingTimeInterval(second))
        #expect(Set(found.map(\.facts.sessionID)).count == found.count)
        return Dictionary(uniqueKeysWithValues: found.map { (String($0.facts.sessionID.dropFirst(7).prefix(1)), $0) })
    }
}

private func terminal(_ pid: Int32, from second: Double, in folder: String? = "/garden", home: String? = nil, _ arguments: String...) -> AgentProcess {
    AgentProcess(pid: pid, agent: Agent(id: "gemini", name: "Gemini CLI"), arguments: ["/opt/bin/node", "--max-old-space-size=9", "/opt/bin/gemini"] + arguments, folder: folder,
                 process: ClaudeProcess(environment: home.map { ["GEMINI_CLI_HOME": $0] } ?? [:], tty: "ttys001", isForeground: true, startedAt: noon.addingTimeInterval(second)))
}
private func his(_ second: Double, _ words: String, shown: String? = nil) -> Object {
    var one: Object = ["id": "u\(second)", "timestamp": text(second), "type": "user", "content": [["text": words]]]
    one["displayContent"] = shown.map { [["text": $0]] }
    return one
}
private func says(_ second: Double, _ words: String, tools: String...) -> Object {
    var one: Object = ["id": "g\(second)", "timestamp": text(second), "type": "gemini", "content": words, "thoughts": [Any](), "tokens": ["total": 10]]
    if !tools.isEmpty { one["toolCalls"] = tools.map { ["id": "t", "name": "run_shell_command", "status": $0] } }
    return one
}
private func note(_ second: Double, _ type: String, _ words: String) -> Object { ["id": "n\(second)", "timestamp": text(second), "type": type, "content": words] }

// MARK: Arguments

@Test(arguments: [[], ["hello"], ["-i", "mcp"], ["-i", "-p"], ["--model", "mcp"], ["-r"], ["--resume", id("a")], ["-y", "fix", "mcp"], ["--acp=false"], ["-o", "json"], ["--", "-p"], ["-m=pro"]])
func theseGeminisHaveSomebodyInFront(_ arguments: [String]) { #expect(GeminiSessions.isInteractive(arguments)) }

@Test(arguments: [["-p", "hi"], ["--prompt=hi"], ["-yp", "hi"], ["-phi"], ["-m", "pro", "-p", "hi"], ["--acp"], ["--experimental-acp"], ["--experimentalAcp"], ["mcp", "list"], ["-d", "extensions"],
                  ["--list-sessions"], ["--delete-session", "2"], ["-l"], ["--version"], ["-h"]])
func theseGeminisHaveNobodyInFront(_ arguments: [String]) { #expect(!GeminiSessions.isInteractive(arguments)) }

@Test func onlyAWholeIDCanBeResumed() {
    #expect(GeminiSessions.isValidID("634b1210-4131-4ed9-b264-589b46aa7a60"))
    for one in ["", "5", "latest", "634b1210", "634b1210-4131-4ed9-b264-589b46aa7a60 ", "-34b1210-4131-4ed9-b264-589b46aa7a60", "../b1210-4131-4ed9-b264-589b46aa7a60"] {
        #expect(!GeminiSessions.isValidID(one))
    }
}

@Test func whatWasResumedIsRead() {
    #expect(GeminiArguments(["-r"]).resume == .latest)
    #expect(GeminiArguments(["--resume", "latest", "-y"]).resume == .latest)
    #expect(GeminiArguments(["-y", "--resume=\(id("a"))"]).resume == .id(id("a")))
    #expect(GeminiArguments(["-r", "3"]).resume == .unclear)
    #expect(GeminiArguments(["--session-file", "x.json"]).resume == .unclear)
    #expect(GeminiArguments(["-i", "--resume"]).resume == nil)
    #expect(GeminiArguments.own(of: ["/x/node", "--max-old-space-size=1", "/x/gemini", "-r"]) == ["-r"])
    #expect(GeminiArguments.own(of: ["gemini", "-r"]) == ["-r"])
}

// MARK: The files

@Test func aWholeTurnOfGeminiGivesEverythingTheCardNeeds() throws {
    let desk = try Desk()
    try desk.session("a", from: 3, summary: "Prune the garden", his(4, "Prune @roses\nRed ones.", shown: "Prune @roses"), says(6, "", tools: "success"), says(9, "Done.\n\nFor you: Prune the figs too? (yes / no)"))
    try desk.typed("a", (4, "Prune @roses"))
    let found = try #require(try desk.look(terminal(1, from: 0))["a"])
    #expect(found.pid == 1)
    #expect(found.status == .idle)
    #expect(found.facts.sessionID == "gemini:" + id("a"))
    #expect(found.facts.agent == Agent(id: "gemini", name: "Gemini CLI"))
    #expect(found.facts.cwd == "/garden")
    #expect(found.facts.title == "Prune the garden")
    #expect(found.facts.firstPrompt == "Prune @roses")
    #expect(found.facts.startedAt == noon.addingTimeInterval(3))
    #expect(found.facts.lastHumanAt == noon.addingTimeInterval(4))
    #expect(found.facts.lastMessageAt == noon.addingTimeInterval(9))
    #expect(found.facts.openReply?.forYou == .ask(question: "Prune the figs too?", answers: ["yes", "no"]))
}

@Test func theStatusIsOnlyToldWhenTheFileTells() throws {
    let cases: [(ClaudeStatus?, [Object])] = [
        (.busy, []),
        (.idle, [says(6, "Done.\n\nFor you: nothing")]),
        // The same as before a tool that runs or waits for his word.
        (nil, [says(6, "I will run a command.")]),
        (nil, [says(6, "")]),
        (.busy, [says(6, "I will run a command.", tools: "success")]),
        (.busy, [says(6, "", tools: "success", "cancelled")]),
        (.idle, [says(6, "", tools: "cancelled")]),
        (.idle, [note(6, "info", "Request cancelled.")]),
        (.idle, [says(5, ""), note(6, "info", "Request cancelled."), says(6, "", tools: "cancelled")]),
        (.idle, [note(6, "error", "[API Error: bad]"), note(6, "info", "This request failed.")]),
        (nil, [note(6, "warning", "Something else.")]),
        (.busy, [note(6, "info", "Request cancelled."), his(7, "Go on")]),
    ]
    for (status, messages) in cases {
        let data = try JSONSerialization.data(withJSONObject: ["sessionId": id("a"), "startTime": text(0), "messages": [his(4, "Prune")] + messages])
        let transcript = try #require(GeminiTranscript(json: data))
        #expect(transcript.status(since: noon) == status, "\(messages)")
        // Resumed later, it waits for him whatever was going on when it ended.
        #expect(transcript.status(since: noon.addingTimeInterval(60)) == .idle)
    }
}

@Test func helpersHeadlessRunsAndEmptySessionsGetNoCard() throws {
    let desk = try Desk()
    try desk.session("a", kind: "subagent", his(1, "Dig"))
    try desk.session("b", his(1, "From a script"))
    try desk.session("c", note(1, "info", "Hello"))
    try desk.session("d", his(1, "/help"))
    try desk.session("e", his(100, "Mine"))
    let helper = desk.folder().appending(path: "chats/\(id("e"))")
    try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: desk.file("e"), to: helper.appending(path: "session-2026-03-02T12-00-ffffffff.json"))
    try desk.typed("a", (1, "Dig"))
    try desk.typed("c", (1, "Hello"))
    try desk.typed("d", (1, "/help"))
    try desk.typed("e", (100, "Mine"))
    #expect(try Set(desk.look().keys) == ["e"])
}

@Test func theLinesOfANewerGeminiAreReadAsTheyCome() throws {
    let desk = try Desk()
    let file = desk.file("a", as: "jsonl")
    func line(_ one: Object) throws -> Data { try JSONSerialization.data(withJSONObject: one) + Data([0x0A]) }
    var all = try line(["sessionId": id("a"), "projectHash": "h", "startTime": text(3), "kind": "main"]) + line(his(4, "Prune")) + line(["$set": ["lastUpdated": text(4)]])
    try desk.write(all, to: file, changed: 4)
    try desk.typed("a", (4, "Prune"))
    let one = terminal(1, from: 0)
    #expect(try desk.look(one)["a"]?.status == .busy)

    // The rest of a line that isn't whole comes later.
    let next = try line(says(6, "Dig")) + line(says(6, "Dig", tools: "success")) + line(says(8, "Oops")) + line(["$rewindTo": "g8.0"]) + line(says(9, "Done.\n\nFor you: Water? (yes / no)"))
    try desk.write(all + next.dropLast(20), to: file, changed: 5)
    #expect(try desk.look(one)["a"]?.status == .busy)
    all += next
    try desk.write(all, to: file, changed: 9)
    let found = try #require(try desk.look(one)["a"])
    #expect(found.status == .idle)
    #expect(found.facts.openReply?.forYou == .ask(question: "Water?", answers: ["yes", "no"]))

    try desk.write(all + line(["$patch": ["removeIds": ["g9.0"]]]) + line(["$set": ["summary": "Roses"]]), to: file, changed: 10)
    #expect(try desk.look(one)["a"]?.facts.title == "Roses")
    #expect(try desk.look(one)["a"]?.status == .busy)
}

@Test func aSessionThatIsJustBeingWrittenIsNeverCalledClosed() throws {
    let desk = try Desk()
    try desk.session("a", from: 3, his(4, "Prune"), says(5, "For you: nothing"))
    try desk.session("b", from: 300, his(301, "Dig"), says(302, "For you: nothing"))
    try desk.typed("a", (4, "Prune"))
    try desk.typed("b", (301, "Dig"))
    let one = terminal(1, from: 0)
    #expect(try desk.look(one)["b"]?.facts.firstPrompt == "Dig")
    try desk.write(Data("{\"sessionId\"".utf8), to: desk.file("a", from: 3), changed: 599)
    let found = try desk.look(one)
    #expect(found["a"]?.pid == 1)
    #expect(found["a"]?.status == .some(nil))
    #expect(found["b"] == nil)
    #expect(try desk.look()["a"] == nil)
    // A file that stays broken doesn't hide the others for ever.
    #expect(try Set(desk.look(at: 700).keys) == ["b"])
}

@Test func nothingIsWrittenAndNothingIsNeeded() throws {
    let empty = FileManager.default.temporaryDirectory.appending(path: "tracker gemini \(UUID().uuidString)")
    #expect(try GeminiSessions(home: empty).read(terminals: [terminal(1, from: 0)], now: noon).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: empty.path))

    let desk = try Desk()
    try desk.session("a", from: 3, his(4, "Prune"))
    try desk.typed("a", (4, "Prune"))
    func all() throws -> [String: Data?] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: desk.home.path)
        return Dictionary(uniqueKeysWithValues: paths.map { ($0, FileManager.default.contents(atPath: desk.home.appending(path: $0).path)) })
    }
    let before = try all()
    _ = try desk.look(terminal(1, from: 0))
    #expect(try all() == before)
}

// MARK: Which one is where

@Test func twoTerminalsInOneFolderEachGetTheirOwn() throws {
    let desk = try Desk()
    try desk.session("a", from: 3, his(4, "One"))
    try desk.session("b", from: 203, his(210, "Two"))
    try desk.typed("a", (4, "One"))
    try desk.typed("b", (210, "Two"))
    let found = try desk.look(terminal(1, from: 0), terminal(2, from: 200))
    #expect(found["a"]?.pid == 1)
    #expect(found["b"]?.pid == 2)
}

@Test func twoThatBeganTogetherAreLeftOut() throws {
    let desk = try Desk()
    try desk.session("a", from: 3, his(4, "One"))
    try desk.session("b", from: 5, his(6, "Two"))
    try desk.typed("a", (4, "One"))
    try desk.typed("b", (6, "Two"))
    #expect(try desk.look(terminal(1, from: 0), terminal(2, from: 2)).isEmpty)
}

@Test func theFirstOfTwoIsKnownWhenItsSessionIsOlderThanTheSecondTerminal() throws {
    let desk = try Desk()
    try desk.session("a", from: 3, his(4, "One"))
    try desk.session("b", from: 23, his(26, "Two"))
    try desk.typed("a", (4, "One"))
    try desk.typed("b", (26, "Two"))
    let found = try desk.look(terminal(1, from: 0), terminal(2, from: 20))
    #expect(found["a"]?.pid == 1)
    #expect(found["b"]?.pid == 2)
}

@Test func afterAClearTheNextSessionIsTheOneInTheTerminal() throws {
    let desk = try Desk()
    let one = terminal(1, from: 0)
    try desk.session("a", from: 3, his(4, "One"))
    try desk.typed("a", (4, "One"), (100, "/clear"))
    // Until he writes, nothing says where he is.
    #expect(try desk.look(one).isEmpty)
    try desk.session("b", from: 101, his(120, "Two"))
    try desk.typed("a", (120, "Two"), (130, "/help"))
    let found = try desk.look(one)
    #expect(found["b"]?.pid == 1)
    #expect(found["a"]?.facts.firstPrompt == "One")
    #expect(found["a"]?.pid == nil)
}

@Test func aResumedSessionIsFoundByWhatWasTyped() throws {
    let desk = try Desk()
    try desk.session("a", from: -5000, his(-4990, "One"), says(-4980, "Well"))
    try desk.session("b", from: -4000, his(-3990, "Two"), says(-3980, "Well"))
    try desk.typed("a", (-4990, "One"))
    try desk.typed("b", (-3990, "Two"))

    let byID = try desk.look(terminal(1, from: 0, "--resume", id("a")))
    #expect(byID["a"]?.pid == 1)
    #expect(byID["a"]?.status == .idle)
    #expect(byID["b"]?.facts.firstPrompt == "Two")
    #expect(byID["b"]?.pid == nil)
    #expect(try desk.look(terminal(1, from: 0, "-r"))["b"]?.pid == 1)
    #expect(try desk.look(terminal(1, from: 0, "-r", "1")).isEmpty)

    // In the browser of sessions he goes on to the other one. The process keeps its number in the log.
    try desk.session("b", from: -4000, changed: 60, his(-3990, "Two"), says(-3980, "Well"), his(60, "More"))
    try desk.typed("c", (50, "/resume"), (60, "More"))
    #expect(try desk.look(terminal(1, from: 0, "--resume", id("a"))).isEmpty)
}

@Test func aResumedSessionGoesOnInTheOtherOneHePicked() throws {
    let desk = try Desk()
    try desk.session("a", from: -5000, changed: 40, his(-4990, "One"), his(40, "Again"))
    try desk.session("b", from: -4000, changed: 60, his(-3990, "Two"), his(60, "More"))
    try desk.typed("a", (-4990, "One"))
    try desk.typed("b", (-3990, "Two"))
    try desk.typed("c", (40, "Again"), (50, "/resume"), (60, "More"))
    let found = try desk.look(terminal(1, from: 0, "--resume", id("a")))
    #expect(found["b"]?.pid == 1)
    #expect(found["b"]?.status == .busy)
    #expect(found["a"]?.facts.firstPrompt == "One")
    #expect(found["a"]?.pid == nil)
}

@Test func aSessionOpenTwiceHasNoPlaceAndIsNotClosed() throws {
    let desk = try Desk()
    try desk.session("a", from: -5000, his(-4990, "One"))
    try desk.typed("a", (-4990, "One"))
    #expect(try desk.look()["a"]?.facts.firstPrompt == "One")
    #expect(try desk.look(terminal(1, from: 0, "-r", id("a")), terminal(2, from: 100, "-r", id("a"))).isEmpty)
}

@Test func aNewTerminalHidesNothingAndTakesNothing() throws {
    let desk = try Desk()
    try desk.session("a", from: -5000, his(-4990, "One"))
    try desk.typed("a", (-4990, "One"))
    let before = try desk.look(terminal(1, from: 0))
    #expect(before["a"]?.facts.firstPrompt == "One")
    #expect(before["a"]?.pid == nil)
    // Another terminal came later and is gone again.
    try desk.session("b", from: 303, his(304, "Two"))
    try desk.typed("b", (304, "Two"))
    #expect(try desk.look(terminal(1, from: 0)).allSatisfy { $0.value.pid == nil })
}

@Test func aTerminalWhosePlaceIsUnknownKeepsAllFromBeingClosed() throws {
    let desk = try Desk()
    try desk.session("a", his(1, "One"))
    try desk.typed("a", (1, "One"))
    #expect(try desk.look(terminal(1, from: 500, in: nil)).isEmpty)
    // One in another project, or with its data elsewhere, has nothing to do with it.
    #expect(try desk.look(terminal(1, from: 500, in: "/orchard", "-r", "1"))["a"] != nil)
    #expect(try desk.look(terminal(1, from: 0, home: "/elsewhere"))["a"]?.facts.firstPrompt == "One")
    #expect(try desk.look(terminal(1, from: 0, home: "/elsewhere"))["a"]?.pid == nil)
    #expect(try desk.look(terminal(1, from: 0, home: desk.home.path))["a"]?.pid == 1)
}

@Test func onlyRecentSessionsWithOneKnownFolderAreClosed() throws {
    let desk = try Desk()
    let day = 24 * 3600.0
    try desk.session("a", from: -9 * day, his(-9 * day, "Old"))
    try desk.typed("a", (-9 * day, "Old"))
    #expect(try desk.look().isEmpty)
    #expect(try desk.look(terminal(1, from: 0, "-r", id("a")))["a"]?.pid == 1)
    #expect(try desk.look(terminal(1, from: 0, "-r"))["a"]?.pid == 1)

    try desk.project("orchard")
    for name in ["garden", "orchard"] {
        try desk.session("b", in: name, his(1, "Twice"))
        try desk.typed("b", in: name, (1, "Twice"))
    }
    #expect(try desk.look().isEmpty)
    try desk.project("legacy")
    try FileManager.default.removeItem(at: desk.folder("legacy").appending(path: ".project_root"))
    try desk.session("c", in: "legacy", his(1, "Nowhere"))
    try desk.typed("c", in: "legacy", (1, "Nowhere"))
    #expect(try desk.look().isEmpty)
}

@Test func aChangedGeminiRootInvalidatesAnOldResumeFolder() throws {
    let desk = try Desk()
    try desk.session("a", his(1, "Basil"))
    try desk.typed("a", (1, "Basil"))
    #expect(try desk.look()["a"]?.facts.cwd == "/garden")
    try desk.project("garden", root: "/updated/garden")
    #expect(try desk.look()["a"]?.facts.cwd == "/updated/garden")
    try FileManager.default.removeItem(at: desk.folder().appending(path: ".project_root"))
    #expect(try desk.look().isEmpty)
}

@Test func anUnreadableGeminiLogIsRetriedWithTheSameStamp() throws {
    let desk = try Desk()
    try desk.session("a", his(1, "Basil"))
    try desk.typed("a", (1, "Basil"))
    let file = desk.folder().appending(path: "logs.json")
    let correct = try Data(contentsOf: file)
    try desk.write(Data(repeating: 32, count: correct.count), to: file, changed: 0)
    #expect(try desk.look().isEmpty)
    try desk.write(correct, to: file, changed: 0)
    #expect(try desk.look()["a"]?.facts.firstPrompt == "Basil")
}

@Test func aSymlinkedProjectDoesNotMakeALiveSessionLookClosed() throws {
    let desk = try Desk(), folder = desk.home.appending(path: "real"), link = desk.home.appending(path: "shortcut")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
    try desk.project("garden", root: link.path)
    try desk.session("a", his(2, "Basil"))
    try desk.typed("a", (2, "Basil"))
    // A process reports its real folder, and on a Mac the one for temporary files lies behind a link itself.
    let real = try #require(realPath(folder.path))
    #expect(try desk.look(terminal(1, from: 0, in: real))["a"]?.pid == 1)
}

#endif
