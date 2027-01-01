import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import SwiftToolchainCSQLite
#endif
import Dispatch
import Synchronization

/// A Claude session that T3 Code keeps as one of its threads.
public struct T3Thread: Equatable, Sendable {
    /// T3's own link to the thread.
    public let link: URL
    /// From the end of a snooze to a week after its last turn. Nil when he settled or archived it, or when the thread went on in another session.
    let open: Range<Date>?
    /// When he last looked at the thread. T3 writes it also when a turn ends in the thread he has open.
    public internal(set) var seenAt: Date?
}

/// T3 Code's own list of its threads. Read only.
/// T3 ends a Claude that has been idle for two minutes and starts it again with the next message, so only this list knows what is open there.
public final class T3Threads: Sendable {
    private struct List<Value> {
        var stamps: [Refresher.Stamp?] = []
        let value: Value
    }
    private struct Known {
        var threads: [String: [T3Thread]] = [:]

        // A snooze can end without T3 writing anything.
        func preferred(at now: Date) -> [String: T3Thread] {
            threads.compactMapValues { forks in
                forks.max { one, other in
                    let first = one.open?.contains(now) == true, second = other.open?.contains(now) == true
                    if first != second { return second }
                    return (one.open?.upperBound ?? .distantPast) < (other.open?.upperBound ?? .distantPast)
                }
            }
        }
    }
    /// Codex sessions have separate native and T3 identities.
    private struct Others {
        var sessions: [(open: Range<Date>, facts: Facts, live: Live, native: String?)] = []
        var nativeIDs: Set<String> = []
        /// The ids of all of them, open or not.
        var ids: Set<String> = []
    }
    private final class Snapshot: Sendable {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let stamps: [Refresher.Stamp?]
        let environment: String

        init(stamps: [Refresher.Stamp?], id: URL) throws {
            self.stamps = stamps
            environment = try String(contentsOf: id, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !environment.isEmpty else { throw LiveSessionsError.unreadable }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }

        deinit { try? FileManager.default.removeItem(at: folder) }
    }
    private let pending = Mutex<Snapshot?>(nil)
    private let folder: URL
    private let copyFile: @Sendable (URL, URL) throws -> Void
    private let known = Mutex(List(value: Known()))
    private let other = Mutex(OtherAgents.Source<List<Others>>("T3"))

    /// Where T3 keeps its data, by its own rule.
    public static var home: URL { ProcessInfo.processInfo.environment["T3CODE_HOME"].map { URL(filePath: $0) } ?? URL.homeDirectory.appending(path: ".t3") }

    public convenience init(home: URL) {
        self.init(home: home) { try FileManager.default.copyItem(at: $0, to: $1) }
    }

    init(home: URL, copyFile: @escaping @Sendable (URL, URL) throws -> Void) {
        folder = home.appending(path: "userdata")
        self.copyFile = copyFile
    }

    /// By Claude's session id. Empty without T3, or when a newer T3 keeps its threads another way.
    public func all(now: Date = .now) -> [String: T3Thread] {
        current(now: now) ?? known.withLock { $0.value.preferred(at: now) }
    }

    /// The native IDs also cover closed threads, so the CLI cannot resume one owned by T3.
    /// `known` has the ids of every thread that may open again, or is nil when some may be missing.
    func others(now: Date, uptime: Double = ProcessInfo.processInfo.systemUptime) -> (sessions: [(facts: Facts, live: Live)], nativeIDs: Set<String>, codexIDs: [String: String], known: Set<String>?) {
        other.withLock { source in
            let last = source.last
            let isRead = source.read(at: uptime) {
                guard let list = read(last, empty: Others(), query: { readOthers($0, $1, now: now) }) else { throw LiveSessionsError.unreadable }
                return list
            }
            let sessions = (source.current(at: uptime)?.value.sessions ?? []).filter { $0.open.contains(now) }
            // Forks can share a native id. Only a single open thread can claim its pictures.
            var codexIDs: [String: String] = [:]
            for group in Dictionary(grouping: sessions, by: \.native).values where group.count == 1 {
                let one = group[0]
                if one.facts.agent?.id == "codex", let native = one.native { codexIDs[one.facts.sessionID] = native }
            }
            // Even an old native id keeps the same session from appearing again as closed.
            return (sessions.map { ($0.facts, $0.live) }, source.last?.value.nativeIDs ?? [], codexIDs, isRead ? source.last?.value.ids : nil)
        }
    }

    /// The row can keep the last list. A click needs to know who owns the session now.
    func current(now: Date = .now) -> [String: T3Thread]? {
        known.withLock { known in
            guard let list = read(known, empty: Known(), query: { readThreads($0, $1, now: now) }) else { return nil }
            if !list.stamps.isEmpty { known = list }
            return list.value.preferred(at: now)
        }
    }

    private func read<Value>(_ last: List<Value>?, empty: Value, query: (OpaquePointer?, String) -> Value?) -> List<Value>? {
        let database = folder.appending(path: "statev2.sqlite")
        let log = URL(filePath: database.path + "-wal"), id = folder.appending(path: "environment-id")
        for _ in 0..<3 {
            guard let stamp = Refresher.Stamp(database) else { return isMissing(database) ? List(value: empty) : nil }
            let stamps = [stamp, Refresher.Stamp(log), Refresher.Stamp(id)]
            if stamps == last?.stamps { return last }
            do {
                guard let snapshot = try snapshot(database, log, id, stamps: stamps) else { continue }
                let copy = snapshot.folder.appending(path: database.lastPathComponent)
                var connection: OpaquePointer?
                defer { withExtendedLifetime(snapshot) { _ = sqlite3_close(connection) } }
                // SQLite can't open one for reading after T3 has ended, unless it is told that nobody writes to it.
                let address = copy.absoluteString + (stamps[1] == nil ? "?immutable=1" : "")
                guard sqlite3_open_v2(address, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return nil }
                // The first reader builds the WAL index while the second may already be opening the copy.
                guard sqlite3_busy_timeout(connection, 100) == SQLITE_OK,
                      let value = query(connection, snapshot.environment) else { return nil }
                return List(stamps: stamps, value: value)
            } catch { return nil }
        }
        return nil
    }

    // Only the copy is shared. Claude must not wait for the other agents' query.
    private func snapshot(_ database: URL, _ log: URL, _ id: URL, stamps: [Refresher.Stamp?]) throws -> Snapshot? {
        try pending.withLock { saved in
            if let previous = saved, previous.stamps == stamps {
                saved = nil
                return previous
            }
            saved = nil
            // Even a read-only SQLite connection can create shared memory and hold up a checkpoint.
            let fresh = try Snapshot(stamps: stamps, id: id)
            try copyFile(database, fresh.folder.appending(path: database.lastPathComponent))
            if stamps[1] != nil { try copyFile(log, fresh.folder.appending(path: log.lastPathComponent)) }
            // T3 may have written between the two copies.
            guard stamps == [database, log, id].map(Refresher.Stamp.init) else { return nil }
            saved = fresh
            // A click or a failed refresh may never ask for the second list.
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self, weak fresh] in
                self?.pending.withLock { if $0 === fresh { $0 = nil } }
            }
            return fresh
        }
    }

    private func readThreads(_ connection: OpaquePointer?, _ environment: String, now: Date) -> Known? {
        var rows: OpaquePointer?
        defer { sqlite3_finalize(rows) }
        // Missing tables or columns fail here. Bad JSON fails later, while reading a row.
        guard sqlite3_prepare_v2(connection, Self.query, -1, &rows, nil) == SQLITE_OK else { return sqlite3_errcode(connection) == SQLITE_ERROR ? Known() : nil }
        func text(_ column: Int32) -> String? { sqlite3_column_text(rows, column).map { String(cString: $0) } }

        var threads: [String: [T3Thread]] = [:]
        while true {
            switch sqlite3_step(rows) {
            case SQLITE_DONE: return Known(threads: threads)
            case SQLITE_ROW:
                guard let session = text(0), let thread = text(1), let link = link(to: thread, in: environment) else { continue }
                let open = open(isListed: sqlite3_column_int(rows, 4) == 1, used: text(2), snoozedUntil: text(3))
                threads[session, default: []].append(T3Thread(link: link, open: open, seenAt: time(text(5))))
            default: return nil
            }
        }
    }

    private func readOthers(_ connection: OpaquePointer?, _ environment: String, now: Date) -> Others? {
        var rows: OpaquePointer?
        defer { sqlite3_finalize(rows) }
        guard sqlite3_prepare_v2(connection, Self.othersQuery, -1, &rows, nil) == SQLITE_OK else { return nil }
        func text(_ column: Int32) -> String? { sqlite3_column_text(rows, column).map { String(cString: $0) } }

        var others = Others()
        while true {
            switch sqlite3_step(rows) {
            case SQLITE_DONE: return others
            case SQLITE_ROW:
                if let native = text(0) { others.nativeIDs.insert(native) }
                guard let thread = text(1), let driver = text(5) else { continue }
                let id = "\(driver):t3:\(thread)"
                others.ids.insert(id)
                guard let link = link(to: thread, in: environment),
                      let open = open(isListed: sqlite3_column_int(rows, 4) == 1, used: text(2), snoozedUntil: text(3)) else { continue }
                let startedAt = time(text(8)) ?? .distantPast, runningSince = time(text(16)), request = text(17)
                // While a turn runs, or after it was stopped, the last text isn't its answer.
                let reply = text(12).flatMap { reply in
                    time(text(14)).map { Reply(id: reply, at: $0, forYou: text(15) == "completed" ? text(13).flatMap(parseForYou) : nil) }
                }
                var facts = Facts(sessionID: id, cwd: text(7) ?? "", firstPrompt: text(9) ?? "", startedAt: startedAt, lastMessageAt: time(text(11)) ?? startedAt,
                                  lastHumanAt: time(text(10)), lastReply: reply, title: text(6))
                facts.turnStartedAt = runningSince
                facts.isInT3 = true
                facts.agent = agent(driver)
                var live = Live(sessionID: id, status: request != nil ? .waiting : runningSince != nil ? .busy : .idle, waitingFor: request,
                                spot: .app(OtherApp(app: nil, link: link, seenAt: time(text(18)))), project: "")
                live.codexNativeID = text(0).flatMap { $0.isEmpty ? nil : $0 }
                others.sessions.append((open, facts, live, text(0)))
            default: return nil
            }
        }
    }

    private func open(isListed: Bool, used: String?, snoozedUntil: String?) -> Range<Date>? {
        let from = time(snoozedUntil) ?? .distantPast, until = time(used)?.addingTimeInterval(7 * 24 * 3600) ?? .distantPast
        return isListed && from < until ? from..<until : nil
    }

    /// The conditions T3 has for its own search.
    private static let isOwn = """
        thread.deleted_at IS NULL
            AND json_extract(thread.payload_json, '$.lineage.relationshipToParent') IS NOT 'subagent'
            AND json_extract(thread.payload_json, '$.lineage.sideChat') IS NOT 1 AND json_extract(thread.payload_json, '$.lineage.workflowStep') IS NOT 1
            AND json_type(thread.payload_json, '$.delegatedFrom') IS NOT 'object' AND json_extract(thread.payload_json, '$.handoff.state') IS NOT 'departed'
        """

    private static let query = """
        SELECT json_extract(session.payload_json, '$.nativeThreadRef.nativeId'), thread.thread_id, session.updated_at, json_extract(thread.payload_json, '$.snoozedUntil'),
            session.provider_thread_id IS thread.active_provider_thread_id AND thread.archived_at IS NULL AND json_extract(thread.payload_json, '$.settledOverride') IS NOT 'settled',
            json_extract(thread.payload_json, '$.lastVisitedAt')
        FROM orchestration_v2_projection_provider_threads AS session JOIN orchestration_v2_projection_threads AS thread USING (thread_id)
        WHERE session.driver = 'claudeAgent' AND \(isOwn)
        """

    /// The first five columns and the last are those of `query`. Messages that agents and T3 itself write have the role `user` too.
    /// `NOT MATERIALIZED` keeps SQLite from reading every message of every thread first, also Claude's.
    private static let othersQuery = """
        WITH talk AS NOT MATERIALIZED (
            SELECT message.*, json_extract(message.payload_json, '$.text') AS text, json_extract(message.payload_json, '$.createdBy') AS author
            FROM orchestration_v2_projection_messages AS message LEFT JOIN orchestration_v2_projection_runs AS run ON run.run_id = message.run_id
            WHERE run.status IS NOT 'rolled_back'
        )
        SELECT json_extract(session.payload_json, '$.nativeThreadRef.nativeId'), thread.thread_id, session.updated_at, json_extract(thread.payload_json, '$.snoozedUntil'),
            session.provider_thread_id IS thread.active_provider_thread_id AND thread.archived_at IS NULL AND json_extract(thread.payload_json, '$.settledOverride') IS NOT 'settled',
            session.driver, thread.title, coalesce(json_extract(thread.payload_json, '$.worktreePath'), json_extract(process.payload_json, '$.cwd'), project.workspace_root), thread.created_at,
            (SELECT text FROM talk WHERE thread_id = thread.thread_id AND role = 'user' ORDER BY created_at, message_id LIMIT 1),
            (SELECT max(created_at) FROM talk WHERE thread_id = thread.thread_id AND role = 'user' AND author = 'user'),
            (SELECT max(updated_at) FROM talk WHERE thread_id = thread.thread_id),
            reply.message_id, json_extract(reply.payload_json, '$.text'), reply.updated_at,
            (SELECT CASE WHEN run_id = reply.run_id THEN status END FROM orchestration_v2_projection_runs
                WHERE thread_id = thread.thread_id AND status NOT IN ('rolled_back', 'queued') ORDER BY ordinal DESC LIMIT 1),
            (SELECT coalesce(json_extract(payload_json, '$.startedAt'), requested_at) FROM orchestration_v2_projection_runs
                WHERE thread_id = thread.thread_id AND status IN ('preparing', 'starting', 'running', 'waiting') ORDER BY ordinal DESC LIMIT 1),
            (SELECT kind FROM orchestration_v2_projection_runtime_requests WHERE thread_id = thread.thread_id AND status = 'pending' ORDER BY created_at DESC LIMIT 1),
            json_extract(thread.payload_json, '$.lastVisitedAt')
        FROM orchestration_v2_projection_provider_threads AS session JOIN orchestration_v2_projection_threads AS thread USING (thread_id)
            LEFT JOIN orchestration_v2_projection_provider_sessions AS process ON process.provider_session_id = session.provider_session_id
            LEFT JOIN projection_projects AS project ON project.project_id = thread.project_id
            LEFT JOIN orchestration_v2_projection_messages AS reply ON reply.message_id = (SELECT message_id FROM talk
                WHERE thread_id = thread.thread_id AND role = 'assistant' AND streaming = 0 AND trim(text) <> '' ORDER BY created_at DESC, updated_at DESC LIMIT 1)
        WHERE session.driver = 'codex' AND \(isOwn)
        """

    private func link(to thread: String, in environment: String) -> URL? {
        // Their ids can hold a colon, and nothing in one may lead elsewhere.
        let parts = [environment, thread].compactMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) }
        return URL(string: "t3code://threads/" + parts.joined(separator: "/"))
    }
}
