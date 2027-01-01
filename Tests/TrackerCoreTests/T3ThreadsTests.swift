import Foundation
import Testing
@testable import TrackerCore
#if canImport(SQLite3)
import SQLite3
#else
import SwiftToolchainCSQLite
#endif

private let noon = Date(timeIntervalSince1970: 1_772_452_800)
private func text(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

/// T3's folder with the two tables that count, in the shape T3 0.1.18 gives them.
struct T3Desk {
    let home = FileManager.default.temporaryDirectory.appending(path: "tracker t3 \(UUID().uuidString)")
    var database: URL { home.appending(path: "userdata/statev2.sqlite") }

    init() throws {
        try FileManager.default.createDirectory(at: home.appending(path: "userdata"), withIntermediateDirectories: true)
        try Data("env-1\n".utf8).write(to: home.appending(path: "userdata/environment-id"))
        try run("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT PRIMARY KEY, active_provider_thread_id TEXT, archived_at TEXT, deleted_at TEXT, payload_json TEXT NOT NULL);
            CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id TEXT PRIMARY KEY, thread_id TEXT, driver TEXT, updated_at TEXT NOT NULL, payload_json TEXT NOT NULL);
            """)
    }

    func run(_ sql: String) throws {
        let connection = try connect()
        defer { sqlite3_close(connection) }
        try #require(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
    }

    func connect() throws -> OpaquePointer {
        var connection: OpaquePointer?
        try #require(sqlite3_open(database.path, &connection) == SQLITE_OK)
        return try #require(connection)
    }

    /// A thread, and the Claude session in it. `more` goes into what T3 writes about the thread.
    func add(_ session: String, thread: String? = nil, driver: String = "claudeAgent", isActive: Bool = true, used: Date = noon, archived: Bool = false, deleted: Bool = false, _ more: String = "{}") throws {
        let thread = thread ?? "mcp:\(session)"
        try run("""
            INSERT OR REPLACE INTO orchestration_v2_projection_threads (thread_id, active_provider_thread_id, archived_at, deleted_at, payload_json) VALUES ('\(thread)', '\(isActive ? "p-" + session : "p-other")', \(archived ? "'x'" : "NULL"), \(deleted ? "'x'" : "NULL"), '\(more)');
            INSERT OR REPLACE INTO orchestration_v2_projection_provider_threads (provider_thread_id, thread_id, driver, updated_at, payload_json) VALUES ('p-\(session)', '\(thread)', '\(driver)', '\(text(used))', '{"nativeThreadRef":{"nativeId":"\(session)"}}');
            """)
    }
}

private extension T3Thread {
    func isOpen(_ date: Date) -> Bool { open?.contains(date) == true }
}

@Test func aThreadHasALinkOfItsOwn() throws {
    let desk = try T3Desk()
    try desk.add("a", thread: "mcp:1/2 3")
    #expect(T3Threads(home: desk.home).all()["a"]?.link.absoluteString == "t3code://threads/env-1/mcp%3A1%2F2%203")
}

@Test func aStoppedServerNeedsNoNewFiles() throws {
    let desk = try T3Desk()
    try desk.add("a")
    try desk.run("PRAGMA wal_checkpoint(TRUNCATE)")
    for suffix in ["-wal", "-shm"] where FileManager.default.fileExists(atPath: desk.database.path + suffix) {
        try FileManager.default.removeItem(atPath: desk.database.path + suffix)
    }
    #expect(T3Threads(home: desk.home).all().keys.sorted() == ["a"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.database.deletingLastPathComponent().path).sorted() == ["environment-id", "statev2.sqlite"])
}

@Test func anOldForkCannotHideTheThreadHeWentOnWith() throws {
    let desk = try T3Desk()
    try desk.add("a", thread: "plums")
    try desk.add("b", thread: "old", used: noon.addingTimeInterval(-8 * 24 * 3600))
    try desk.run(#"UPDATE orchestration_v2_projection_provider_threads SET payload_json = '{"nativeThreadRef":{"nativeId":"a"}}' WHERE provider_thread_id = 'p-b'"#)
    let thread = try #require(T3Threads(home: desk.home).all()["a"])
    #expect(thread.isOpen(noon))
    #expect(thread.link.lastPathComponent == "plums")
}

@Test func aThreadKnowsWhenHeLastLookedAtIt() throws {
    let desk = try T3Desk()
    try desk.add("a", #"{"lastVisitedAt":"\#(text(noon))"}"#)
    try desk.add("b")
    let threads = T3Threads(home: desk.home).all()
    #expect(threads["a"]?.seenAt == noon)
    #expect(try #require(threads["b"]).seenAt == nil)
}

@Test func aThreadIsOpenForAWeekAfterItsLastTurn() throws {
    let desk = try T3Desk()
    try desk.add("a")
    let thread = try #require(T3Threads(home: desk.home).all()["a"])
    #expect(thread.isOpen(noon) && thread.isOpen(noon.addingTimeInterval(6.9 * 24 * 3600)))
    #expect(!thread.isOpen(noon.addingTimeInterval(7.1 * 24 * 3600)))
}

@Test func whatHeSettledArchivedOrLeftBehindIsNotOpen() throws {
    let desk = try T3Desk()
    try desk.add("settled", #"{"settledOverride":"settled"}"#)
    try desk.add("active", #"{"settledOverride":"active"}"#)
    try desk.add("archived", archived: true)
    try desk.add("before", isActive: false)
    let threads = T3Threads(home: desk.home).all()
    #expect(threads.count == 4)
    #expect(threads.filter { $0.value.isOpen(noon) }.keys.sorted() == ["active"])
}

@Test func aSnoozedThreadComesBackByItself() throws {
    let desk = try T3Desk()
    try desk.add("a", #"{"snoozedUntil":"\#(text(noon.addingTimeInterval(3600)))"}"#)
    try desk.add("b", #"{"snoozedUntil":"9999-12-31T23:59:59.000Z"}"#)
    let threads = T3Threads(home: desk.home).all()
    #expect(threads["a"]?.isOpen(noon) == false && threads["a"]?.isOpen(noon.addingTimeInterval(3601)) == true)
    #expect(threads["b"]?.isOpen(noon) == false)
}

@Test func whatT3KeepsOutOfItsOwnListIsNotAThread() throws {
    let desk = try T3Desk()
    try desk.add("own")
    try desk.add("codex", driver: "codex")
    try desk.add("deleted", deleted: true)
    try desk.add("subagent", #"{"lineage":{"relationshipToParent":"subagent"}}"#)
    try desk.add("side", #"{"lineage":{"sideChat":true}}"#)
    try desk.add("step", #"{"lineage":{"workflowStep":true}}"#)
    try desk.add("elsewhere", #"{"delegatedFrom":{"threadId":"x"}}"#)
    try desk.add("moved", #"{"handoff":{"state":"departed"}}"#)
    #expect(T3Threads(home: desk.home).all().keys.sorted() == ["own"])
}

@Test func t3sFileIsReadAgainWhenItChanged() throws {
    let desk = try T3Desk()
    try desk.add("a")
    let threads = T3Threads(home: desk.home)
    #expect(threads.all().count == 1)
    try desk.add("b")
    #expect(threads.all().count == 2)
}

@Test func theLinkFollowsTheEnvironmentEvenWhenTheListHasNotChanged() throws {
    let desk = try T3Desk()
    try desk.add("a", thread: "plums")
    let file = desk.home.appending(path: "userdata/environment-id")
    try FileManager.default.removeItem(at: file)
    let threads = T3Threads(home: desk.home)
    #expect(threads.all().isEmpty)
    for name in ["one", "another"] {
        try Data(name.utf8).write(to: file)
        #expect(threads.all()["a"]?.link.absoluteString == "t3code://threads/\(name)/plums")
    }
}

@Test func anUnfinishedEnvironmentKeepsTheLastGoodList() throws {
    let desk = try T3Desk()
    try desk.add("a")
    let threads = T3Threads(home: desk.home)
    let before = threads.all()
    let file = desk.home.appending(path: "userdata/environment-id")
    try Data().write(to: file)
    try desk.add("b")
    #expect(threads.all() == before)
    try FileManager.default.removeItem(at: file)
    try desk.add("c")
    #expect(threads.all() == before)
    try Data("env-1".utf8).write(to: file)
    #expect(threads.all().count == 3)
}

@Test func aBadRowDoesNotCloseTheOtherThreads() throws {
    let desk = try T3Desk()
    try desk.add("a")
    let threads = T3Threads(home: desk.home)
    #expect(threads.all().keys.sorted() == ["a"])
    try desk.add("b", "{")
    #expect(threads.all().keys.sorted() == ["a"])
    try desk.add("b")
    #expect(threads.all().count == 2)
}

/// T3 leaves its newest changes in a file beside the database while it runs, and none of them are lost on the way.
@Test func whatARunningT3HasJustWrittenCounts() throws {
    let desk = try T3Desk()
    let server = try desk.connect()
    defer { sqlite3_close(server) }
    let threads = T3Threads(home: desk.home)
    #expect(threads.all().isEmpty)
    try #require(sqlite3_exec(server, """
        INSERT INTO orchestration_v2_projection_threads VALUES ('t', 'p', NULL, NULL, '{}');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('p', 't', 'claudeAgent', '\(text(noon))', '{"nativeThreadRef":{"nativeId":"a"}}');
        """, nil, nil, nil) == SQLITE_OK)
    #expect(FileManager.default.fileExists(atPath: desk.database.path + "-wal"))
    #expect(threads.all().keys.sorted() == ["a"])

    // After a crash the log can be all that is left beside the database.
    let other = try T3Desk()
    let log = URL(filePath: other.database.path + "-wal")
    let shared = other.database.path + "-shm"
    if FileManager.default.fileExists(atPath: shared) { try FileManager.default.removeItem(atPath: shared) }
    try Data(contentsOf: desk.database).write(to: other.database)
    try Data(contentsOf: URL(filePath: desk.database.path + "-wal")).write(to: log)
    #expect(T3Threads(home: other.home).all().keys.sorted() == ["a"])
    #expect(!FileManager.default.fileExists(atPath: shared))
}

@Test func withoutT3OrWithAnotherShapeOfItThereAreNoThreads() throws {
    let absent = T3Threads(home: URL(filePath: "/no/such/folder"))
    #expect(absent.all().isEmpty)
    #expect(absent.current() == [:])
    let desk = try T3Desk()
    try desk.add("a")
    let threads = T3Threads(home: desk.home)
    #expect(threads.all().count == 1)
    try desk.run("ALTER TABLE orchestration_v2_projection_threads RENAME TO threads_v3")
    #expect(threads.all().isEmpty)
}

@Test func aFileThatCannotBeReadRightNowKeepsTheLastAnswer() throws {
    let desk = try T3Desk()
    try desk.add("a")
    let threads = T3Threads(home: desk.home)
    #expect(threads.all().count == 1)
    let good = try Data(contentsOf: desk.database)
    try Data("not a database, only for a moment".utf8).write(to: desk.database)
    #expect(threads.all().count == 1)
    try good.write(to: desk.database)
    try desk.add("b")
    #expect(threads.all().count == 2)
}

@Test(.enabled(if: canForbid)) func aFolderHeMayNotReadRightNowKeepsTheLastAnswer() throws {
    let desk = try T3Desk()
    try desk.add("a")
    let threads = T3Threads(home: desk.home), folder = desk.home.appending(path: "userdata").path
    #expect(threads.all().count == 1)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
    #expect(threads.current() == nil, "that isn't the same as no T3")
    #expect(threads.all().count == 1)
}

// MARK: Codex

extension T3Desk {
    /// What only the other agents' threads need.
    func addTables() throws {
        try run("""
            ALTER TABLE orchestration_v2_projection_threads ADD COLUMN project_id TEXT DEFAULT 'garden';
            ALTER TABLE orchestration_v2_projection_threads ADD COLUMN title TEXT DEFAULT 'Water the ferns';
            ALTER TABLE orchestration_v2_projection_threads ADD COLUMN created_at TEXT DEFAULT '\(text(noon.addingTimeInterval(-600)))';
            ALTER TABLE orchestration_v2_projection_provider_threads ADD COLUMN provider_session_id TEXT;
            CREATE TABLE orchestration_v2_projection_provider_sessions (provider_session_id TEXT PRIMARY KEY, payload_json TEXT NOT NULL);
            CREATE TABLE orchestration_v2_projection_messages (message_id TEXT PRIMARY KEY, thread_id TEXT NOT NULL, run_id TEXT, role TEXT NOT NULL, streaming INTEGER NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, payload_json TEXT NOT NULL);
            CREATE TABLE orchestration_v2_projection_runs (run_id TEXT PRIMARY KEY, thread_id TEXT NOT NULL, ordinal INTEGER NOT NULL, status TEXT NOT NULL, requested_at TEXT NOT NULL, payload_json TEXT NOT NULL);
            CREATE TABLE orchestration_v2_projection_runtime_requests (runtime_request_id TEXT PRIMARY KEY, thread_id TEXT NOT NULL, kind TEXT NOT NULL, status TEXT NOT NULL, created_at TEXT NOT NULL);
            CREATE TABLE projection_projects (project_id TEXT PRIMARY KEY, workspace_root TEXT NOT NULL);
            INSERT INTO projection_projects VALUES ('garden', '/garden');
            """)
    }

    /// `minute` counts from noon. A message by nobody is the agent's own.
    func say(_ words: String, by author: String? = nil, in thread: String, run: Int, minute: Double, streaming: Bool = false) throws {
        let at = text(noon.addingTimeInterval(minute * 60)), role = author == nil ? "assistant" : "user"
        try self.run("""
            INSERT INTO orchestration_v2_projection_messages VALUES ('m\(minute)-\(thread)', '\(thread)', 'r\(run)-\(thread)', '\(role)', \(streaming ? 1 : 0), '\(at)', '\(at)', '{"text":"\(words)","createdBy":"\(author ?? "agent")"}')
            """)
    }

    func turn(_ number: Int, _ status: String, in thread: String, minute: Double) throws {
        try run("""
            INSERT OR REPLACE INTO orchestration_v2_projection_runs VALUES ('r\(number)-\(thread)', '\(thread)', \(number), '\(status)', '\(text(noon))', '{"startedAt":"\(text(noon.addingTimeInterval(minute * 60)))"}')
            """)
    }
}

private let question = "Two beds are dry.\\nFor you: Water both? (Yes / No)"

@Test func aCodexThreadHasEverythingACardNeeds() throws {
    let desk = try T3Desk()
    try desk.addTables()
    try desk.add("native-1", thread: "mcp:ferns", driver: "codex", #"{"lastVisitedAt":"\#(text(noon))"}"#)
    try desk.turn(1, "completed", in: "mcp:ferns", minute: 1)
    try desk.say("Look at the ferns", by: "user", in: "mcp:ferns", run: 1, minute: 1)
    try desk.say(question, in: "mcp:ferns", run: 1, minute: 2)
    try desk.add("claude-1")

    let threads = T3Threads(home: desk.home), found = threads.others(now: noon)
    let (facts, live) = try #require(found.sessions.first)
    #expect(found.sessions.count == 1)
    #expect(found.nativeIDs == ["native-1"])
    #expect(facts.sessionID == "codex:t3:mcp:ferns")
    #expect(facts.agent == Agent(id: "codex", name: "Codex"))
    #expect(facts.isInT3)
    #expect(facts.title == "Water the ferns")
    #expect(facts.cwd == "/garden")
    #expect(facts.firstPrompt == "Look at the ferns")
    #expect(facts.startedAt == noon.addingTimeInterval(-600))
    #expect(facts.lastHumanAt == noon.addingTimeInterval(60))
    #expect(facts.lastMessageAt == noon.addingTimeInterval(120))
    #expect(facts.lastReply == Reply(id: "m2.0-mcp:ferns", at: noon.addingTimeInterval(120), forYou: .ask(question: "Water both?", answers: ["Yes", "No"])))
    #expect(facts.turnStartedAt == nil)
    #expect(live.sessionID == facts.sessionID && live.status == .idle && live.codexNativeID == "native-1")
    #expect(live.otherApp?.link?.absoluteString == "t3code://threads/env-1/mcp%3Aferns")
    #expect(live.otherApp?.seenAt == noon)
    #expect(threads.all(now: noon).keys.sorted() == ["claude-1"])
}

@Test func theFolderIsTheWorktreeThenTheProcessThenTheProject() throws {
    let desk = try T3Desk()
    try desk.addTables()
    try desk.run(#"INSERT INTO orchestration_v2_projection_provider_sessions VALUES ('s', '{"cwd":"/shed"}')"#)
    try desk.add("a", thread: "1", driver: "codex", #"{"worktreePath":"/pond"}"#)
    try desk.add("b", thread: "2", driver: "codex")
    try desk.run("UPDATE orchestration_v2_projection_provider_threads SET provider_session_id = 's'")
    try desk.add("c", thread: "3", driver: "codex")
    let found = T3Threads(home: desk.home).others(now: noon).sessions.map(\.facts).sorted { $0.sessionID < $1.sessionID }
    #expect(found.map(\.cwd) == ["/pond", "/shed", "/garden"])
}

@Test func aRunningThreadKnowsSinceWhenAndAsksNothingYet() throws {
    let desk = try T3Desk()
    try desk.addTables()
    try desk.add("a", thread: "ferns", driver: "codex")
    try desk.turn(1, "completed", in: "ferns", minute: 1)
    try desk.turn(2, "running", in: "ferns", minute: 3)
    try desk.say(question, in: "ferns", run: 2, minute: 4)
    try desk.say("half a", in: "ferns", run: 2, minute: 5, streaming: true)
    let (facts, live) = try #require(T3Threads(home: desk.home).others(now: noon).sessions.first)
    #expect(live.status == .busy)
    #expect(facts.turnStartedAt == noon.addingTimeInterval(180))
    #expect(facts.lastReply == Reply(id: "m4.0-ferns", at: noon.addingTimeInterval(240), forYou: nil))
}

@Test func anOpenRequestWaitsForHimAndAnAnsweredOneDoesNot() throws {
    let desk = try T3Desk()
    try desk.addTables()
    try desk.add("a", thread: "ferns", driver: "codex")
    try desk.turn(1, "waiting", in: "ferns", minute: 1)
    try desk.run("INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('q', 'ferns', 'command', 'pending', '\(text(noon))')")
    let threads = T3Threads(home: desk.home)
    #expect(threads.others(now: noon).sessions.first?.live.status == .waiting)
    #expect(threads.others(now: noon).sessions.first?.live.waitingFor == "command")
    try desk.run("UPDATE orchestration_v2_projection_runtime_requests SET status = 'resolved, and a little longer'")
    #expect(threads.others(now: noon).sessions.first?.live.status == .busy)
}
