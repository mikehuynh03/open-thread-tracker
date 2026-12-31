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
            INSERT OR REPLACE INTO orchestration_v2_projection_threads VALUES ('\(thread)', '\(isActive ? "p-" + session : "p-other")', \(archived ? "'x'" : "NULL"), \(deleted ? "'x'" : "NULL"), '\(more)');
            INSERT OR REPLACE INTO orchestration_v2_projection_provider_threads VALUES ('p-\(session)', '\(thread)', '\(driver)', '\(text(used))', '{"nativeThreadRef":{"nativeId":"\(session)"}}');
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
