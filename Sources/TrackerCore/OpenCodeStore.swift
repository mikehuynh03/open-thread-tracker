import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import SwiftToolchainCSQLite
#endif

/// One look into OpenCode's database, as it was at one moment.
/// The file can hold gigabytes, so it is read in place. `readonly_shm` keeps SQLite from writing anything beside it, also the marks that readers leave there.
final class OpenCodeStore {
    struct Row: Equatable {
        let id, project, folder, title: String
        let isChild, isArchived: Bool
        let createdAt, updatedAt: Date
        /// What he undid begins at this message. It stays in the file until he writes again.
        let undoneFrom: String?
    }

    struct Message: Equatable {
        let id, role, finish: String
        let createdAt, updatedAt: Date
        let completedAt: Date?
        let isFailed, isSummary: Bool

        /// OpenCode goes on by itself after these two. One that failed or was stopped has an end as well.
        var isLast: Bool { role == "assistant" && (isFailed || completedAt != nil && !["tool-calls", "unknown"].contains(finish)) }
    }

    struct Tool: Equatable {
        let name: String
        let createdAt, updatedAt: Date
        /// The session of the subagent it waits for.
        let child: String?
    }

    private let connection: OpaquePointer?
    private static let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// `hasLog` is whether there is a `-wal` file. Without one nobody has the database open, and SQLite must be told.
    init(_ file: URL, hasLog: Bool) throws {
        var opened: OpaquePointer?
        let address = file.absoluteString + (hasLog ? "?readonly_shm=1" : "?immutable=1")
        let result = sqlite3_open_v2(address, &opened, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        connection = opened
        guard result == SQLITE_OK, sqlite3_busy_timeout(opened, 100) == SQLITE_OK, sqlite3_exec(opened, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw LiveSessionsError.unreadable }
    }

    deinit { sqlite3_close_v2(connection) }

    // MARK: Reading

    /// Goes on until `row` says false.
    private func each(_ sql: String, _ values: [String] = [], _ row: (OpaquePointer?) throws -> Bool) throws {
        var rows: OpaquePointer?
        defer { sqlite3_finalize(rows) }
        guard sqlite3_prepare_v2(connection, sql, -1, &rows, nil) == SQLITE_OK else { throw LiveSessionsError.unreadable }
        for (index, value) in values.enumerated() { sqlite3_bind_text(rows, Int32(index + 1), value, -1, Self.copied) }
        while true {
            switch sqlite3_step(rows) {
            case SQLITE_ROW: if try !row(rows) { return }
            case SQLITE_DONE: return
            default: throw LiveSessionsError.unreadable
            }
        }
    }

    private static let columns = """
        id, project_id, directory, title, parent_id IS NOT NULL, time_archived IS NOT NULL, time_created, time_updated,
            CASE WHEN json_valid(revert) THEN json_extract(revert, '$.messageID') END
        """

    private func row(_ rows: OpaquePointer?) -> Row {
        Row(id: text(rows, 0) ?? "", project: text(rows, 1) ?? "", folder: plainPath(text(rows, 2) ?? ""), title: text(rows, 3) ?? "", isChild: sqlite3_column_int(rows, 4) != 0,
            isArchived: sqlite3_column_int(rows, 5) != 0, createdAt: date(rows, 6) ?? .distantPast, updatedAt: date(rows, 7) ?? .distantPast,
            undoneFrom: text(rows, 8))
    }

    /// His own sessions that changed since then, the newest first.
    func sessions(since date: Date, limit: Int) throws -> [Row] {
        var found: [Row] = []
        let sql = "SELECT \(Self.columns) FROM session WHERE parent_id IS NULL AND time_updated >= \(Int64(date.timeIntervalSince1970 * 1000)) ORDER BY time_updated DESC, id LIMIT \(limit)"
        try each(sql) {
            found.append(row($0))
            return true
        }
        return found
    }

    func session(_ id: String) throws -> Row? {
        var found: Row?
        try each("SELECT \(Self.columns) FROM session WHERE id = ?", [id]) {
            found = row($0)
            return false
        }
        return found
    }

    /// The projects a folder can belong to. One outside of any repo is in the project of `/`.
    func projects(around folder: String) throws -> Set<String> {
        var found: Set<String> = [], everywhere: Set<String> = []
        let inside = folders(in: folder)
        try each("SELECT id, worktree FROM project UNION SELECT project_id, directory FROM project_directory UNION SELECT project.id, sandbox.value FROM project, json_each(CASE WHEN json_valid(sandboxes) THEN sandboxes ELSE '[]' END) AS sandbox") {
            guard let id = text($0, 0), let path = text($0, 1) else { return true }
            let parts = folders(in: path)
            if parts.isEmpty { everywhere.insert(id) } else if inside.starts(with: parts, by: isSameFolder) { found.insert(id) }
            return true
        }
        // A folder can have had sessions before it became a repo.
        try each("SELECT DISTINCT project_id FROM session WHERE directory = ?", [folder]) {
            text($0, 0).map { _ = found.insert($0) }
            return true
        }
        return found.isEmpty ? everywhere : found
    }

    /// From the newest to the oldest, or the other way around.
    func messages(of session: Row, isForward: Bool = false, _ body: (Message) throws -> Bool) throws {
        let way = isForward ? "ASC" : "DESC"
        let sql = """
            SELECT id, json_extract(data, '$.role'), json_extract(data, '$.finish'), time_created, time_updated, json_extract(data, '$.time.completed'),
                json_type(data, '$.error') = 'object', json_type(data, '$.summary') = 'true'
            FROM message WHERE session_id = ?1 AND id < ?2 ORDER BY time_created \(way), id \(way)
            """
        try each(sql, [session.id, session.undoneFrom ?? "n"]) {
            try body(Message(id: text($0, 0) ?? "", role: text($0, 1) ?? "", finish: text($0, 2) ?? "", createdAt: date($0, 3) ?? .distantPast, updatedAt: date($0, 4) ?? .distantPast,
                             completedAt: date($0, 5), isFailed: sqlite3_column_int($0, 6) != 0, isSummary: sqlite3_column_int($0, 7) != 0))
        }
    }

    func lastMessage(of session: Row) throws -> Message? {
        var last: Message?
        try messages(of: session) {
            last = $0
            return false
        }
        return last
    }

    /// Nil when nobody wrote it: OpenCode adds words of its own, and messages with nothing else. A picture alone is a message too.
    func words(of message: Message) throws -> String? {
        var words: [String] = [], hasFile = false
        try each("SELECT json_extract(data, '$.type'), json_extract(data, '$.text') FROM part WHERE message_id = ? AND json_extract(data, '$.synthetic') IS NOT 1 AND json_extract(data, '$.ignored') IS NOT 1 ORDER BY id", [message.id]) {
            switch text($0, 0) {
            case "text": words.append(text($0, 1) ?? "")
            case "file": hasFile = true
            default: break
            }
            return true
        }
        let all = words.joined(separator: "\n")
        return all.allSatisfy(\.isWhitespace) && !hasFile ? nil : all
    }

    /// The tools that haven't ended.
    func openTools(of message: Message) throws -> [Tool] {
        var tools: [Tool] = []
        try each("SELECT json_extract(data, '$.tool'), time_created, time_updated, json_extract(data, '$.state.metadata.sessionId') FROM part WHERE message_id = ? AND json_extract(data, '$.type') = 'tool' AND json_extract(data, '$.state.status') IN ('pending', 'running') ORDER BY id", [message.id]) {
            tools.append(Tool(name: text($0, 0) ?? "", createdAt: date($0, 1) ?? .distantPast, updatedAt: date($0, 2) ?? .distantPast, child: text($0, 3)))
            return true
        }
        return tools
    }
}

private func text(_ rows: OpaquePointer?, _ column: Int32) -> String? { sqlite3_column_text(rows, column).map { String(cString: $0) } }

/// OpenCode counts in milliseconds since 1970.
private func date(_ rows: OpaquePointer?, _ column: Int32) -> Date? {
    sqlite3_column_type(rows, column) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: Double(sqlite3_column_int64(rows, column)) / 1000)
}
