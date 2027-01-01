#if !os(Windows)
import Foundation
import Testing
@testable import TrackerCore
#if canImport(SQLite3)
import SQLite3
#else
import SwiftToolchainCSQLite
#endif

private let noon = Date(timeIntervalSince1970: 1_772_452_800)
private func at(_ seconds: Double) -> Date { noon.addingTimeInterval(seconds) }
private func id(_ name: String) -> String { "ses_" + name }

/// OpenCode's folder in the shape 1.19.6 gives it. Times are in seconds after noon.
private final class Desk {
    let data = FileManager.default.temporaryDirectory.appending(path: "tracker opencode \(UUID().uuidString)")
    var database: URL { data.appending(path: "opencode.db") }
    var log: URL { data.appending(path: "log/opencode.log") }
    /// As long as an OpenCode has the database open, its journal is there.
    private(set) var writer: OpaquePointer?
    let sessions: OpenCodeSessions
    private var parts = 0

    init() throws {
        sessions = OpenCodeSessions(home: data, dataDirectory: data)
        try FileManager.default.createDirectory(at: data.appending(path: "log"), withIntermediateDirectories: true)
        try open()
        try run("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE project (id text PRIMARY KEY, worktree text NOT NULL, sandboxes text NOT NULL);
            CREATE TABLE project_directory (project_id text NOT NULL, directory text NOT NULL);
            CREATE TABLE session (id text PRIMARY KEY, project_id text NOT NULL, parent_id text, directory text NOT NULL, title text NOT NULL, revert text, time_created integer NOT NULL, time_updated integer NOT NULL, time_archived integer);
            CREATE TABLE message (id text PRIMARY KEY, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL);
            CREATE TABLE part (id text PRIMARY KEY, message_id text NOT NULL, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL);
            INSERT INTO project VALUES ('global', '/', '[]'), ('one', '/w/one', '["/w/one-tree"]'), ('two', '/w/two', '[]');
            """)
    }

    deinit {
        sqlite3_close(writer)
        try? FileManager.default.removeItem(at: data)
    }

    func open() throws { try #require(sqlite3_open(database.path, &writer) == SQLITE_OK) }
    func close() {
        sqlite3_close(writer)
        writer = nil
    }
    func run(_ sql: String) throws { try #require(sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(writer)))") }
    private func ms(_ seconds: Double) -> Int64 { Int64(at(seconds).timeIntervalSince1970 * 1000) }
    private func json(_ value: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self).replacing("'", with: "''")
    }

    func session(_ name: String, project: String = "one", folder: String = "/w/one", parent: String? = nil, title: String = "Plums", from start: Double = 0) throws {
        try run("INSERT INTO session VALUES ('\(id(name))', '\(project)', \(parent.map { "'\(id($0))'" } ?? "NULL"), '\(folder)', '\(title)', NULL, \(ms(start)), \(ms(start)), NULL)")
    }

    func message(_ message: String, in name: String, role: String, _ seconds: Double, _ more: [String: Any] = [:], ended: Double? = nil) throws {
        var data = more
        data["role"] = role
        data["time"] = ["created": ms(seconds)].merging(ended.map { ["completed": ms($0)] } ?? [:]) { $1 }
        try run("""
            INSERT OR REPLACE INTO message VALUES ('msg_\(message)', '\(id(name))', \(ms(seconds)), \(ms(ended ?? seconds)), '\(json(data))');
            UPDATE session SET time_updated = \(ms(ended ?? seconds)) WHERE id = '\(id(name))';
            """)
    }

    func part(of message: String, in name: String, _ seconds: Double, updated: Double? = nil, _ data: [String: Any]) throws {
        parts += 1
        try run("INSERT INTO part VALUES ('prt_\(String(format: "%04d", parts))', 'msg_\(message)', '\(id(name))', \(ms(seconds)), \(ms(updated ?? seconds)), '\(json(data))')")
    }

    func ask(_ message: String, in name: String, _ seconds: Double, _ text: String = "Pick the plums") throws {
        try self.message(message, in: name, role: "user", seconds)
        try part(of: message, in: name, seconds, ["type": "text", "text": text])
    }

    func answer(_ message: String, in name: String, _ seconds: Double, ended: Double?, _ text: String? = "Done.", finish: String? = "stop", _ more: [String: Any] = [:]) throws {
        try self.message(message, in: name, role: "assistant", seconds, ended == nil ? more : more.merging(finish.map { ["finish": $0] } ?? [:]) { $1 }, ended: ended)
        if let text { try part(of: message, in: name, seconds, ["type": "text", "text": text]) }
    }

    func tool(_ name: String, of message: String, in session: String, _ seconds: Double, updated: Double? = nil, status: String = "running", child: String? = nil) throws {
        var state: [String: Any] = ["status": status]
        if let child { state["metadata"] = ["sessionId": id(child)] }
        try part(of: message, in: session, seconds, updated: updated, ["type": "tool", "tool": name, "state": state])
    }

    func note(_ run: String, _ seconds: Double, _ line: String) throws {
        if !FileManager.default.fileExists(atPath: log.path) { try Data().write(to: log) }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("timestamp=\(at(seconds).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))) level=INFO run=\(run) \(line)\n".utf8))
    }
    func begin(_ run: String, _ seconds: Double, folder: String = "/w/one") throws { try note(run, seconds, "message=\"creating instance\" directory=\(folder)") }
    func prompt(_ run: String, _ seconds: Double, in name: String, step: Int = 0) throws { try note(run, seconds, "message=loop session.id=\(id(name)) step=\(step)") }

    /// A session with one whole turn.
    func talk(_ name: String, project: String = "one", folder: String = "/w/one", from start: Double = 0, _ reply: String = "Done.") throws {
        try session(name, project: project, folder: folder, from: start)
        try ask(name + "1", in: name, start + 1)
        try answer(name + "2", in: name, start + 2, ended: start + 5, reply)
    }

    func read(_ terminals: [AgentProcess] = [], at seconds: Double = 100) throws -> OpenCodeSessions.Found { try sessions.read(terminals: terminals, now: at(seconds)) }
    /// By session: the process, and what it does.
    func states(_ terminals: [AgentProcess] = [], at seconds: Double = 100) throws -> [String] {
        try read(terminals, at: seconds).map { "\($0.facts.sessionID.dropFirst(13)) \($0.pid.map(String.init) ?? "closed") \($0.status?.rawValue ?? "-")" }
    }
}

private func terminal(_ pid: Int32, from seconds: Double = 0, folder: String? = "/w/one", _ arguments: String...) -> AgentProcess {
    AgentProcess(pid: pid, agent: Agent(id: "opencode", name: "OpenCode"), arguments: ["opencode"] + arguments, folder: folder,
                 process: ClaudeProcess(environment: [:], tty: "ttys\(pid)", isForeground: true, startedAt: at(seconds)))
}

// MARK: Command line

@Test(arguments: [
    "", "./repo", "-s ses_a", "--continue", "--mini", "--prompt run", "--model stub/m /w/one", "--port=1 x", "attach http://127.0.0.1:4096", "run -i", "run --interactive hello",
]) func openCodeIsInFrontOfHim(_ line: String) {
    #expect(OpenCodeSessions.isInteractive(line.split(separator: " ").map(String.init)))
}

@Test(arguments: [
    "run hello", "run --interactive=false hello", "serve", "--port 4096 serve", "web", "acp", "mcp list", "auth login", "session list", "db path", "pr 5", "--help", "-v", "upgrade", "--log-level ERROR models",
]) func openCodeNeedsNobody(_ line: String) {
    #expect(!OpenCodeSessions.isInteractive(line.split(separator: " ").map(String.init)))
}

@Test func onlyAnIDOfItsOwnKindIsResumed() {
    #expect(OpenCodeSessions.isValidID("ses_d3179c7ecffeP73RINS1urBuUX"))
    for bad in ["", "ses_", "opencode:ses_a", "ses_a b", "ses_a;ls", "ses_a\n", "-ses_a", "ses_$(ls)", "ses_é", "msg_a", "ses_" + String(repeating: "a", count: 65)] {
        #expect(!OpenCodeSessions.isValidID(bad), "\(bad)")
    }
}

@Test func theSessionItOpenedWithCanBeWrittenInMoreWays() {
    for line in [["-s", "ses_a"], ["-sses_a"], ["-s=ses_a"], ["--session", "ses_a"], ["--session=ses_a", "/w/one"]] {
        #expect(OpenCodeArguments(line).sessionID == "ses_a", "\(line)")
    }
    for line in [["--prompt", "-s ses_a"], ["--prompt", "-s", "ses_a"], ["-s", "ses_a", "--fork"], ["-s", "$(ls)"], ["-s"], ["--", "-s", "ses_a"]] {
        #expect(OpenCodeArguments(line).sessionID == nil, "\(line)")
    }
    let script = AgentProcess(pid: 1, agent: Agent(id: "opencode", name: "OpenCode"), arguments: ["/usr/bin/node", "--no-warnings", "/x/bin/opencode", "-s", "ses_a"], folder: nil, process: terminal(1).process)
    #expect(OpenCodeArguments(of: script).sessionID == "ses_a")
}

@Test func theDataFolderFollowsXDG() {
    let home = URL(filePath: "/home/plum")
    #expect(OpenCodeSessions.dataDirectory(home: home, environment: [:]).path == "/home/plum/.local/share/opencode")
    #expect(OpenCodeSessions.dataDirectory(home: home, environment: ["XDG_DATA_HOME": "data"]).path == "/home/plum/.local/share/opencode")
    #if !os(Windows)
    #expect(OpenCodeSessions.dataDirectory(home: home, environment: ["XDG_DATA_HOME": "/data"]).path == "/data/opencode")
    #endif
}

// MARK: Facts

@Test func aClosedSessionHasItsFacts() throws {
    let desk = try Desk()
    try desk.talk("a", "All picked.\n\nFor you: Cook them? (Yes / No)")
    let found = try desk.read()
    let (facts, pid, status) = try #require(found.first)
    #expect(found.count == 1 && pid == nil && status == nil)
    #expect(facts.sessionID == "opencode:ses_a")
    #expect(facts.agent == Agent(id: "opencode", name: "OpenCode"))
    #expect((facts.cwd, facts.firstPrompt, facts.lastHumanText, facts.title) == ("/w/one", "Pick the plums", "Pick the plums", "Plums"))
    #expect((facts.startedAt, facts.lastHumanAt, facts.lastMessageAt) == (at(0), at(1), at(5)))
    #expect(facts.lastReply == Reply(id: "msg_a2", at: at(5), forYou: .ask(question: "Cook them?", answers: ["Yes", "No"])))
}

@Test func onlyHisOwnWordsCount() throws {
    let desk = try Desk()
    try desk.session("a", title: "New session - 2026-03-02T12:00:00.000Z")
    try desk.ask("1", in: "a", 1, "First")
    try desk.part(of: "1", in: "a", 1, ["type": "text", "text": "Called the Read tool", "synthetic": true])
    try desk.answer("2", in: "a", 2, ended: 3)
    try desk.message("3", in: "a", role: "user", 4)
    try desk.part(of: "3", in: "a", 4, ["type": "compaction"])
    try desk.answer("4", in: "a", 5, ended: 6, "A summary. For you: nothing", ["summary": true])
    try desk.message("5", in: "a", role: "user", 7)
    try desk.part(of: "5", in: "a", 7, ["type": "text", "text": "Go on", "synthetic": true])
    try desk.answer("6", in: "a", 8, ended: 9, "For you: nothing")
    let facts = try #require(try desk.read().first).facts
    #expect((facts.firstPrompt, facts.lastHumanText, facts.lastHumanAt, facts.title) == ("First", "First", at(1), nil))
    #expect(facts.lastReply == Reply(id: "msg_6", at: at(9), forYou: .nothing))
}

@Test func anAnswerThatWasStoppedAsksNothing() throws {
    let desk = try Desk()
    try desk.talk("a", "For you: Cook them?")
    try desk.ask("a3", in: "a", 10, "No, wait")
    try desk.answer("a4", in: "a", 11, ended: 12, "For you: Eat them?", finish: nil, ["error": ["name": "MessageAbortedError"]])
    let facts = try #require(try desk.read().first).facts
    #expect(facts.lastReply == nil && facts.lastHumanText == "No, wait")
}

@Test func whatHeUndidIsGone() throws {
    let desk = try Desk()
    try desk.talk("a", "For you: nothing")
    try desk.ask("a3", in: "a", 10, "Burn them")
    try desk.answer("a4", in: "a", 11, ended: 12)
    #expect(try desk.read().first?.facts.lastHumanText == "Burn them")
    try desk.run(#"UPDATE session SET revert = '{"messageID":"msg_a3"}'"#)
    let facts = try #require(try desk.read().first).facts
    #expect(facts.lastHumanText == "Pick the plums" && facts.lastReply?.forYou == .nothing)
}

// MARK: Which terminal

@Test func theLogTellsTwoTerminalsInOneFolderApart() throws {
    let desk = try Desk()
    try desk.talk("a", from: 2)
    try desk.talk("b", from: 62)
    try desk.begin("r1", 1.5)
    try desk.begin("r2", 61.5)
    try desk.prompt("r1", 3, in: "a")
    try desk.prompt("r2", 63, in: "b")
    #expect(try desk.states([terminal(7), terminal(8, from: 60)]) == ["a 7 idle", "b 8 idle"])
}

@Test func aTerminalFollowsHimToAnotherSession() throws {
    let desk = try Desk()
    try desk.talk("a", from: -500)
    try desk.talk("b", from: 20)
    try desk.begin("r1", 1)
    let one = terminal(7, "-s", "ses_a")
    #expect(try desk.states([one]) == ["a 7 idle"])
    try desk.prompt("r1", 21, in: "b")
    // The first may still be there, one key away, so it isn't closed.
    #expect(try desk.states([one]) == ["b 7 idle"])
    try desk.prompt("r1", 30, in: "a")
    // A later step of the other one, which goes on behind it.
    try desk.prompt("r1", 31, in: "b", step: 3)
    #expect(try desk.states([one]) == ["a 7 idle"])
}

@Test func anOldSessionIsMatchedWhenHeResumesItFromAnywhere() throws {
    let desk = try Desk()
    try desk.talk("a", from: -30 * 24 * 3600)
    #expect(try desk.states() == [])
    let one = terminal(7, folder: "/w/two", "--session", "ses_a")
    #expect(try desk.states([one]) == ["a 7 idle"])
    try desk.begin("r1", 1)
    try desk.ask("a3", in: "a", 20, "More")
    try desk.prompt("r1", 20, in: "a")
    #expect(try desk.states([one]) == ["a 7 busy"])
    #expect(try desk.states(at: 200) == [])
}

@Test func terminalsThatBeganTogetherStayApartOnlyWhereTheyBegan() throws {
    let desk = try Desk()
    for name in ["a", "b", "c"] { try desk.talk(name, from: -500) }
    try desk.begin("r1", 1)
    try desk.begin("r2", 1)
    let both = [terminal(7, "-s", "ses_a"), terminal(8, "-s", "ses_b")]
    try desk.prompt("r2", 20, in: "b")
    #expect(try desk.states(both) == ["a 7 idle", "b 8 idle"])
    try desk.prompt("r1", 30, in: "c")
    #expect(try desk.states(both) == [])
}

@Test func aSlowStartDoesNotGetTheRunOfTheNextOne() throws {
    let desk = try Desk()
    try desk.talk("a", from: 36)
    try desk.begin("r1", 31)
    try desk.begin("r2", 40)
    try desk.prompt("r1", 37, in: "a")
    // The run is only in reach of the second one within half a minute.
    #expect(try desk.states([terminal(7), terminal(8, from: 5)]) == [])
}

@Test func aRunFromJustBeforeIsOfTheTerminalBefore() throws {
    let desk = try Desk()
    try desk.talk("a", from: 15)
    try desk.talk("b", from: 25)
    try desk.begin("r1", 8.5)
    try desk.begin("r2", 20)
    try desk.prompt("r1", 16, in: "a")
    try desk.prompt("r2", 26, in: "b")
    #expect(try desk.states([terminal(7), terminal(8, from: 10)]) == ["a 7 idle", "b 8 idle"])
}

@Test func twoTerminalsNeverShareOneSession() throws {
    let desk = try Desk()
    try desk.talk("a", from: -500)
    #expect(try desk.states([terminal(7, "-s", "ses_a"), terminal(8, from: 50, "-s", "ses_a")]) == [])
}

@Test func aBareTerminalHasNoSessionYet() throws {
    let desk = try Desk()
    try desk.talk("a", from: -500)
    try desk.talk("z", project: "two", folder: "/w/two", from: -500)
    try desk.begin("r1", 1)
    // It can show any of its project, also in another worktree, and none of another one.
    #expect(try desk.states([terminal(7)]) == ["z closed -"])
    #expect(try desk.states([terminal(7, folder: "/w/one-tree/deeper")]) == ["z closed -"])
    // One outside of any repo has the sessions of no repo.
    #expect(try desk.states([terminal(7, folder: "/elsewhere")]) == ["a closed -", "z closed -"])
}

@Test func nothingIsClosedWhileATerminalCanBeAnywhere() throws {
    let desk = try Desk()
    try desk.talk("a")
    #expect(try desk.states([terminal(7, folder: nil)]) == [])
    #expect(try desk.states([terminal(7, folder: "/w/two", "attach", "http://127.0.0.1:4096")]) == [])
}

@Test func aForkIsNamedByTheLog() throws {
    let desk = try Desk()
    try desk.talk("a", from: -500)
    try desk.talk("b", from: 2)
    let one = terminal(7, "-s", "ses_a", "--fork")
    #expect(try desk.states([one]) == [])
    try desk.begin("r1", 1)
    try desk.note("r1", 2, #"message=created id=ses_b slug=x parentID=undefined title="Plums (fork #1)""#)
    #expect(try desk.states([one]) == ["b 7 idle"])
}

@Test func wordsInTheLogCannotPassForALine() throws {
    let desk = try Desk()
    try desk.talk("a", from: 2)
    try desk.talk("b", from: 2)
    try desk.begin("r1", 1)
    try desk.prompt("r1", 3, in: "a")
    try desk.note("r1", 4, #"message=created id=ses_x parentID=ses_a title="say \" message=loop session.id=ses_b step=0""#)
    try desk.note("r1", 5, #"message=evaluated pattern="message=loop session.id=ses_b step=0""#)
    #expect(try desk.states([terminal(7)]) == ["a 7 idle"])
}

@Test func eachProcessGetsOneRun() {
    #expect(OpenCodeSessions.pairs([1: ["a", "b"], 2: ["b"]]) == [1: "a", 2: "b"])
    #expect(OpenCodeSessions.pairs([1: ["a", "b"], 2: ["a", "b"]]) == [:])
    #expect(OpenCodeSessions.pairs([1: ["a"], 2: ["a"], 3: ["a", "b"]]) == [3: "b"])
    #expect(OpenCodeSessions.pairs([1: []]) == [:])
}

// MARK: Status

/// One terminal whose session works on an answer.
private func workingDesk() throws -> (desk: Desk, one: AgentProcess) {
    let desk = try Desk()
    try desk.session("a", from: 2)
    try desk.begin("r1", 1)
    try desk.ask("a1", in: "a", 3)
    try desk.prompt("r1", 3, in: "a")
    try desk.answer("a2", in: "a", 4, ended: nil, "For you: Cook")
    return (desk, terminal(7))
}

@Test func aTurnRunsUntilItsLastMessageEnds() throws {
    let (desk, one) = try workingDesk()
    #expect(try desk.states([one]) == ["a 7 busy"])
    #expect(try desk.read([one]).first?.facts.lastReply == nil)
    // Nobody knows who runs it, so it isn't closed.
    #expect(try desk.states() == [])
    try desk.message("a2", in: "a", role: "assistant", 4, ["finish": "stop"], ended: 99)
    #expect(try desk.states([one]) == ["a 7 idle"])
    #expect(try desk.states() == ["a closed -"])
}

@Test func betweenTwoStepsItStillWorks() throws {
    let (desk, one) = try workingDesk()
    try desk.message("a2", in: "a", role: "assistant", 4, ["finish": "tool-calls"], ended: 99)
    #expect(try desk.states([one], at: 100) == ["a 7 busy"])
    #expect(try desk.states(at: 100) == [])
    // After he said no to a tool nothing follows, and nothing is written either.
    #expect(try desk.states([one], at: 120) == ["a 7 idle"])
    #expect(try desk.states(at: 120) == ["a closed -"])
}

@Test func whatACrashLeftOpenDoesNotRunInTheNextOne() throws {
    let (desk, _) = try workingDesk()
    let next = terminal(9, from: 50, "-s", "ses_a")
    #expect(try desk.states([next]) == ["a 9 idle"])
    try desk.begin("r2", 51)
    try desk.ask("a3", in: "a", 60)
    try desk.prompt("r2", 60, in: "a")
    #expect(try desk.states([next]) == ["a 9 busy"])
}

@Test func aQuestionWaitsForHim() throws {
    let (desk, one) = try workingDesk()
    try desk.tool("question", of: "a2", in: "a", 5)
    #expect(try desk.states([one]) == ["a 7 waiting"])
}

@Test func aPermissionWaitsUntilTheToolGoesOn() throws {
    let (desk, one) = try workingDesk()
    try desk.tool("bash", of: "a2", in: "a", 5)
    #expect(try desk.states([one]) == ["a 7 busy"])
    try desk.note("r1", 5.02, #"message=asking id=per_1 permission=bash patterns="[\"ls\"]""#)
    #expect(try desk.states([one]) == ["a 7 waiting"])
    try desk.run("UPDATE part SET time_updated = time_updated + 9000 WHERE data LIKE '%bash%'")
    #expect(try desk.states([one]) == ["a 7 busy"])
}

@Test func aPermissionOfAnotherToolSaysNothing() throws {
    let (desk, one) = try workingDesk()
    try desk.tool("bash", of: "a2", in: "a", 5)
    try desk.note("r1", 6, "message=asking id=per_1 permission=edit")
    #expect(try desk.states([one]) == ["a 7 busy"])
    try desk.tool("write", of: "a2", in: "a", 5.5)
    #expect(try desk.states([one]) == ["a 7 waiting"])
}

@Test func withoutTheLogARunningToolIsUnknown() throws {
    let desk = try Desk()
    try desk.session("a", from: -500)
    try desk.ask("a1", in: "a", 3)
    try desk.answer("a2", in: "a", 4, ended: nil, nil)
    let one = terminal(7, "-s", "ses_a")
    #expect(try desk.states([one]) == ["a 7 busy"])
    try desk.tool("bash", of: "a2", in: "a", 5)
    #expect(try desk.states([one]) == ["a 7 -"])
}

@Test func aSubagentIsPartOfItsSession() throws {
    let (desk, one) = try workingDesk()
    try desk.session("kid", parent: "a", from: 6)
    try desk.tool("task", of: "a2", in: "a", 5, child: "kid")
    try desk.ask("k1", in: "kid", 6)
    try desk.answer("k2", in: "kid", 7, ended: nil)
    try desk.prompt("r1", 6, in: "kid")
    #expect(try desk.states([one]) == ["a 7 busy"])
    try desk.tool("question", of: "k2", in: "kid", 8)
    #expect(try desk.states([one]) == ["a 7 waiting"])
    try desk.message("a2", in: "a", role: "assistant", 4, ["finish": "stop"], ended: 20)
    #expect(try desk.states() == ["a closed -"])
}

// MARK: The files

@Test func archivedAndEmptySessionsAreNotOffered() throws {
    let desk = try Desk()
    try desk.talk("a")
    try desk.talk("b")
    try desk.session("c")
    try desk.run("UPDATE session SET time_archived = 1 WHERE id = 'ses_b'")
    #expect(try desk.states() == ["a closed -"])
}

@Test func withoutOpenCodeThereIsNothing() throws {
    let sessions = OpenCodeSessions(home: URL(filePath: "/nowhere/\(UUID().uuidString)"))
    #expect(try sessions.read(terminals: [terminal(7)], now: noon).isEmpty)
}

@Test func aFailedReadIsTriedAgain() throws {
    let desk = try Desk()
    try desk.talk("a")
    try desk.run("ALTER TABLE part RENAME TO gone")
    #expect(throws: (any Error).self) { try desk.read() }
    try desk.run("ALTER TABLE gone RENAME TO part")
    #expect(try desk.states() == ["a closed -"])
}

/// The copy has no writer in this process, or SQLite would share that one's memory and its right to write.
/// Without its shared memory a journal can't be read unless something is written. A crash leaves both, and the next OpenCode makes it again.
@Test(arguments: [true, false]) func aLookLeavesEveryFileAsItWas(hasSharedMemory: Bool) throws {
    let desk = try Desk(), other = FileManager.default.temporaryDirectory.appending(path: "tracker opencode \(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: other) }
    try desk.talk("a")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    for name in ["opencode.db", "opencode.db-wal"] + (hasSharedMemory ? ["opencode.db-shm"] : []) { try FileManager.default.copyItem(at: desk.data.appending(path: name), to: other.appending(path: name)) }
    func contents() throws -> [String: Data] {
        try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: other.path).map { ($0, try Data(contentsOf: other.appending(path: $0))) })
    }
    let before = try contents()
    let sessions = OpenCodeSessions(home: other, dataDirectory: other)
    if hasSharedMemory {
        #expect(try sessions.read(terminals: [], now: at(100)).map(\.facts.sessionID) == ["opencode:ses_a"])
    } else {
        #expect(throws: (any Error).self) { try sessions.read(terminals: [], now: at(100)) }
    }
    #expect(try contents() == before)
}

@Test func anOpenCodeThatHasEndedNeedsNoNewFiles() throws {
    let desk = try Desk()
    try desk.talk("a")
    try desk.run("PRAGMA wal_checkpoint(TRUNCATE)")
    desk.close()
    for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: desk.database.path + suffix) }
    #expect(try desk.states() == ["a closed -"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.data.path).sorted() == ["log", "opencode.db"])
    try desk.open()
    try desk.talk("b")
    #expect(try desk.states() == ["a closed -", "b closed -"])
}

@Test func aWholeLineOfTheLogIsReadOnce() throws {
    let desk = try Desk()
    try desk.begin("r1", 1)
    var log = OpenCodeLog()
    try log.read(desk.log)
    #expect(log.runs.keys.sorted() == ["r1"])
    try desk.prompt("r1", 3, in: "a")
    try desk.begin("r1", 4, folder: "/w/two")
    try log.read(desk.log)
    #expect(log.runs["r1"]?.used == ["ses_a": at(3)] && log.runs["r1"]?.folder == "/w/one")
    // A new file in its place.
    try FileManager.default.removeItem(at: desk.log)
    try desk.begin("r2", 1, folder: #""/w/with space""#)
    try log.read(desk.log)
    #expect(log.runs.mapValues(\.folder) == ["r2": "/w/with space"])
}

@Test func anotherOpenCodeDatabaseCannotClaimALocalSession() throws {
    let desk = try Desk()
    try desk.talk("a", from: -500)
    let local = terminal(7, "-s", "ses_a")
    #expect(try desk.states([local]) == ["a 7 idle"])
    for env in [["OPENCODE_DB": "/another.db"], ["XDG_DATA_HOME": "/another/home"]] {
        let process = ClaudeProcess(environment: env, tty: "ttys7", isForeground: true, startedAt: at(0))
        let other = AgentProcess(pid: 7, agent: local.agent, arguments: local.arguments, folder: local.folder, process: process)
        #expect(try desk.read([other]).allSatisfy { $0.pid == nil })
    }
}
#endif
