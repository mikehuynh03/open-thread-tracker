import Foundation
import Testing
@testable import TrackerCore

func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: Bundle.module.resourceURL!.appending(path: "Fixtures/\(name)"))
}

/// Puts a transcript where Claude would: `<projects>/<folder name made from the cwd>/<session id>.jsonl`.
private func transcript(_ data: Data, folder: String = "-Users-sample-Work-garden") throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)/\(folder)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appending(path: "11111111-aaaa-4bbb-8ccc-000000000001.jsonl")
    try data.write(to: file)
    return file
}

private func date(_ time: String) -> Date {
    try! Date("2026-03-02T\(time)Z", strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
}

private func line(_ type: String, _ time: String, _ content: Any, _ more: [String: Any] = [:], message: [String: Any] = [:]) -> String {
    var row: [String: Any] = ["type": type, "uuid": time, "timestamp": "2026-03-02T\(time)Z", "entrypoint": "cli",
                              "cwd": "/Users/sample/Work/garden", "message": ["content": content].merging(message) { $1 }]
    row.merge(more) { $1 }
    return String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self) + "\n"
}
private func human(_ time: String, _ content: Any) -> String { line("user", time, content, ["origin": ["kind": "human"]]) }
private func says(_ time: String, _ text: String) -> String { line("assistant", time, [["type": "text", "text": text]]) }
private func runs(_ time: String, _ tool: String, _ input: [String: Any]) -> String {
    line("assistant", time, [["type": "tool_use", "name": tool, "input": input]])
}
private func facts(_ lines: String...) throws -> Facts? {
    try readFacts(transcript(Data(lines.joined().utf8)), after: nil, from: 0).facts
}

@Test func factsOfAWholeSession() throws {
    let data = try fixture("session.jsonl")
    let file = try transcript(data)
    let (read, offset, _) = try readFacts(file, after: nil, from: 0)
    let facts = try #require(read)
    #expect(offset == UInt64(data.count))
    #expect(facts.sessionID == "11111111-aaaa-4bbb-8ccc-000000000001")
    #expect(facts.cwd == "/Users/sample/Work/garden")
    #expect(facts.firstPrompt.hasPrefix("You are session herb-bed-2 build."))
    #expect(facts.startedAt == date("09:00:00.000"))
    #expect(facts.title == "herb bed")
    #expect(facts.lastReply == Reply(id: "a05", at: date("09:04:00.000"), forYou: .ask(question: "Plant the basil?", answers: ["Plant it", "Wait"]), messageID: "msg_a05"))
    #expect(facts.lastHumanAt == date("09:03:00.000"))
    #expect(facts.lastHumanText == "Like this café bed")
    #expect(facts.handoffsWritten == ["/Users/sample/.claude/handoffs/herb-bed/herb-bed-3.md"])
}

@Test func lastMessageIsAMessageTimeNotTheFileDate() throws {
    let file = try transcript(fixture("session.jsonl"))
    try FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
    // Not 09:05:01 (Claude's own "No response requested.") and not 09:06 (isMeta).
    #expect(try readFacts(file, after: nil, from: 0).facts?.lastMessageAt == date("09:05:00.000"))
}

@Test func picturesPointAtTheirLineAndPlace() throws {
    let data = try fixture("session.jsonl")
    let file = try transcript(data)
    let pictures = try #require(try readFacts(file, after: nil, from: 0).facts?.pictures)
    #expect(pictures.map(\.index) == [0, 1, 0])
    #expect(pictures[0].lineOffset == pictures[1].lineOffset)
    for (picture, id) in zip(pictures, ["u04", "u04", "u06"]) {
        #expect(picture.file == file)
        let rest = data.dropFirst(Int(picture.lineOffset))
        let row = try JSONSerialization.jsonObject(with: rest.prefix { $0 != 10 }) as? [String: Any]
        #expect(row?["uuid"] as? String == id)
    }
}

@Test func automationsAndSessionsHeNeverTypedInGiveNothing() throws {
    let data = try fixture("automation.jsonl")
    let bot = try readFacts(transcript(data), after: nil, from: 0)
    #expect(bot.facts == nil)
    #expect(bot.offset == UInt64(data.count))
    #expect(try facts(line("user", "09:00:00.000", "hello", ["origin": ["kind": "human"], "entrypoint": "sdk-cli"])) == nil)
    #expect(try facts(line("user", "09:00:00.000", "hello"), says("09:00:01.000", "Hi")) == nil)
    #expect(try facts(line("user", "09:00:00.000", "hello", ["origin": ["kind": "peer"]])) == nil)
}

/// T3 Code names no sender. What he typed there is marked as coming from its program, and so is what one of its agents sent.
private func t3(_ type: String, _ time: String, _ content: Any, _ more: [String: Any] = [:]) -> String {
    line(type, time, content, ["entrypoint": "t3-code"].merging(more) { $1 })
}

@Test func aThreadInT3IsReadLikeASession() throws {
    let queued: [String: Any] = ["type": "queued_command", "prompt": "And the figs", "commandMode": "prompt", "timestamp": "2026-03-02T09:02:00.000Z"]
    let news: [String: Any] = ["type": "queued_command", "prompt": "<task-notification>", "commandMode": "task-notification"]
    let read = try #require(try facts(
        t3("user", "09:00:00.000", "Pick the plums", ["promptSource": "sdk"]),
        t3("user", "09:01:00.000", [["type": "tool_result", "content": "ok"]]),
        t3("attachment", "09:03:00.000", "", ["attachment": queued]),
        t3("attachment", "09:04:00.000", "", ["attachment": news]),
        t3("user", "09:05:00.000", "<task-notification>", ["promptSource": "system", "origin": ["kind": "task-notification"]]),
        t3("assistant", "09:06:00.000", [["type": "text", "text": "Picked.\n\nFor you: Cook them? (Cook / Wait)"]]),
        t3("user", "09:07:00.000", "[Request interrupted by user]")))
    #expect(read.isInT3)
    #expect(read.firstPrompt == "Pick the plums")
    #expect(read.lastHumanAt == date("09:02:00.000"))
    #expect(read.lastHumanText == "And the figs")
    #expect(read.lastReply?.forYou == .ask(question: "Cook them?", answers: ["Cook", "Wait"]))
}

@Test func onlyT3sOwnMessagesCountWithoutASender() throws {
    #expect(try facts(t3("user", "09:00:00.000", "hello")) == nil)
    #expect(try facts(line("user", "09:00:00.000", "hello", ["promptSource": "sdk"])) == nil)
    #expect(try facts(line("user", "09:00:00.000", "hello", ["promptSource": "sdk", "entrypoint": "sdk-cli"])) == nil)
}

@Test func aThreadResumedInATerminalIsNoLongerInT3() throws {
    let first = t3("user", "09:00:00.000", "Pick the plums", ["promptSource": "sdk"])
    #expect(try facts(first, human("09:01:00.000", "And the figs"))?.isInT3 == false)
    #expect(try facts(human("08:00:00.000", "Dig"), first)?.isInT3 == true)
}

@Test func aNoteFromT3DoesNotTakeOverATerminalSession() throws {
    let prompt = human("09:00:00.000", "Dig")
    let note = t3("user", "09:01:00.000", "Reminder", ["isMeta": true])
    let file = try transcript(Data(prompt.utf8))
    let first = try readFacts(file, after: nil, from: 0)
    try Data((prompt + note).utf8).write(to: file)
    #expect(try readFacts(file, after: first.facts, from: first.offset).facts == first.facts)
    #expect(try readFacts(file, after: nil, from: 0).facts == first.facts)
}

@Test func aTurnMovingBetweenT3AndATerminalReadsTheSameInPieces() throws {
    let queued: [String: Any] = ["type": "queued_command", "commandMode": "prompt", "prompt": "And the figs"]
    let lines = [human("09:00:00.000", "Dig"), t3("user", "09:01:00.000", "Pick", ["promptSource": "sdk"]),
                 t3("attachment", "09:02:00.000", "", ["attachment": queued]), human("09:03:00.000", "Cook")]
    let file = try transcript(Data())
    var read = try readFacts(file, after: nil, from: 0)
    for (index, line) in lines.enumerated() {
        try Data(lines.prefix(index + 1).joined().utf8).write(to: file)
        read = try readFacts(file, after: read.facts, from: read.offset)
        #expect(read.facts == (try readFacts(file, after: nil, from: 0)).facts, "\(line)")
        #expect(read.facts?.isInT3 == (index == 1 || index == 2))
    }
}

@Test func subagentTranscriptIsNotASession() throws {
    #expect(try facts(line("user", "09:00:00.000", "hello", ["origin": ["kind": "human"], "isSidechain": true])) == nil)
}

@Test func lastHumanIgnoresToolResultsMetaAndNoOrigin() throws {
    let read = try facts(
        human("09:00:00.000", "Start"),
        line("user", "09:01:00.000", [["type": "tool_result", "content": "ok"]]),
        line("user", "09:02:00.000", "meta", ["isMeta": true, "origin": ["kind": "human"]]),
        line("user", "09:03:00.000", "[Request interrupted by user]"))
    #expect(read?.lastHumanAt == date("09:00:00.000"))
    #expect(read?.lastHumanText == "Start")
}

// MARK: /clear

private func link(_ old: String, via: String = "clear") -> String {
    #"{"type":"derived-from","v":1,"sessionId":"new","sessions":[{"type":"claude_code_session","id":"\#(old)","via":"\#(via)"}]}"# + "\n"
}
private func typesClear(_ time: String) -> String {
    line("attachment", time, "", ["attachment": ["type": "hook_success"]])
        + line("user", time, "<command-name>/clear</command-name>\n<command-message>clear</command-message>\n<command-args></command-args>")
}

@Test func aClearNamesTheSessionItEndedBeforeHeWritesAnything() throws {
    let read = try readFacts(transcript(Data((link("old") + typesClear("09:00:00.000")).utf8)), after: nil, from: 0)
    #expect(read.facts == nil)
    #expect(read.clear == Clear(sessionIDs: ["old"], at: date("09:00:00.000")))
}

@Test(arguments: ["subprocess", "launch", "resume", "fork", "compact"])
func onlyAClearEndsASession(via: String) throws {
    #expect(try readFacts(transcript(Data((link("old", via: via) + typesClear("09:00:00.000") + human("09:01:00.000", "Dig")).utf8)), after: nil, from: 0).clear == nil)
}

@Test func aClearIsFoundWhereverTheFileEndsForNow() throws {
    let text = Data((link("old") + typesClear("09:00:00.000") + human("09:01:00.000", "Dig") + link("old") + human("09:02:00.000", "Rake")).utf8)
    for cut in stride(from: 0, through: text.count, by: 40) {
        let file = try transcript(text.prefix(cut))
        let first = try readFacts(file, after: nil, from: 0)
        try text.write(to: file)
        let second = try readFacts(file, after: first.facts, from: first.offset)
        // Claude can write the link again later on. The clear is still the first one.
        #expect([first.clear, second.clear].compactMap { $0 }.first == Clear(sessionIDs: ["old"], at: date("09:00:00.000")), "cut at \(cut)")
        #expect(second.facts?.lastHumanText == "Rake")
    }
}

@Test func otherLineTypesAreNotMessages() throws {
    let copy: [String: Any] = ["origin": ["kind": "human"], "data": ["type": "user"]]
    #expect(try facts(human("09:00:00.000", "Start"), line("progress", "09:01:00.000", "copy", copy))?.lastHumanText == "Start")
}

@Test func messageTypedWhileClaudeWorksCountsFromWhenHeTypedIt() throws {
    let queued: [String: Any] = ["type": "queued_command", "prompt": [["type": "text", "text": "And the mint"]],
                                 "origin": ["kind": "human"], "timestamp": "2026-03-02T09:02:00.000Z"]
    let read = try facts(human("09:00:00.000", "Start"), line("attachment", "09:03:00.000", "", ["attachment": queued]))
    #expect(read?.lastHumanAt == date("09:02:00.000"))
    #expect(read?.lastHumanText == "And the mint")
}

@Test func aTurnStartsWithAMessage() throws {
    let queued: [String: Any] = ["type": "queued_command", "prompt": "And the mint", "origin": ["kind": "human"], "timestamp": "2026-03-02T09:07:00.000Z"]
    let first = [
        human("09:00:00.000", "Start"),
        line("user", "09:05:00.000", [["type": "tool_result", "content": "ok"]]),
        line("user", "09:06:00.000", "A note of its own", ["isMeta": true]),
        line("user", "09:06:00.000", "What happened so far", ["isCompactSummary": true]),
        line("attachment", "09:07:00.000", "", ["attachment": queued]),
    ].joined()
    let news = line("user", "09:10:00.000", "A helper is done", ["origin": ["kind": "task-notification"]])
    #expect(try facts(first)?.turnStartedAt == date("09:00:00.000"))
    #expect(try facts(first, news)?.turnStartedAt == date("09:10:00.000"))

    let text = Data((first + news).utf8)
    for cut in stride(from: 0, through: text.count, by: 37) {
        let file = try transcript(text.prefix(cut))
        let start = try readFacts(file, after: nil, from: 0)
        try text.write(to: file)
        #expect(try readFacts(file, after: start.facts, from: start.offset).facts?.turnStartedAt == date("09:10:00.000"), "cut at \(cut)")
    }
}

@Test func lastReplyNeedsText() throws {
    let read = try facts(
        human("09:00:00.000", "Start"),
        says("09:01:00.000", "For you: nothing"),
        says("09:02:00.000", " \n"),
        runs("09:03:00.000", "Bash", ["command": "ls"]))
    #expect(read?.lastReply == Reply(id: "09:01:00.000", at: date("09:01:00.000"), forYou: .nothing))
    #expect(read?.lastMessageAt == date("09:03:00.000"))
}

@Test func anErrorShownToHimIsAReply() throws {
    let read = try facts(
        human("09:00:00.000", "Start"),
        line("assistant", "09:01:00.000", [["type": "text", "text": "API Error: offline"]], ["isApiErrorMessage": true], message: ["model": "<synthetic>"]))
    #expect(read?.lastReply == Reply(id: "09:01:00.000", at: date("09:01:00.000"), forYou: nil))
}

@Test func halfWrittenLastLineIsLeftForNextTime() throws {
    let whole = human("09:00:00.000", "Start") + says("09:01:00.000", "For you: nothing")
    let next = says("09:02:00.000", "For you: Dig? (Dig / Wait)")
    let before = try readFacts(transcript(Data(whole.utf8)), after: nil, from: 0)
    let cut = try readFacts(transcript(Data((whole + next.dropLast(20)).utf8)), after: nil, from: 0)
    #expect(cut.offset == UInt64(whole.utf8.count))
    #expect(cut.facts == before.facts)
}

@Test(arguments: ["session.jsonl", "goal.jsonl", "automation.jsonl"])
func readingInTwoStepsMatchesOneRead(name: String) throws {
    let data = try fixture(name)
    let file = try transcript(data)
    let whole = try readFacts(file, after: nil, from: 0)
    for cut in stride(from: 0, through: data.count, by: 37) {
        try data.prefix(cut).write(to: file)
        let first = try readFacts(file, after: nil, from: 0)
        try data.write(to: file)
        let second = try readFacts(file, after: first.facts, from: first.offset)
        #expect(second.facts == whole.facts, "cut at \(cut)")
        #expect(second.offset == whole.offset, "cut at \(cut)")
    }
}

@Test func aShorterTranscriptIsReadFromTheStart() throws {
    let file = try transcript(Data((human("09:00:00.000", "Old") + says("09:01:00.000", "For you: nothing")).utf8))
    let old = try readFacts(file, after: nil, from: 0)
    try Data(human("09:05:00.000", "New").utf8).write(to: file)
    let read = try readFacts(file, after: old.facts, from: old.offset)
    let whole = try readFacts(file, after: nil, from: 0)
    #expect(read.facts == whole.facts)
    #expect(read.offset == whole.offset)
}

@Test func aReplacedTranscriptIsReadFromTheStart() throws {
    let file = try transcript(Data(human("09:00:00.000", "Old").utf8))
    let old = try readFacts(file, after: nil, from: 0)
    try Data((human("09:05:00.000", String(repeating: "New ", count: 200)) + says("09:06:00.000", "For you: nothing")).utf8).write(to: file)
    let read = try readFacts(file, after: old.facts, from: old.offset)
    let whole = try readFacts(file, after: nil, from: 0)
    #expect(read.facts == whole.facts)
    #expect(read.offset == whole.offset)
}

@Test func aCharacterSplitAcrossChunksStaysWhole() throws {
    // One of the two has the 1 MiB chunk end in the middle of an "é".
    for pad in ["", "x"] {
        let text = pad + String(repeating: "é", count: 600_000)
        #expect(try facts(human("09:00:00.000", text))?.lastHumanText == text)
    }
}

@Test func longLinesAcrossChunksAreRead() throws {
    let big = String(repeating: "x", count: 3_000_000)
    let read = try facts(human("09:00:00.000", "Start"), human("09:01:00.000", big), says("09:02:00.000", "For you: nothing"))
    #expect(read?.lastHumanText?.count == big.count)
    #expect(read?.lastReply?.forYou == .nothing)
}

@Test func firstPromptOfASlashCommandIsItsArguments() throws {
    let read = try readFacts(transcript(fixture("goal.jsonl")), after: nil, from: 0).facts
    #expect(read?.firstPrompt == "You are session herb-bed-4 build.\nPlant every row.")
    #expect(read?.startedAt == date("09:00:00.000"))
}

@Test func firstPromptSkipsACommandWithoutArguments() throws {
    let read = try facts(
        human("09:00:00.000", "<command-message>tidy</command-message>\n<command-name>/tidy</command-name>"),
        human("09:01:00.000", "<command-message>dig</command-message>\n<command-name>/dig</command-name>\n<command-args>row 3</command-args>"))
    #expect(read?.firstPrompt == "row 3")
    #expect(read?.lastHumanText == "row 3")
}

private func command(_ time: String, _ name: String, _ arguments: String, _ more: [String: Any] = [:]) -> String {
    line("user", time, "<command-name>/\(name)</command-name>\n            <command-message>\(name)</command-message>\n            <command-args>\(arguments)</command-args>", more)
}

@Test func aCommandWithArgumentsIsHisMessageWithoutOrigin() throws {
    let goal = "Plant it. You are session fruit-garden-4 build of the plan."
    let read = try facts(command("09:00:00.000", "clear", ""), command("09:01:00.000", "goal", goal), says("09:02:00.000", "For you: nothing"))
    #expect(read?.firstPrompt == goal)
    #expect(read?.lastHumanText == goal)
    #expect(read?.lastHumanAt == date("09:01:00.000"))
    #expect(read?.startedAt == date("09:00:00.000"))
}

@Test func aCommandWithoutArgumentsIsNotHisMessage() throws {
    #expect(try facts(command("09:00:00.000", "clear", ""), command("09:01:00.000", "model", " "), says("09:02:00.000", "Hi")) == nil)
    let read = try facts(human("09:00:00.000", "Start"), command("09:01:00.000", "compact", ""))
    #expect(read?.lastHumanAt == date("09:00:00.000"))
    #expect(read?.lastHumanText == "Start")
}

@Test func aCommandFromMetaASubagentOrAnotherSenderIsNotHis() throws {
    for more: [String: Any] in [["isMeta": true], ["isSidechain": true], ["origin": ["kind": "peer"]], ["entrypoint": "orca"]] {
        #expect(try facts(command("09:00:00.000", "goal", "Dig", more)) == nil)
    }
}

@Test func cwdIsTheFolderClaudeKeepsTheSessionUnder() throws {
    let moved = human("09:00:00.000", "Start") + line("user", "09:01:00.000", "x", ["cwd": "/Users/sample/Work/garden/pond"])
    #expect(try readFacts(transcript(Data(moved.utf8)), after: nil, from: 0).facts?.cwd == "/Users/sample/Work/garden")
    #expect(try readFacts(transcript(Data(moved.utf8), folder: "-Users-sample-Work-garden-pond"), after: nil, from: 0).facts?.cwd == "/Users/sample/Work/garden/pond")
}

@Test func handoffsAreOnlyTheOnesItWrote() throws {
    let read = try facts(
        human("09:00:00.000", "Start"),
        runs("09:01:00.000", "Edit", ["file_path": "/Users/sample/.claude/handoffs/a.md"]),
        runs("09:02:00.000", "Edit", ["file_path": "/Users/sample/.claude/handoffs/a.md"]),
        runs("09:03:00.000", "Write", ["file_path": "/Users/sample/Work/b.md"]),
        runs("09:04:00.000", "Bash", ["command": "cat ~/.claude/handoffs/c.md"]),
        runs("09:05:00.000", "Bash", ["command": "cat > ~/.claude/handoffs/d.md <<'EOF'\n> ~/.claude/handoffs/e.md\nEOF"]),
        runs("09:06:00.000", "Bash", ["command": "echo hi | tee -a \"$HOME/.claude/handoffs/f/f.md\""]),
        runs("09:07:00.000", "mcp__sample__put", ["file_path": ["odd": true]]))
    #expect(read?.handoffsWritten == ["/Users/sample/.claude/handoffs/a.md", homeFolder + "/.claude/handoffs/d.md",
                                      homeFolder + "/.claude/handoffs/f/f.md"])
    #expect(read?.lastMessageAt == date("09:07:00.000"))
}

private func wrote(_ command: String) throws -> [String]? {
    try facts(human("09:00:00.000", "Start"), runs("09:01:00.000", "Bash", ["command": command]))?.handoffsWritten
}

@Test func handoffsWrittenThroughAVariableCount() throws {
    let bed = homeFolder + "/.claude/handoffs/bed/bed.md"
    #expect(try wrote("H=~/.claude/handoffs/bed/bed.md\ncat > $H <<'EOF'\nText\nEOF") == [bed])
    #expect(try wrote("H=\"$HOME/.claude/handoffs/bed/bed.md\"; echo x >> \"$H\"") == [bed])
    #expect(try wrote("cd /tmp && export H='/Users/sample/.claude/handoffs/bed.md' && echo x | tee ${H}") == ["/Users/sample/.claude/handoffs/bed.md"])
    #expect(try wrote("D=~/.claude/handoffs/bed\nF=$D/bed.md\ncat <<EOF > \"$F\"\nText\nEOF") == [bed])
    #expect(try wrote("D=~/.claude/handoffs/bed; echo x > \"$D\"/bed.md") == [bed])
}

@Test func handoffsAfterAHereDocCount() throws {
    let folder = homeFolder + "/.claude/handoffs/"
    #expect(try wrote("H=~/.claude/handoffs\ncat > $H/a.md <<'EOF'\n> $H/quoted.md\nEOF\ncat > $H/b.md <<EOF\nText\nEOF") == [folder + "a.md", folder + "b.md"])
}

@Test func handoffsReadThroughAVariableDoNotCount() throws {
    #expect(try wrote("H=~/.claude/handoffs/bed.md\ncat $H; wc -l < $H; grep x \"$H\" > /tmp/out.txt 2>&1") == [])
    #expect(try wrote("H=~/.claude/handoffs/bed.md; cat $H; H=/tmp/x.md; echo x > $H") == [])
    #expect(try wrote("H=~/.claude/handoffs/bed.md; H=$(mktemp); echo x > $H; echo x > $OTHER/.claude/handoffs/a.md; echo x > '$H'") == [])
    // The arrow is inside quotes, so the closing quote looks like the start of a file name.
    #expect(try wrote("grep \"=>\" a.txt; cat ~/.claude/handoffs/bed.md; echo \"done\"") == [])
}

private func opened(_ commands: String...) throws -> [String]? {
    let lines = commands.enumerated().map { runs("09:0\($0.offset + 1):00.000", "Bash", ["command": $0.element]) }
    return try readFacts(transcript(Data((human("09:00:00.000", "Start") + lines.joined()).utf8)), after: nil, from: 0).facts?.pages
}

@Test func pagesAreTheOnesItOpenedOrPolled() throws {
    let garden = "/Users/sample/Work/garden/.lavish/", home = homeFolder
    #expect(try opened("bash ~/skills/lx.sh .lavish/beds.html") == [garden + "beds.html"], "from the session's folder")
    #expect(try opened("npx -y lavish-axi poll ./.lavish/beds.html --agent-reply \"See the beds\"") == [garden + "beds.html"])
    #expect(try opened("lx.sh ~/pond/.lavish/fish.html", "lx.sh reply \"$HOME/pond/.lavish/fish 2.html\"") == [home + "/pond/.lavish/fish.html", home + "/pond/.lavish/fish 2.html"])
    #expect(try opened("F=~/pond/.lavish/fish.html; lx.sh poll \"$F\" --takeover") == [home + "/pond/.lavish/fish.html"])
    #expect(try opened("cd ~/pond && bash lx.sh .lavish/fish.html") == [home + "/pond/.lavish/fish.html"])
    #expect(try opened("D='/Users/sample/My shed'\ncd \"$D\"; cd tools\nlx.sh ../.lavish/saws.html") == ["/Users/sample/My shed/.lavish/saws.html"])
}

@Test func pagesComeInOrderOfLastUse() throws {
    #expect(try opened("lx.sh /bed/a.html", "lx.sh /bed/b.html", "lx.sh poll /bed/a.html") == ["/bed/b.html", "/bed/a.html"])
}

@Test func aPageThatIsOnlyReadOrEditedDoesNotCount() throws {
    #expect(try opened("cat .lavish/beds.html", "sed -i '' s/a/b/ /g/a.html", "ls .lavish/*.html") == [])
    #expect(try opened("cat > note.md <<'EOF'\nlx.sh /g/a.html\nEOF") == [])
    #expect(try opened("lx.sh $OTHER/a.html; cd $(mktemp -d); lx.sh .lavish/b.html") == [], "nobody knows which these are")
    #expect(try facts(human("09:00:00.000", "Start"), runs("09:01:00.000", "Write", ["file_path": "/g/a.html", "command": "lx.sh /g/a.html"]))?.pages == [])
}

private func title(_ type: String, _ key: String, _ text: String) -> String { "{\"type\":\"\(type)\",\"\(key)\":\"\(text)\"}\n" }

@Test func titleIsTheLastOneAndHisOwnWins() throws {
    #expect(try facts(human("09:00:00.000", "Start"))?.title == nil)
    #expect(try facts(title("ai-title", "aiTitle", "One"), human("09:00:00.000", "Start"), title("ai-title", "aiTitle", "Two"))?.title == "Two")
    #expect(try facts(human("09:00:00.000", "Start"), title("custom-title", "customTitle", "His"), title("ai-title", "aiTitle", "Two"))?.title == "His")
    #expect(try facts(human("09:00:00.000", "Start"), title("custom-title", "customTitle", "His"), title("custom-title", "customTitle", "His second"))?.title == "His second")
}

@Test func transcriptListLeavesOutSubagentsAndOldFiles() throws {
    let file = try transcript(fixture("session.jsonl"))
    let project = file.deletingLastPathComponent()
    let subagents = project.appending(path: "11111111-aaaa-4bbb-8ccc-000000000001/subagents")
    try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
    try Data().write(to: subagents.appending(path: "agent-1.jsonl"))
    let old = project.appending(path: "old.jsonl")
    try Data().write(to: old)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: old.path)
    let found = try transcriptFiles(in: project.deletingLastPathComponent(), changedSince: Date.now.addingTimeInterval(-60))
    #expect(found.files.map(\.lastPathComponent) == [file.lastPathComponent])
}

/// A row as Claude Code 2.1.358 writes it for a prompt from a plugin.
private func plugin(_ time: String, _ text: String, _ origin: [String: Any]) -> String {
    line("user", time, text, ["origin": ["kind": "plugin"].merging(origin) { $1 }, "promptSource": "system", "turnOrigin": "system"])
}

@Test func anAnswerFromTheCardIsHisMessage() throws {
    let read = try #require(try facts(human("09:00:00.000", "Start"), says("09:01:00.000", "For you: Plant it? (Yes / No)"),
                                      plugin("09:02:00.000", "Yes", ["name": "open-thread-tracker", "asUser": true])))
    #expect(read.lastHumanText == "Yes")
    #expect(read.lastHumanAt == date("09:02:00.000") && read.lastTypedAt == date("09:02:00.000") && read.turnStartedAt == date("09:02:00.000"))
    #expect(read.openReply == nil)
}

@Test(arguments: [#"{"name":"open-thread-tracker"}"#, #"{"name":"open-thread-tracker","asUser":false}"#, #"{"name":"other","asUser":true}"#, #"{"asUser":true}"#,
                  #"{"kind":"peer","name":"open-thread-tracker","asUser":true}"#, #"{"name":["open-thread-tracker"],"asUser":"yes"}"#])
func anyOtherPluginsPromptIsNotHis(origin: String) throws {
    let origin = try #require(try JSONSerialization.jsonObject(with: Data(origin.utf8)) as? [String: Any])
    let read = try #require(try facts(human("09:00:00.000", "Start"), says("09:01:00.000", "For you: Plant it? (Yes / No)"), plugin("09:02:00.000", "Yes", origin)))
    #expect(read.lastHumanText == "Start" && read.lastTypedAt == date("09:00:00.000"))
    #expect(read.openReply != nil)
    // The line itself still counts.
    #expect(read.lastMessageAt == date("09:02:00.000"))
}
