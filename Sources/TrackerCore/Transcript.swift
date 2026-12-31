import Foundation
#if canImport(Glibc)
import Glibc
#endif

public struct Reply: Equatable, Sendable {
    public let id: String
    public let at: Date
    public let forYou: ForYou?
    /// Claude's own id of the message, `msg_…`. T3 Code keeps that one, and not `id`.
    public let messageID: String?

    public init(id: String, at: Date, forYou: ForYou?, messageID: String? = nil) {
        self.id = id
        self.at = at
        self.forYou = forYou
        self.messageID = messageID
    }
}

/// Where a base64 picture sits. `lineOffset` is the byte its line starts at. `index` counts the pictures of that line
/// in order: through the message's (or, for a message typed while Claude worked, `attachment.prompt`'s) blocks,
/// going into each tool result on the way.
public struct PictureRef: Equatable, Sendable {
    public let file: URL
    public let lineOffset: UInt64
    public let index: Int

    public init(file: URL, lineOffset: UInt64, index: Int) {
        self.file = file
        self.lineOffset = lineOffset
        self.index = index
    }
}

public struct Facts: Equatable, Sendable {
    public let sessionID: String
    /// The folder Claude keeps this session under, so `claude --resume` finds it from there.
    public internal(set) var cwd: String
    public internal(set) var firstPrompt: String
    public let startedAt: Date
    public internal(set) var lastMessageAt: Date
    public internal(set) var lastHumanAt: Date?
    public internal(set) var lastHumanText: String?
    /// The last sign of him there: a message, also one still in the queue, a command, an interruption. In doubt it counts.
    public internal(set) var lastTypedAt: Date?
    public internal(set) var lastReply: Reply?
    /// When the turn began that is running or ran last.
    public internal(set) var turnStartedAt: Date?
    public internal(set) var pictures: [PictureRef]
    public internal(set) var handoffsWritten: [String]
    /// The pages it opened or polled in Lavish, the last used one last.
    public internal(set) var pages: [String]
    /// The session's name: the one he gave it, else the last one Claude gave it.
    public internal(set) var title: String?
    var hasOwnTitle = false
    /// T3 Code can reopen it by link, even when its Claude has stopped.
    public internal(set) var isInT3 = false
    /// Nil for Claude.
    public internal(set) var agent: Agent? = nil

    public init(sessionID: String, cwd: String, firstPrompt: String, startedAt: Date, lastMessageAt: Date, lastHumanAt: Date? = nil,
                lastHumanText: String? = nil, lastReply: Reply? = nil, pictures: [PictureRef] = [], handoffsWritten: [String] = [], title: String? = nil,
                pages: [String] = []) {
        self.sessionID = sessionID
        self.cwd = cwd
        self.firstPrompt = firstPrompt
        self.startedAt = startedAt
        self.lastMessageAt = lastMessageAt
        self.lastHumanAt = lastHumanAt
        self.lastHumanText = lastHumanText
        self.lastReply = lastReply
        self.pictures = pictures
        self.handoffsWritten = handoffsWritten
        self.title = title
        self.pages = pages
    }

    fileprivate mutating func typed(_ at: Date) { lastTypedAt = max(lastTypedAt ?? at, at) }
}

/// `/clear` in a tab: Claude goes on in a new transcript, and the sessions before it are done.
public struct Clear: Equatable, Sendable {
    public let sessionIDs: [String]
    public let at: Date

    public init(sessionIDs: [String], at: Date) {
        self.sessionIDs = sessionIDs
        self.at = at
    }
}

/// Claude creates sessions and projects only when it needs them.
func claudeFiles(in folder: URL) throws -> [URL] {
    do { return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) }
    catch CocoaError.fileReadNoSuchFile {
        let root = folder.deletingLastPathComponent()
        // A machine running only Codex may never have had a Claude home.
        guard FileManager.default.fileExists(atPath: root.path) || (root.lastPathComponent == ".claude" && isMissing(root)) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return []
    }
}

/// The transcripts right inside one project's folder, by session id.
func sessionFiles(in project: URL) throws -> [String: URL] {
    let files = try FileManager.default.contentsOfDirectory(at: project, includingPropertiesForKeys: nil).filter { $0.pathExtension == "jsonl" }
    return Dictionary(uniqueKeysWithValues: files.map { ($0.deletingPathExtension().lastPathComponent, $0) })
}

/// Every session transcript changed since `date`. Subagent transcripts sit one folder deeper and are left out.
/// `isComplete` is false when a folder or a file's date could not be read, so there may be more.
public func transcriptFiles(in projects: URL, changedSince date: Date) throws -> (files: [URL], isComplete: Bool) {
    let files = FileManager.default
    var isComplete = true
    let found = try claudeFiles(in: projects).flatMap { project -> [URL] in
        if let inside = try? files.contentsOfDirectory(at: project, includingPropertiesForKeys: [.contentModificationDateKey]) { return inside }
        // A plain file between the folders hides nothing.
        if (try? project.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true { isComplete = false }
        return []
    }.filter { file in
        guard file.pathExtension == "jsonl" else { return false }
        guard let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
            isComplete = false
            return false
        }
        return changed >= date
    }
    return (found, isComplete)
}

/// Reads the whole lines after `offset` and adds them to `previous`. Pass both results back in for the next read.
/// Starts over when the file is no longer the one `offset` was measured in.
/// `facts` is nil for anything he didn't start in a terminal or T3 Code, or never typed in.
/// `clear` is there when a `/clear` began this file and this read came across it, also while he has typed nothing since.
public func readFacts(_ file: URL, after previous: Facts?, from offset: UInt64) throws -> (facts: Facts?, offset: UInt64, clear: Clear?) {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var previous = previous, offset = offset
    if offset > 0 {
        try handle.seek(toOffset: offset - 1)
        // Every offset handed out comes right after a newline. Past the end this reads nothing.
        if try handle.read(upToCount: 1) != Data([0x0A]) { (previous, offset) = (nil, 0) }
    }
    var digest = Digest(file: file, facts: previous)
    let lineStart = try forEachLine(of: handle, from: offset) { digest.add($0, at: $1) }

    if digest.hasHuman {
        digest.facts?.title = digest.title
        digest.facts?.hasOwnTitle = digest.hasOwnTitle
        return (digest.facts, lineStart, digest.clear)
    }
    // Without facts to hand back, the next read has to start again at the session's first line.
    return (nil, digest.firstLine ?? lineStart, digest.clear)
}

func forEachLine(of handle: FileHandle, from offset: UInt64, _ body: (Data, UInt64) -> Void) throws -> UInt64 {
    try handle.seek(toOffset: offset)
    var lineStart = offset
    var unfinished = Data()
    while try autoreleasepool(invoking: {
        guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
        chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var rest = bytes
            // memchr, because a byte loop over gigabytes took most of the first read.
            while let start = rest.baseAddress, let newline = memchr(start, 0x0A, rest.count) {
                let length = UnsafeRawPointer(newline) - start
                unfinished.append(start.assumingMemoryBound(to: UInt8.self), count: length)
                body(unfinished, lineStart)
                lineStart += UInt64(unfinished.count) + 1
                unfinished.removeAll(keepingCapacity: true)
                rest = UnsafeRawBufferPointer(rebasing: rest[(length + 1)...])
            }
            unfinished.append(contentsOf: rest)
        }
        return true
    }) {}

    return lineStart
}

func has(_ words: [UInt8], in line: UnsafeRawBufferPointer) -> Bool {
    #if os(Windows)
    guard var start = line.baseAddress else { return false }
    // Without memmem. `:` is rarer than a quote, and stands at the same place in all of them.
    let end = start + line.count, colon = words.firstIndex(of: 0x3A) ?? 0
    while let found = memchr(start, Int32(words[colon]), end - start) {
        let at = UnsafeRawPointer(found)
        if at - line.baseAddress! >= colon, end - at >= words.count - colon, memcmp(at - colon, words, words.count) == 0 { return true }
        start = at + 1
    }
    return false
    #else
    guard let start = line.baseAddress else { return false }
    return memmem(start, line.count, words, words.count) != nil
    #endif
}

private struct Digest {
    let file: URL
    var facts: Facts?
    var hasHuman: Bool
    var title: String?
    var hasOwnTitle: Bool
    var firstLine: UInt64?
    /// The sessions a `/clear` ended. When that was comes a few lines later.
    var cleared: [String] = []
    var clear: Clear?

    init(file: URL, facts: Facts?) {
        self.file = file
        self.facts = facts
        hasHuman = facts != nil
        title = facts?.title
        hasOwnTitle = facts?.hasOwnTitle ?? false
    }

    private static let wanted = [#""type":"user""#, #""type":"assistant""#, #""type":"queued_command""#, #""type":"queue-operation""#, #""type":"derived-from""#,
                                 #""type":"ai-title""#, #""type":"custom-title""#].map { Array($0.utf8) }

    mutating func add(_ data: Data, at offset: UInt64) {
        // Most of a transcript is other line types, some of them large.
        guard data.withUnsafeBytes({ line in Self.wanted.contains { has($0, in: line) } }),
              let line = try? JSONDecoder().decode(Line.self, from: data) else { return }
        if let name = line.customTitle ?? (hasOwnTitle ? nil : line.aiTitle) {
            title = name
            hasOwnTitle = line.customTitle != nil
            firstLine = firstLine ?? offset
        }
        if line.type == "queue-operation", let queued = try? JSONDecoder().decode(Queued.self, from: data), queued.isHis, let at = time(line.timestamp) {
            facts?.typed(at)
        }
        if line.type == "derived-from", let origins = try? JSONDecoder().decode(Origins.self, from: data) {
            cleared = origins.sessions.filter { $0.via == "clear" }.compactMap(\.id)
            firstLine = firstLine ?? offset
        }
        guard ["user", "assistant", "attachment"].contains(line.type) else { return }
        let isInT3 = line.entrypoint == "t3-code"
        if !isInT3, line.entrypoint != "cli", facts == nil {
            // An automation's title. Forgetting it keeps the next read from starting back there.
            (title, hasOwnTitle, firstLine) = (nil, false, nil)
        }
        guard isInT3 || line.entrypoint == "cli", line.isSidechain != true, let at = time(line.timestamp) else { return }

        let queued = line.type == "attachment"
        // T3 names no sender, only how a message came in.
        let isFromT3 = isInT3 && (queued ? line.attachment?.commandMode == "prompt" : line.promptSource == "sdk")
        let origin = (queued ? line.attachment?.origin : line.origin) ?? (isFromT3 ? Origin(kind: "human") : nil)
        if queued, line.attachment?.type != "queued_command" || origin?.kind != "human" { return }
        guard let content = queued ? line.attachment?.prompt : line.message?.content else { return }

        var facts = self.facts ?? Facts(sessionID: file.deletingPathExtension().lastPathComponent, cwd: line.cwd ?? "",
                                        firstPrompt: "", startedAt: at, lastMessageAt: at)
        defer { self.facts = facts }
        firstLine = firstLine ?? offset

        if let cwd = line.cwd, cwd != facts.cwd, !isHome(of: facts.cwd), isHome(of: cwd) { facts.cwd = cwd }
        for index in 0..<content.pictureCount { facts.pictures.append(PictureRef(file: file, lineOffset: offset, index: index)) }

        // Claude writes "No response requested." itself, after a turn that said nothing.
        let quiet = line.message?.model == "<synthetic>" && line.isApiErrorMessage != true
        if line.isMeta == true || quiet { return }
        facts.isInT3 = isInT3
        facts.lastMessageAt = max(facts.lastMessageAt, at)

        if line.type == "assistant" {
            if let text = content.blocks.last(where: { $0.type == "text" && !$0.text.isBlank })?.text {
                facts.lastReply = Reply(id: line.uuid ?? "", at: at, forYou: parseForYou(text), messageID: line.message?.id)
            }
            for path in content.blocks.flatMap(handoffs) where !facts.handoffsWritten.contains(path) {
                facts.handoffsWritten.append(path)
            }
            for page in content.blocks.flatMap({ lavishPages($0, cwd: line.cwd ?? facts.cwd) }) {
                facts.pages.removeAll { $0 == page }
                facts.pages.append(page)
            }
            return
        }

        let text = content.text
        // A message typed while it works joins the turn that runs, and the summary of a compaction is no news.
        if !queued, line.isCompactSummary != true, !text.isEmpty { facts.turnStartedAt = at }
        let command = slashCommand(text)
        if command?.name == "/clear", !cleared.isEmpty, clear == nil { clear = Clear(sessionIDs: cleared, at: at) }
        let typedAt = queued ? time(line.attachment?.timestamp) ?? at : at
        if origin?.kind == "human" || origin == nil && !text.isEmpty { facts.typed(typedAt) }
        // Claude writes no origin on its own commands. With arguments (`/goal …`) one is his message, without (`/clear`) it isn't.
        guard origin?.kind == "human" || origin == nil && command?.arguments.isEmpty == false else { return }
        if facts.firstPrompt.isEmpty { facts.firstPrompt = command?.arguments ?? text }
        hasHuman = true
        if typedAt >= facts.lastHumanAt ?? .distantPast {
            facts.lastHumanAt = typedAt
            facts.lastHumanText = command.map { $0.arguments.isEmpty ? $0.name : $0.arguments } ?? text
        }
    }

    /// Claude names a project's folder after its path, with every other character as a dash.
    private func isHome(of cwd: String) -> Bool {
        let name = String(cwd.unicodeScalars.map { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) ? Character($0) : "-" })
        return name == file.deletingLastPathComponent().lastPathComponent
    }
}

func time(_ text: String?) -> Date? {
    text.flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
}

private func slashCommand(_ text: String) -> (name: String, arguments: String)? {
    func inside(_ tag: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"), let close = text.range(of: "</\(tag)>", options: .backwards),
              open.upperBound <= close.lowerBound else { return nil }
        return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard text.hasPrefix("<command-name>") || text.hasPrefix("<command-message>"), let name = inside("command-name") else { return nil }
    return (name, inside("command-args") ?? "")
}

/// Handoff files a tool call wrote. In Bash only a plain `> file`, `>> file` or `tee file` counts.
private func handoffs(_ block: Block) -> [String] {
    guard block.type == "tool_use" else { return [] }
    switch block.name {
    case "Write", "Edit":
        return [block.input?.file_path].compactMap { $0.map(plainPath) }.filter { $0.contains("/.claude/handoffs/") }
    case "Bash":
        guard let script = block.input?.command, script.contains(".claude/handoffs") else { return [] }
        return writtenFiles(script).map(plainShellPath).filter { ($0.hasPrefix("/") || isAbsolute($0)) && $0.contains("/.claude/handoffs/") }
    default:
        return []
    }
}

/// The pages a Bash call handed to Lavish's own command, following variables and folder changes inside it.
private func lavishPages(_ block: Block, cwd: String) -> [String] {
    func isForLavish(_ script: String) -> Bool { script.contains("lx.sh") || script.contains("lavish-axi") }
    guard block.type == "tool_use", block.name == "Bash", let command = block.input?.command, isForLavish(command) else { return [] }
    let script = withoutHereDocs(command)
    guard isForLavish(script) else { return [] }
    var variables = ["HOME": homeFolder]
    var folder: String? = plainPath(cwd)
    var pages: [String] = []
    func absolute(_ path: String) -> String? {
        let path = plainShellPath(path)
        guard !path.hasPrefix("/"), !isAbsolute(path) else { return URL(filePath: path).standardized.path }
        return folder.map { URL(filePath: "\($0)/\(path)").standardized.path }
    }
    let step = #/(?:^|[\s;&(])(?:(?<name>[A-Za-z_]\w*)=(?<value>(?:"[^"\n]*"|'[^'\n]*'|[^\s"'<>|;&()])*)|cd\s+(?<folder>(?:"[^"\n]*"|'[^'\n]*'|[^\s"'<>|;&()])+))|(?<word>(?:"[^"\n]*"|'[^'\n]*'|[^\s"'<>|;&()])+)/#
    for match in script.matches(of: step) {
        if let name = match.name {
            variables[String(name)] = match.value.flatMap { expand($0, variables) }
        } else if let to = match.folder {
            folder = expand(to, variables).flatMap(absolute)
        } else if let page = match.word.flatMap({ expand($0, variables) }).flatMap(absolute), page.hasSuffix(".html") {
            pages.append(page)
        }
    }
    return pages
}

/// The files a script writes with `>`, `>>` or `tee`, following variables it sets itself with a plain `NAME=path`.
private func writtenFiles(_ script: String) -> [String] {
    var variables = ["HOME": homeFolder]
    var files: [String] = []
    let step = #/(?:^|[\s;&(])(?<name>[A-Za-z_]\w*)=(?<value>(?:"[^"\n]*"|'[^'\n]*'|[^\s"'<>|;&()])*)|(?:>|\btee(?:\s+-a)?\s)\s*(?<file>(?:"[^"\n]*"|'[^'\n]*'|[^\s"'<>|;&()])+)/#
    for match in withoutHereDocs(script).matches(of: step) {
        if let name = match.name {
            variables[String(name)] = match.value.flatMap { expand($0, variables) }
        } else if let file = match.file.flatMap({ expand($0, variables) }) {
            files.append(file)
        }
    }
    return files
}

/// What the shell makes of one word, or nil when that takes more than the known variables.
private func expand(_ word: Substring, _ variables: [String: String]) -> String? {
    var result = word == "~" || word.hasPrefix("~/") ? homeFolder : ""
    for piece in word.dropFirst(result.isEmpty ? 0 : 1).matches(of: #/'([^']*)'|"([^"]*)"|[^"']+/#) {
        if let literal = piece.1 {
            result += literal
            continue
        }
        var unknown = false
        result += (piece.2 ?? piece.0).replacing(#/\$(?:(\w+)|\{(\w+)\})/#) { name in
            let value = variables[String(name.1 ?? name.2 ?? "")]
            unknown = unknown || value == nil
            return value ?? ""
        }
        if unknown || result.contains(where: { $0 == "$" || $0 == "`" }) { return nil }
    }
    return result
}

/// The text of a here-doc is not commands: a quoted line in it also starts with ">".
private func withoutHereDocs(_ script: String) -> String {
    var kept: [Substring] = []
    var end: Substring?
    for line in script.split(separator: "\n", omittingEmptySubsequences: false) {
        if let word = end {
            if line.drop(while: { $0 == "\t" }) == word { end = nil }
            continue
        }
        kept.append(line)
        end = line.firstMatch(of: #/(?:^|[^<])<<-?\s*["']?([A-Za-z_]\w*)/#)?.1
    }
    return kept.joined(separator: "\n")
}

private extension String? {
    var isBlank: Bool { (self ?? "").allSatisfy(\.isWhitespace) }
}

// The parts of a line that are used. Base64 pictures are never among them, so they are never decoded.

private struct Line: Decodable {
    let type: String
    let uuid, timestamp, cwd, entrypoint, promptSource, aiTitle, customTitle: String?
    let isMeta, isSidechain, isApiErrorMessage, isCompactSummary: Bool?
    let origin: Origin?
    let message: Message?
    let attachment: Attachment?
}

private struct Queued: Decodable {
    let operation, content: String?

    /// Claude queues news of its helpers and of other sessions the same way as his messages.
    var isHis: Bool {
        operation == "enqueue" && !["<task-notification", "<agent-message", "<cross-session-message"].contains { content?.hasPrefix($0) == true }
    }
}

private struct Origins: Decodable {
    struct Session: Decodable { let id, via: String? }
    let sessions: [Session]
}

private struct Origin: Decodable {
    let kind: String?

    init(kind: String) { self.kind = kind }

    /// Our plugin hands over what he answered on a card, so that is his own message. Any other plugin's prompt is not.
    init(from decoder: any Decoder) throws {
        enum Key: String, CodingKey { case kind, name, asUser }
        let values = try decoder.container(keyedBy: Key.self)
        let kind = try values.decodeIfPresent(String.self, forKey: .kind)
        // Other senders may give these another shape. That must not lose the whole line.
        let isHis = kind == "plugin" && (try? values.decode(String.self, forKey: .name)) == "open-thread-tracker" && (try? values.decode(Bool.self, forKey: .asUser)) == true
        self.kind = isHis ? "human" : kind
    }
}

private struct Message: Decodable {
    let id, model: String?
    let content: Content?
}

private struct Attachment: Decodable {
    let type, timestamp, commandMode: String?
    let origin: Origin?
    let prompt: Content?
}

private struct Content: Decodable {
    let blocks: [Block]
    let text: String

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let blocks = try? value.decode([Block].self) {
            self.blocks = blocks
            text = blocks.compactMap { $0.type == "text" ? $0.text : nil }.joined(separator: "\n")
        } else {
            blocks = []
            text = (try? value.decode(String.self)) ?? ""
        }
    }

    var pictureCount: Int { blocks.reduce(0) { $0 + ($1.isPicture ? 1 : $1.result.count(where: \.isPicture)) } }
}

private struct Block: Decodable {
    let type, text, name: String?
    let input: Input?
    let source: Source?
    let result: [Block]

    struct Input: Decodable { let file_path, command: String? }
    struct Source: Decodable { let type: String? }
    enum Key: String, CodingKey { case type, text, name, input, source, content }

    // A tool may give any of these names another shape. That must not lose the whole line.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        type = try? values.decode(String.self, forKey: .type)
        text = type == "text" ? try? values.decode(String.self, forKey: .text) : nil
        name = type == "tool_use" ? try? values.decode(String.self, forKey: .name) : nil
        input = type == "tool_use" ? try? values.decode(Input.self, forKey: .input) : nil
        source = type == "image" ? try? values.decode(Source.self, forKey: .source) : nil
        result = type == "tool_result" ? (try? values.decode([Block].self, forKey: .content)) ?? [] : []
    }

    var isPicture: Bool { type == "image" && source?.type == "base64" }
}
