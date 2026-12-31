import Foundation
import Synchronization

/// Codex's session files. Read only.
final class CodexFiles: Sendable {
    typealias Found = (sessions: [String: Session], known: Set<String>, folders: Set<String>, t3Pictures: [String: [PictureRef]])

    struct Session: Equatable, Sendable {
        /// The session's id in it is `codex:<id>`.
        var facts: Facts
        /// A turn has begun and no line has ended it.
        var isTurnOpen: Bool
        /// When the file last changed. A menu shows in it only as silence.
        var changedAt: Date
        /// The id has a second file, or stands in a name, folder or branch of his that a terminal can show too. So the terminal with this id may be in another session.
        var isAmbiguous = false
        /// The file or the names can't be read now, so this is what it was before.
        var isOutdated = false
    }

    private struct File {
        let id: String
        let url: URL
        /// As it is while the file isn't packed.
        let name: String
        /// Codex packs files that have been still for a week.
        let isPacked: Bool
        var isAmbiguous = false

        /// `rollout-<time>-<id>.jsonl`, where the time always has 19 characters. After an earlier message was edited it goes on in `…-<id>_<other id>.jsonl`.
        init?(_ url: URL) {
            self.url = url
            isPacked = url.pathExtension == "zst"
            name = (isPacked ? url.deletingPathExtension() : url).lastPathComponent
            id = String(name.dropLast(6).dropFirst(28).prefix { $0 != "_" })
            guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl"), !id.isEmpty else { return nil }
        }
    }
    /// What a folder's own stamp was before it was listed. A new file changes that.
    private struct Folder {
        let stamp: Refresher.Stamp
        let files: [File]
        let folders: [URL]
    }
    private struct Read {
        let url: URL
        /// Nil while only the header is known. A T3 thread can open without its file changing.
        var stamp: Refresher.Stamp?
        /// Where it began, also when it isn't his: he can resume any session in a terminal.
        let folder: String?
        var digest: Digest?
        var t3Pictures: [PictureRef]?
        var offset: UInt64

        private static let image = [Array(#""input_image""#.utf8)]
        private static let wanted = image + [#""type":"task_"#, #""turn_aborted""#, #""UserMessage""#].map { Array($0.utf8) }

        mutating func add(_ data: Data, at offset: UInt64) {
            let wanted = digest == nil ? Self.image : Self.wanted
            guard data.withUnsafeBytes({ line in wanted.contains { has($0, in: line) } }),
                  let line = try? JSONDecoder().decode(Line.self, from: data) else { return }
            if line.type == "response_item" {
                for index in 0..<line.payload.pictureCount {
                    let picture = PictureRef(file: url, lineOffset: offset, index: index)
                    digest?.facts.pictures.append(picture)
                    t3Pictures?.append(picture)
                }
            } else {
                digest?.add(line)
            }
        }
    }
    private struct Known {
        var folders: [URL: Folder] = [:]
        /// One for each id.
        var files: [String: File] = [:]
        var read: [String: Read] = [:]
        var names: [String: String] = [:]
        /// The ids that stand in one of the names.
        var idsInNames: Set<String> = []
        var namesStamp: Refresher.Stamp?
    }
    private let home: URL
    private let known = Mutex(Known())
    private let statusLine = Mutex<(stamp: Refresher.Stamp, showsID: Bool)?>(nil)

    /// `home` is his `.codex` folder.
    init(home: URL) { self.home = home }

    /// Otherwise an id in the thread name could pass for the session's own.
    func showsSessionID(forCheck: Bool = false) -> Bool {
        let file = home.appending(path: "config.toml")
        guard let stamp = Refresher.Stamp(file) else { return false }
        if !forCheck, let last = statusLine.withLock({ $0 }), last.stamp == stamp { return last.showsID }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        let setting = #/^\h*status_line\h*=\h*\[([^\[\]]*)\]\h*$/#.anchorsMatchLineEndings()
        let settings = text.replacing(#/#.*/#, with: "")
        let items = settings.firstMatch(of: setting)?.1
        // Another program can write the whole line in place of Codex.
        let isCodexs = !settings.contains(#/status_line_provider(?!\h*=\h*["']default["'])/#)
        let showsID = isCodexs && items?.split(separator: ",").contains {
            ["\"session-id\"", "'session-id'"].contains($0.trimmingCharacters(in: .whitespacesAndNewlines))
        } == true
        statusLine.withLock { $0 = (stamp, showsID) }
        return showsID
    }

    /// By Codex's own id: his terminal sessions that changed in the last 8 days, and those in `loaded` whatever their age.
    /// `known` has the ids of all files, read or not, and `folders` where the `loaded` ones began, whoever's they are.
    func sessions(loaded: Set<String>, now: Date, t3IDs: Set<String> = [], forCheck: Bool = false) throws -> Found {
        func collect(_ known: inout Known) throws -> Found {
            try list(&known)
            let hasNames = readNames(&known)
            let oldest = now.addingTimeInterval(-8 * 24 * 3600)
            var sessions: [String: Session] = [:]
            var t3Pictures: [String: [PictureRef]] = [:]
            var mentioned = known.idsInNames
            for (id, file) in known.files where !file.isPacked {
                let before = known.read[id]
                let wantsPictures = !file.isAmbiguous && t3IDs.contains(id)
                if let before, before.digest == nil, !wantsPictures {
                    if !file.isAmbiguous { t3Pictures[id] = before.t3Pictures }
                    continue
                }
                var isOutdated = !hasNames
                do {
                    guard let stamp = try stamp(of: file.url), stamp.changedAt >= oldest || loaded.contains(id) || wantsPictures else { continue }
                    if before?.stamp != stamp { known.read[id] = try read(file, stamp, after: before, wantsPictures: wantsPictures) }
                } catch CocoaError.fileReadNoSuchFile {
                    // Codex has just packed or archived it.
                    continue
                } catch {
                    // One bad file must not hide the others.
                    isOutdated = true
                }
                if wantsPictures { t3Pictures[id] = known.read[id]?.t3Pictures }
                if loaded.contains(id), let digest = known.read[id]?.digest { mentioned.formUnion(digest.idsInPlace) }
                guard let last = known.read[id], let stamp = last.stamp, stamp.changedAt >= oldest || loaded.contains(id),
                      let digest = last.digest, digest.facts.lastHumanAt != nil else { continue }
                var facts = digest.facts
                facts.title = known.names[id]
                sessions[id] = Session(facts: facts, isTurnOpen: digest.openTurn != nil, changedAt: stamp.changedAt, isAmbiguous: file.isAmbiguous, isOutdated: isOutdated)
            }
            for id in mentioned { sessions[id]?.isAmbiguous = true }
            // One that can't be read could be the one on the screen.
            if forCheck, loaded.contains(where: { known.files[$0] != nil && known.read[$0]?.folder == nil }) { throw ActionError.unreadable }
            return (sessions, Set(known.files.keys), Set(loaded.compactMap { known.read[$0]?.folder }), t3Pictures)
        }
        guard forCheck else { return try known.withLock { try collect(&$0) } }
        // A stalled round must not hold up actions on Claude's cards too.
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if let result = try known.withLockIfAvailable({ try collect(&$0) }) { return result }
            Thread.sleep(forTimeInterval: 0.01)
        }
        throw ActionError.unreadable
    }

    /// Nil when there is no such file.
    private func stamp(of file: URL) throws -> Refresher.Stamp? {
        if let stamp = Refresher.Stamp(file) { return stamp }
        guard isMissing(file) else { throw CocoaError(.fileReadUnknown) }
        return nil
    }

    /// Lists the folders that have changed. Without Codex there are none.
    private func list(_ known: inout Known) throws {
        var folders: [URL: Folder] = [:]
        var hasChanged = false
        var left = [home.appending(path: "sessions")]
        while let folder = left.popLast() {
            guard let stamp = try stamp(of: folder) else { continue }
            if let before = known.folders[folder], before.stamp == stamp, stamp.isSettled {
                folders[folder] = before
            } else {
                hasChanged = true
                let inside = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
                folders[folder] = Folder(stamp: stamp, files: inside.compactMap(File.init),
                                         folders: inside.filter {
                    guard let info = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
                    return info.isDirectory == true && info.isSymbolicLink != true
                })
            }
            left += folders[folder]!.folders
        }
        guard hasChanged || folders.count != known.folders.count else { return }
        known.folders = folders
        known.files = Dictionary(grouping: folders.values.flatMap(\.files), by: \.id).mapValues { files in
            // The time in the name, because the older one of two can still change. While Codex packs a file, both forms are there.
            var latest = files.max { ($0.name, $0.isPacked ? 0 : 1) < ($1.name, $1.isPacked ? 0 : 1) }!
            latest.isAmbiguous = files.contains { $0.name != latest.name }
            return latest
        }
        known.read = known.read.filter { known.files[$0.key]?.url == $0.value.url }
    }

    /// The names of the sessions. The last line for an id counts. If they can't be read, the old ones stay, and it gives false.
    private func readNames(_ known: inout Known) -> Bool {
        let file = home.appending(path: "session_index.jsonl")
        let stamp: Refresher.Stamp?, data: Data
        do {
            stamp = try self.stamp(of: file)
            guard stamp != known.namesStamp else { return true }
            // Codex makes the file with the first name.
            data = stamp == nil ? Data() : try Data(contentsOf: file)
        } catch { return false }
        let names = data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Name.self, from: $0) }
        known.names = Dictionary(names.map { ($0.id, $0.thread_name) }) { $1 }.compactMapValues { $0?.isEmpty == false ? $0 : nil }
        known.idsInNames = known.names.values.reduce(into: []) { $0.formUnion(ids(in: $1)) }
        known.namesStamp = stamp
        return true
    }

    /// Reads the whole lines that are new since `previous`. Nil while the first line isn't whole.
    private func read(_ file: File, _ stamp: Refresher.Stamp, after previous: Read?, wantsPictures: Bool) throws -> Read? {
        let handle = try FileHandle(forReadingFrom: file.url)
        defer { try? handle.close() }
        var read: Read
        // As in `readFacts`: an offset comes right after a newline, or the file is another one.
        func continues(_ previous: Read) throws -> Bool {
            guard let old = previous.stamp, old.size < stamp.size else { return false }
            try handle.seek(toOffset: previous.offset - 1)
            return try handle.read(upToCount: 1) == Data([0x0A])
        }
        if let previous, previous.digest != nil, try continues(previous) {
            read = previous
        } else {
            try handle.seek(toOffset: 0)
            var line = Data()
            while !line.contains(0x0A), line.count < 1 << 20 {
                guard let chunk = try handle.read(upToCount: 1 << 16), !chunk.isEmpty else { return nil }
                line += chunk
            }
            let first = line.prefix { $0 != 0x0A }
            let start = try? JSONDecoder().decode(Start.self, from: first)
            let isT3 = start?.type == "session_meta" && start?.payload.originator == "T3 Code" && start?.payload.source == "vscode" && start?.payload.id == file.id
            // Two different native ids can have headers of the same length.
            if isT3, let previous, previous.t3Pictures != nil, try continues(previous) {
                read = previous
            } else {
                read = Read(url: file.url, stamp: isT3 ? nil : stamp, folder: start?.payload.cwd, digest: Digest(id: file.id, start: start),
                            t3Pictures: isT3 ? [] : nil, offset: UInt64(first.count) + 1)
            }
        }
        guard read.digest != nil || (wantsPictures && read.t3Pictures != nil) else { return read }
        read.offset = try forEachLine(of: handle, from: read.offset) { read.add($0, at: $1) }
        read.stamp = stamp
        return read
    }
}

/// Without the spaces, because the parts of an id on two rows are put together without them.
private func ids(in text: String) -> [String] {
    text.filter { !$0.isWhitespace }.matches(of: /[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}/).map { String($0.output) }
}

private struct Digest {
    /// The ids in the names of its folder and branch.
    let idsInPlace: [String]
    var facts: Facts
    var openTurn: String?

    /// Nil unless he sat in front of it. Helpers have an object as their source, and `codex exec`, the desktop app and T3 another originator.
    /// "vscode" is a terminal too, when it runs through Codex's shared process.
    init?(id: String, start: Start?) {
        guard let start, start.type == "session_meta",
              start.payload.id.map({ $0 == id }) ?? true, start.payload.originator == "codex-tui", start.payload.source != nil, let at = time(start.payload.timestamp ?? start.timestamp) else { return nil }
        idsInPlace = [start.payload.cwd, start.payload.git?.branch].flatMap { $0.map(ids) ?? [] }
        facts = Facts(sessionID: "codex:\(id)", cwd: start.payload.cwd ?? "", firstPrompt: "", startedAt: at, lastMessageAt: at)
        facts.agent = agent("codex")
    }

    mutating func add(_ line: Line) {
        let payload = line.payload
        guard line.type == "event_msg", let at = time(line.timestamp) else { return }

        switch payload.type {
        case "task_started":
            openTurn = payload.turn_id
            facts.turnStartedAt = at
        case "task_complete", "turn_aborted":
            // A second turn can begin before the first one's end is written.
            facts.lastMessageAt = at
            guard openTurn == nil || openTurn == payload.turn_id else { return }
            openTurn = nil
            facts.lastReply = nil
            if payload.type == "turn_aborted" {
                facts.lastTypedAt = at
            } else if let text = payload.last_agent_message, !text.allSatisfy(\.isWhitespace) {
                facts.lastReply = Reply(id: payload.turn_id ?? "", at: at, forYou: parseForYou(text))
            }
        case "item_completed" where payload.item?.type == "UserMessage":
            let text = payload.item?.content?.filter { $0.type == "text" }.map { ownWords($0.text ?? "") }.joined(separator: "\n") ?? ""
            if facts.firstPrompt.isEmpty { facts.firstPrompt = text }
            (facts.lastHumanAt, facts.lastHumanText, facts.lastTypedAt, facts.lastMessageAt) = (at, text, at, at)
        default: break
        }
    }
}

/// His answer to a question Codex asked while it went on working comes in a tag, as JSON with the question beside it.
private func ownWords(_ text: String) -> String {
    let tag = "send_user_message_question_reply"
    guard text.hasPrefix("<\(tag)>") else { return text }
    let inside = text.replacing("<\(tag)>", with: "").replacing("</\(tag)>", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    let answers = try? JSONDecoder().decode([Answer].self, from: Data(inside.utf8))
    return answers?.map(\.answer).joined(separator: "\n") ?? inside
}

private struct Answer: Decodable { let answer: String }

private struct Name: Decodable { let id: String, thread_name: String? }

private struct Start: Decodable {
    let type: String
    let timestamp: String?
    let payload: Payload

    struct Payload: Decodable {
        struct Git: Decodable { let branch: String? }

        let originator, timestamp, cwd: String?
        let git: Git?
        let id, source: String?

        enum Key: String, CodingKey { case originator, timestamp, cwd, git, id, source }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            originator = try values.decodeIfPresent(String.self, forKey: .originator)
            timestamp = try values.decodeIfPresent(String.self, forKey: .timestamp)
            cwd = try values.decodeIfPresent(String.self, forKey: .cwd)
            git = try? values.decode(Git.self, forKey: .git)
            id = try? values.decode(String.self, forKey: .id)
            source = try? values.decode(String.self, forKey: .source)
        }
    }
}

private struct Line: Decodable {
    let type: String
    let timestamp: String?
    let payload: Payload

    struct Payload: Decodable {
        let type, turn_id, last_agent_message: String?
        let item: Item?
        let pictureCount: Int

        enum Key: String, CodingKey { case type, turn_id, last_agent_message, item, content, output }

        // Tools give `output` as plain text too. No shape may lose the whole line.
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            type = try? values.decode(String.self, forKey: .type)
            turn_id = try? values.decode(String.self, forKey: .turn_id)
            last_agent_message = try? values.decode(String.self, forKey: .last_agent_message)
            item = try? values.decode(Item.self, forKey: .item)
            pictureCount = [Key.content, .output].reduce(0) { $0 + ((try? values.decode([Part].self, forKey: $1)) ?? []).count(where: \.isPicture) }
        }
    }

    struct Item: Decodable {
        let type: String?
        let content: [Part]?
    }

    struct Part: Decodable {
        let type, text: String?
        let isPicture: Bool

        enum Key: String, CodingKey { case type, text, image_url }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            type = try? values.decode(String.self, forKey: .type)
            text = try? values.decode(String.self, forKey: .text)
            isPicture = type == "input_image" && (try? values.decode(String.self, forKey: .image_url))?.hasPrefix("data:") == true
        }
    }
}
