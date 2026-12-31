import Foundation
import Testing
@testable import TrackerCore

private let noon = Date(timeIntervalSince1970: 1_772_452_800)
private func text(_ second: Double) -> String { noon.addingTimeInterval(second).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

/// Codex's folder, with lines in the shape Codex 0.180 gives them.
private struct Desk {
    let home = FileManager.default.temporaryDirectory.appending(path: "tracker codex \(UUID().uuidString)")
    let files: CodexFiles

    init() throws {
        files = CodexFiles(home: home)
        try FileManager.default.createDirectory(at: home.appending(path: "sessions/2026/03/02"), withIntermediateDirectories: true)
    }

    func file(_ name: String, time: String = "2026-03-02T12-00-00") -> URL { home.appending(path: "sessions/2026/03/02/rollout-\(time)-\(name).jsonl") }

    /// Adds the lines to the file, which counts as changed at the second given.
    func write(_ lines: [String], to file: URL, changed second: Double = 0, end: String = "\n") throws {
        let before = (try? Data(contentsOf: file)) ?? Data()
        try (before + Data((lines.joined(separator: "\n") + end).utf8)).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: noon.addingTimeInterval(second)], ofItemAtPath: file.path)
    }

    func look(loaded: Set<String> = [], at second: Double = 60) throws -> [String: CodexFiles.Session] {
        try files.sessions(loaded: loaded, now: noon.addingTimeInterval(second)).sessions
    }
}

private func line(_ type: String, _ second: Double, _ payload: [String: Any]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: ["timestamp": text(second), "ordinal": 1, "type": type, "payload": payload]), as: UTF8.self)
}
private func start(originator: String = "codex-tui", source: Any = "cli", cwd: String = "/garden") throws -> String {
    try line("session_meta", 1, ["timestamp": text(0), "cwd": cwd, "originator": originator, "source": source, "base_instructions": String(repeating: "Water. ", count: 20_000)])
}
private func begin(_ turn: String, _ second: Double) throws -> String { try line("event_msg", second, ["type": "task_started", "turn_id": turn]) }
private func end(_ turn: String, _ second: Double, _ reply: String?) throws -> String {
    try line("event_msg", second, ["type": "task_complete", "turn_id": turn, "last_agent_message": reply ?? NSNull()])
}
private func interrupt(_ turn: String, _ second: Double) throws -> String { try line("event_msg", second, ["type": "turn_aborted", "turn_id": turn, "reason": "interrupted"]) }
private func his(_ second: Double, _ texts: String...) throws -> String {
    let content = [["type": "local_image", "path": "/garden/rose.png"]] + texts.map { ["type": "text", "text": $0] }
    return try line("event_msg", second, ["type": "item_completed", "item": ["type": "UserMessage", "content": content]])
}
private func says(_ second: Double, _ text: String, _ more: [String: Any] = [:]) throws -> String {
    let item: [String: Any] = ["type": "AgentMessage", "phase": "final_answer", "content": [["type": "Text", "text": text]]]
    return try line("event_msg", second, ["type": "item_completed", "item": item.merging(more) { $1 }])
}
private let picture = ["type": "input_image", "image_url": "data:image/png;base64,AAAA"]

@Test func aWholeTurnGivesEverythingTheCardNeeds() throws {
    let desk = try Desk()
    try desk.write([start(), begin("t1", 2), his(3, "Prune the roses", "all of them"), says(4, "Fetching shears.", ["phase": "commentary"]),
                    end("t1", 9, "Done.\n\nFor you: Prune the figs too? (yes / no)")], to: desk.file("rose"), changed: 9)
    let session = try #require(try desk.look()["rose"])
    let facts = session.facts
    #expect(facts.sessionID == "codex:rose")
    #expect(facts.agent == Agent(id: "codex", name: "Codex"))
    #expect(facts.cwd == "/garden")
    #expect(facts.startedAt == noon)
    #expect(facts.firstPrompt == "Prune the roses\nall of them")
    #expect(facts.lastHumanText == "Prune the roses\nall of them")
    #expect(facts.lastHumanAt == noon.addingTimeInterval(3))
    #expect(facts.lastTypedAt == noon.addingTimeInterval(3))
    #expect(facts.turnStartedAt == noon.addingTimeInterval(2))
    #expect(facts.lastMessageAt == noon.addingTimeInterval(9))
    #expect(facts.lastReply == Reply(id: "t1", at: noon.addingTimeInterval(9), forYou: .ask(question: "Prune the figs too?", answers: ["yes", "no"])))
    #expect(!session.isTurnOpen)
    #expect(!session.isAmbiguous)
    #expect(session.changedAt == noon.addingTimeInterval(9))
}

@Test func aTurnIsOpenUntilItsOwnEnd() throws {
    let desk = try Desk(), file = desk.file("rose")
    try desk.write([start(), begin("t1", 2), his(3, "Dig")], to: file, changed: 3)
    #expect(try desk.look()["rose"]?.isTurnOpen == true)

    // The second begins before the first one's end is written.
    try desk.write([begin("t2", 5), his(6, "Sow"), end("t1", 7, "For you: Dig deeper? (yes / no)")], to: file, changed: 7)
    let both = try #require(try desk.look()["rose"])
    #expect(both.isTurnOpen)
    #expect(both.facts.turnStartedAt == noon.addingTimeInterval(5))
    #expect(both.facts.lastReply == nil)

    try desk.write([interrupt("t2", 8)], to: file, changed: 8)
    let stopped = try #require(try desk.look()["rose"])
    #expect(!stopped.isTurnOpen)
    #expect(stopped.facts.lastTypedAt == noon.addingTimeInterval(8))
    #expect(stopped.facts.lastReply == nil)
}

@Test func aLateInterruptionLeavesTheNewTurnAlone() throws {
    let desk = try Desk()
    try desk.write([start(), his(1, "Dig"), begin("t1", 2), begin("t2", 3), his(4, "Sow"), interrupt("t1", 5)], to: desk.file("rose"))
    let session = try #require(try desk.look()["rose"])
    #expect(session.isTurnOpen)
    #expect(session.facts.lastTypedAt == noon.addingTimeInterval(4))
}

@Test func aTurnWithoutLastWordsClearsTheReplyBefore() throws {
    let desk = try Desk()
    let first = try [start(), his(1, "Dig"), end("t1", 3, "Dug.")]
    try desk.write(first, to: desk.file("mint"))
    #expect(try desk.look()["mint"]?.facts.lastReply?.id == "t1")
    for (name, last) in try [("rose", end("t2", 5, nil)), ("fern", interrupt("t2", 5)), ("fig", end("t2", 5, " "))] {
        try desk.write(first + [begin("t2", 4), last], to: desk.file(name))
        let session = try #require(try desk.look()[name])
        #expect(session.facts.lastReply == nil)
        #expect(!session.isTurnOpen)
    }
}

@Test func aQuestionInTheMiddleIsNoReplyAndHisAnswerToItIsRead() throws {
    let desk = try Desk()
    let answer = #"[{"question":"Which bed?","answer":"The one by the wall","questionItemId":"q"}]"#
    try desk.write([start(), begin("t1", 2), his(3, "Plant beans"), says(4, "For you: Which bed? (wall / gate)", ["delivery": "async"]),
                    his(5, "<send_user_message_question_reply>\n\(answer)\n</send_user_message_question_reply>\n")], to: desk.file("rose"))
    let session = try #require(try desk.look()["rose"])
    #expect(session.isTurnOpen)
    #expect(session.facts.lastReply == nil)
    #expect(session.facts.lastHumanText == "The one by the wall")
    #expect(session.facts.firstPrompt == "Plant beans")
}

@Test func whatCodexAddsItselfIsNotHis() throws {
    let desk = try Desk()
    let added = try line("response_item", 2, ["type": "message", "role": "user", "content": [["type": "input_text", "text": "# AGENTS.md"], picture]])
    try desk.write([start(), added, begin("t1", 3)], to: desk.file("rose"))
    #expect(try desk.look().isEmpty)
    try desk.write([his(4, "Weed")], to: desk.file("rose"), changed: 4)
    let facts = try #require(try desk.look()["rose"]).facts
    #expect(facts.firstPrompt == "Weed")
    // Nothing from before his first message is lost.
    #expect(facts.pictures.count == 1)
    #expect(facts.turnStartedAt == noon.addingTimeInterval(3))
}

@Test func onlySessionsInHisTerminalsCount() throws {
    let desk = try Desk()
    let rest = try [begin("t1", 2), his(3, "Dig")]
    try desk.write([start(source: "vscode")] + rest, to: desk.file("daemon"))
    try desk.write([start(source: ["subagent": "review"])] + rest, to: desk.file("review"))
    try desk.write([start(originator: "codex_exec", source: "exec")] + rest, to: desk.file("exec"))
    try desk.write([start(originator: "Codex Desktop", source: "vscode")] + rest, to: desk.file("desktop"))
    try desk.write([start(originator: "T3 Code", source: "vscode")] + rest, to: desk.file("t3"))
    try desk.write(["{}"] + rest, to: desk.file("strange"))
    let all = try desk.files.sessions(loaded: ["exec", "review"], now: noon)
    #expect(all.sessions.keys.sorted() == ["daemon"])
    #expect(all.known == ["daemon", "review", "exec", "desktop", "t3", "strange"])
}

@Test func ofTwoFilesTheOneWithTheLaterNameCounts() throws {
    let desk = try Desk()
    let old = desk.file("rose"), new = desk.file("rose_fern", time: "2026-03-02T12-30-00")
    try desk.write([start(), his(3, "Dig")], to: old, changed: 3)
    #expect(try desk.look()["rose"]?.isAmbiguous == false)
    try desk.write([start(), his(1800, "Dig deeper")], to: new, changed: 1800)
    try desk.write([begin("t9", 1900)], to: old, changed: 1900)
    let all = try desk.files.sessions(loaded: [], now: noon.addingTimeInterval(2000))
    let session = try #require(all.sessions["rose"])
    #expect(session.facts.firstPrompt == "Dig deeper")
    #expect(!session.isTurnOpen)
    #expect(session.isAmbiguous)
    #expect(all.known == ["rose"])
}

@Test func onlyWhatGrewIsRead() throws {
    let desk = try Desk(), file = desk.file("rose")
    try desk.write([start(), his(3, "Dig"), begin("t1", 4)], to: file, changed: 4)
    let first = try #require(try desk.look()["rose"])

    // The same length and stamp: nothing is read. Then the old part is no longer what it was, and only the new part shows.
    let old = try Data(contentsOf: file)
    try Data(String(decoding: old, as: UTF8.self).replacing("Dig", with: "Mow").utf8).write(to: file)
    try desk.write([], to: file, changed: 4, end: "")
    #expect(try desk.look()["rose"] == first)
    try desk.write([end("t1", 6, "Dug.")], to: file, changed: 6)
    let second = try #require(try desk.look()["rose"])
    #expect(second.facts.firstPrompt == "Dig")
    #expect(second.facts.lastReply?.id == "t1")

    // Another file under the same name is read from its start.
    try FileManager.default.removeItem(at: file)
    try desk.write([start(), his(8, "Sow")], to: file, changed: 8)
    #expect(try desk.look()["rose"]?.facts.firstPrompt == "Sow")
}

@Test func halfALineWaitsForItsRest() throws {
    let desk = try Desk(), file = desk.file("rose")
    let first = try start(), message = try his(3, "Dig")
    try desk.write([String(first.prefix(100))], to: file, changed: 1, end: "")
    #expect(try desk.look().isEmpty)
    try desk.write([String(first.dropFirst(100)), String(message.prefix(80))], to: file, changed: 2, end: "")
    #expect(try desk.look().isEmpty)
    try desk.write([String(message.dropFirst(80))], to: file, changed: 3)
    #expect(try desk.look()["rose"]?.facts.firstPrompt == "Dig")
}

@Test func theLastNameInCodexsListIsTheTitle() throws {
    let desk = try Desk(), list = desk.home.appending(path: "session_index.jsonl")
    try desk.write([start(), his(3, "Dig")], to: desk.file("rose"))
    #expect(try #require(try desk.look()["rose"]).facts.title == nil)
    try desk.write([#"{"id":"rose","thread_name":"Beds"}"#, #"{"id":"fern","thread_name":"Pots"}"#], to: list, changed: 1)
    #expect(try desk.look()["rose"]?.facts.title == "Beds")
    try desk.write([#"{"id":"rose","thread_name":"Borders"}"#, "{"], to: list, changed: 2)
    #expect(try desk.look()["rose"]?.facts.title == "Borders")
}

@Test func anOldSessionShowsOnlyWhileAProcessHasIt() throws {
    let desk = try Desk()
    try desk.write([start(), his(3, "Dig")], to: desk.file("rose"), changed: -9 * 24 * 3600)
    try desk.write([start(), his(3, "Mow")], to: desk.file("fern"), changed: -7 * 24 * 3600)
    #expect(try desk.look().keys.sorted() == ["fern"])
    #expect(try desk.look(loaded: ["rose"]).keys.sorted() == ["fern", "rose"])
    #expect(try desk.files.sessions(loaded: [], now: noon).known == ["fern", "rose"])
}

@Test func aPackedFileIsOnlyKnown() throws {
    let desk = try Desk(), file = desk.file("rose")
    try desk.write([start(), his(3, "Dig")], to: file)
    try desk.write(["packed"], to: file.appendingPathExtension("zst"))
    // While Codex packs it, both are there.
    #expect(try desk.look()["rose"]?.isAmbiguous == false)
    try FileManager.default.removeItem(at: file)
    let all = try desk.files.sessions(loaded: ["rose"], now: noon)
    #expect(all.sessions.isEmpty)
    #expect(all.known == ["rose"])
}

@Test func picturesAreCountedInTheirLine() throws {
    let desk = try Desk(), file = desk.file("rose")
    let lines = try [start(), his(3, "Look"),
                     line("response_item", 3, ["type": "message", "role": "user", "content": [["type": "input_text", "text": "Look"], picture]]),
                     line("response_item", 4, ["type": "custom_tool_call_output", "output": [picture, ["type": "input_image", "image_url": "https://garden.test/a.png"], picture]]),
                     line("response_item", 5, ["type": "function_call_output", "output": #"plain "input_image" text"#])]
    try desk.write(lines, to: file)
    let starts = lines.indices.map { index in UInt64(lines[..<index].reduce(0) { $0 + $1.utf8.count + 1 }) }
    #expect(try desk.look()["rose"]?.facts.pictures.map(\.lineOffset) == [starts[2], starts[3], starts[3]])
    #expect(try desk.look()["rose"]?.facts.pictures.map(\.index) == [0, 0, 1])
}

@Test func withoutCodexThereIsNothing() throws {
    let all = try CodexFiles(home: URL(filePath: "/nowhere/.codex")).sessions(loaded: ["rose"], now: noon)
    #expect(all.sessions.isEmpty)
    #expect(all.known.isEmpty)
}

#if !os(Windows)
@Test func aFileThatCantBeReadStaysAsItWasAndHidesNoOther() throws {
    let desk = try Desk(), file = desk.file("rose"), new = desk.file("moss")
    try desk.write([start(), his(3, "Dig")], to: file, changed: 3)
    _ = try desk.look()
    try desk.write([his(5, "Mow")], to: file, changed: 5)
    try desk.write([start(), his(3, "Rake")], to: new, changed: 3)
    try desk.write([start(), his(3, "Sow")], to: desk.file("fern"), changed: 3)
    for one in [file, new] { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: one.path) }
    let found = try desk.look()
    #expect(found.mapValues(\.facts.lastHumanText) == ["rose": "Dig", "fern": "Sow"])
    #expect(found["rose"]?.isOutdated == true && found["fern"]?.isOutdated == false)
    for one in [file, new] { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: one.path) }
    let again = try desk.look()
    #expect(again.mapValues(\.facts.lastHumanText) == ["rose": "Mow", "fern": "Sow", "moss": "Rake"])
    #expect(again.values.allSatisfy { !$0.isOutdated })
}

#endif

@Test func anUnrelatedNativeIDCannotClaimARollout() throws {
    let desk = try Desk()
    let header = try line("session_meta", 1, ["id": "pond", "cwd": "/garden", "originator": "codex-tui", "source": "cli"])
    try desk.write([header, his(2, "Water")], to: desk.file("rose"))
    try desk.write([header, his(2, "Water")], to: desk.file("pond"))
    #expect(try desk.look().keys.sorted() == ["pond"])
}
