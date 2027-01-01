import Foundation

/// OpenCode's own log. It is the only place that says which process runs which session: every line names the run, and a run begins right after its process does.
struct OpenCodeLog {
    struct Run: Equatable {
        let startedAt: Date
        let folder: String
        /// When each session was made or last got a message of his. Those of subagents are here too.
        var used: [String: Date] = [:]
        /// The last permission it asked for. That he gave it isn't logged.
        var asked: (at: Date, permission: String)?

        static func == (one: Run, other: Run) -> Bool {
            one.startedAt == other.startedAt && one.folder == other.folder && one.used == other.used && one.asked?.at == other.asked?.at && one.asked?.permission == other.asked?.permission
        }
    }

    private(set) var runs: [String: Run] = [:]
    private var stamp: Refresher.Stamp?
    private var offset: UInt64 = 0
    /// OpenCode never shortens the file, so the first look takes only its end.
    static let room: UInt64 = 32 << 20

    private static let wanted = [#"message="creating instance""#, "message=created id=", "message=loop session.id=", "message=asking id=per_"].map { Array($0.utf8) }

    /// Reads the whole lines that are new.
    mutating func read(_ file: URL) throws {
        guard let now = Refresher.Stamp(file) else {
            guard isMissing(file) else { throw CocoaError(.fileReadUnknown) }
            self = OpenCodeLog()
            return
        }
        if now == stamp, now.isSettled { return }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var next = self
        if try !continues(in: handle, size: now.size) {
            next = OpenCodeLog()
            // It lands inside a line, which then isn't read as one.
            next.offset = UInt64(max(0, now.size - Int64(Self.room)))
        }
        next.offset = try forEachLine(of: handle, from: next.offset) { line, _ in next.add(line) }
        next.stamp = now
        self = next
    }

    private func continues(in handle: FileHandle, size: Int64) throws -> Bool {
        guard let stamp, stamp.size <= size, offset > 0 else { return false }
        try handle.seek(toOffset: offset - 1)
        return try handle.read(upToCount: 1) == Data([0x0A])
    }

    private mutating func add(_ line: Data) {
        guard line.withUnsafeBytes({ bytes in Self.wanted.contains { has($0, in: bytes) } }) else { return }
        let fields = Self.fields(String(decoding: line, as: UTF8.self))
        guard let at = time(fields["timestamp"]), let run = fields["run"] else { return }
        switch fields["message"] {
        case "creating instance":
            // The later ones are for sessions of other folders.
            if runs[run] == nil, let folder = fields["directory"] { runs[run] = Run(startedAt: at, folder: plainPath(folder)) }
        case "created":
            if fields["parentID"] == "undefined", let id = fields["id"], OpenCodeSessions.isValidID(id) { runs[run]?.used[id] = at }
        case "loop":
            // The further steps of a turn say nothing about where he is now.
            if fields["step"] == "0", let id = fields["session.id"] { runs[run]?.used[id] = at }
        case "asking":
            runs[run]?.asked = (at, fields["permission"] ?? "")
        default: break
        }
    }

    /// `key=value` with JSON around a value that holds anything special. So the words of a title can't pass for a field.
    static func fields(_ line: String) -> [String: String] {
        var fields: [String: String] = [:]
        var rest = line.utf8[...]
        while let equals = rest.firstIndex(of: UInt8(ascii: "=")) {
            let key = String(rest[..<equals]) ?? ""
            rest = rest[rest.index(after: equals)...]
            var end = rest.startIndex
            let isQuoted = rest.first == UInt8(ascii: "\"")
            if isQuoted {
                end = rest.index(after: end)
                while end < rest.endIndex, rest[end] != UInt8(ascii: "\"") {
                    if rest[end] == UInt8(ascii: "\\") { end = rest.index(after: end) }
                    if end < rest.endIndex { end = rest.index(after: end) }
                }
                guard end < rest.endIndex else { return fields }
                end = rest.index(after: end)
            } else {
                end = rest.firstIndex(of: UInt8(ascii: " ")) ?? rest.endIndex
            }
            let text = String(rest[..<end]) ?? ""
            let value = isQuoted ? try? JSONDecoder().decode(String.self, from: Data(text.utf8)) : text
            if let value, fields[key] == nil { fields[key] = value }
            rest = rest[end...].drop { $0 == UInt8(ascii: " ") }
        }
        return fields
    }
}
