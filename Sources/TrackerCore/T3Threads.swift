import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import SwiftToolchainCSQLite
#endif
import Synchronization

/// A Claude session that T3 Code keeps as one of its threads.
public struct T3Thread: Equatable, Sendable {
    /// T3's own link to the thread.
    public let link: URL
    /// From the end of a snooze to a week after its last turn. Nil when he settled or archived it, or when the thread went on in another session.
    let open: Range<Date>?
}

/// T3 Code's own list of its threads. Read only.
/// T3 ends a Claude that has been idle for two minutes and starts it again with the next message, so only this list knows what is open there.
public final class T3Threads: Sendable {
    private struct Known {
        var stamps: [Refresher.Stamp?] = []
        var threads: [String: T3Thread] = [:]
    }
    private let folder: URL
    private let known = Mutex(Known())

    /// Where T3 keeps its data, by its own rule.
    public static var home: URL { ProcessInfo.processInfo.environment["T3CODE_HOME"].map { URL(filePath: $0) } ?? URL.homeDirectory.appending(path: ".t3") }

    public init(home: URL) { folder = home.appending(path: "userdata") }

    /// By Claude's session id. Empty without T3, or when a newer T3 keeps its threads another way.
    public func all() -> [String: T3Thread] {
        current() ?? known.withLock { $0.threads }
    }

    /// The row can keep the last list. A click needs to know who owns the session now.
    func current() -> [String: T3Thread]? {
        let database = folder.appending(path: "statev2.sqlite")
        return known.withLock { known in
            guard let stamp = Refresher.Stamp(database) else { return FileManager.default.fileExists(atPath: database.path) ? nil : [:] }
            let log = URL(filePath: database.path + "-wal"), id = folder.appending(path: "environment-id")
            let stamps = [stamp, Refresher.Stamp(log), Refresher.Stamp(id)]
            if stamps == known.stamps { return known.threads }
            guard let environment = try? String(contentsOf: id, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
                  !environment.isEmpty else { return nil }

            // Even a read-only SQLite connection can create shared memory and hold up a checkpoint.
            let files = FileManager.default
            do {
                let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
                try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                defer { try? files.removeItem(at: folder) }
                let copy = folder.appending(path: database.lastPathComponent)
                try files.copyItem(at: database, to: copy)
                if stamps[1] != nil { try files.copyItem(at: log, to: folder.appending(path: log.lastPathComponent)) }
                // T3 may have written between the two copies.
                guard stamps == [database, log, id].map(Refresher.Stamp.init),
                      let threads = read(copy, isInUse: stamps[1] != nil, environment: environment) else { return nil }
                known = Known(stamps: stamps, threads: threads)
                return threads
            } catch { return nil }
        }
    }

    /// Nil when it can't be read right now. Then the last answer stands, because a session left out looks closed.
    private func read(_ database: URL, isInUse: Bool, environment: String) -> [String: T3Thread]? {
        var connection: OpaquePointer?, rows: OpaquePointer?
        defer {
            sqlite3_finalize(rows)
            sqlite3_close(connection)
        }
        // SQLite can't open one for reading after T3 has ended, unless it is told that nobody writes to it.
        let address = database.absoluteString + (isInUse ? "" : "?immutable=1")
        guard sqlite3_open_v2(address, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return nil }
        // Missing tables or columns fail here. Bad JSON fails later, while reading a row.
        guard sqlite3_prepare_v2(connection, Self.query, -1, &rows, nil) == SQLITE_OK else { return sqlite3_errcode(connection) == SQLITE_ERROR ? [:] : nil }
        func text(_ column: Int32) -> String? { sqlite3_column_text(rows, column).map { String(cString: $0) } }

        var threads: [String: T3Thread] = [:]
        while true {
            switch sqlite3_step(rows) {
            case SQLITE_DONE: return threads
            case SQLITE_ROW:
                guard let session = text(0), let thread = text(1), let link = link(to: thread, in: environment) else { continue }
                let from = time(text(3)) ?? .distantPast, until = time(text(2))?.addingTimeInterval(7 * 24 * 3600) ?? .distantPast
                let isOpen = sqlite3_column_int(rows, 4) == 1 && from < until
                // After a fork, prefer the active thread with the latest turn.
                if threads[session] == nil || isOpen && until > (threads[session]?.open?.upperBound ?? .distantPast) {
                    threads[session] = T3Thread(link: link, open: isOpen ? from..<until : nil)
                }
            default: return nil
            }
        }
    }

    /// The last conditions are the ones T3 has for its own search.
    private static let query = """
        SELECT json_extract(session.payload_json, '$.nativeThreadRef.nativeId'), thread.thread_id, session.updated_at, json_extract(thread.payload_json, '$.snoozedUntil'),
            session.provider_thread_id IS thread.active_provider_thread_id AND thread.archived_at IS NULL AND json_extract(thread.payload_json, '$.settledOverride') IS NOT 'settled'
        FROM orchestration_v2_projection_provider_threads AS session JOIN orchestration_v2_projection_threads AS thread USING (thread_id)
        WHERE session.driver = 'claudeAgent' AND thread.deleted_at IS NULL
            AND json_extract(thread.payload_json, '$.lineage.relationshipToParent') IS NOT 'subagent'
            AND json_extract(thread.payload_json, '$.lineage.sideChat') IS NOT 1 AND json_extract(thread.payload_json, '$.lineage.workflowStep') IS NOT 1
            AND json_type(thread.payload_json, '$.delegatedFrom') IS NOT 'object' AND json_extract(thread.payload_json, '$.handoff.state') IS NOT 'departed'
        """

    private func link(to thread: String, in environment: String) -> URL? {
        // Their ids can hold a colon, and nothing in one may lead elsewhere.
        let parts = [environment, thread].compactMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) }
        return URL(string: "t3code://threads/" + parts.joined(separator: "/"))
    }
}
