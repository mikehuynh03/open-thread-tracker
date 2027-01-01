import Foundation

/// What a Gemini CLI session file says. Until 0.38 it is one JSON object, written anew each time. Later ones are JSON lines, which only grow.
struct GeminiTranscript {
    struct Prompt: Equatable {
        let at: Date
        let texts: Set<String>
    }

    private(set) var id: String?
    private(set) var startedAt: Date?
    private(set) var isChild = false
    private var summary: String?
    private var messages: [Message] = []

    /// Nil for something else, or for a file that is just being written.
    init?(json data: Data) {
        guard let header = try? JSONDecoder().decode(Header.self, from: data), header.sessionId != nil, let messages = header.messages else { return nil }
        self.init()
        take(header)
        self.messages = messages
    }

    init() {}

    mutating func add(line: Data) {
        guard let line = try? JSONDecoder().decode(Line.self, from: line) else { return }
        if let first = line.rewindTo {
            // Gemini too forgets everything when it can't find the message.
            messages.removeSubrange((messages.firstIndex { $0.id == first } ?? 0)...)
        } else if let patch = line.patch {
            for change in [patch.change].compactMap(\.self) + (patch.updates ?? []) {
                if let index = messages.firstIndex(where: { $0.id == change.id }), let content = change.content { messages[index].content = content }
            }
            let removed = Set(patch.removeIds ?? [])
            messages.removeAll { removed.contains($0.id) }
            if let order = patch.orderIds {
                let moved = order.compactMap { id in messages.first { $0.id == id } }
                messages = messages.filter { !order.contains($0.id) } + moved
            }
        } else if let header = line.set {
            take(header)
            if let all = header.messages { messages = all }
        } else if let message = line.message {
            // A message comes again once its tools are done.
            if let index = messages.lastIndex(where: { $0.id == message.id }) { messages[index] = message } else { messages.append(message) }
        } else if let header = line.header {
            take(header)
        }
    }

    private mutating func take(_ header: Header) {
        id = header.sessionId ?? id
        startedAt = time(header.startTime) ?? startedAt
        summary = header.summary ?? summary
        if let kind = header.kind { isChild = kind == "subagent" }
    }

    /// What he wrote, and when.
    var prompts: [Prompt] {
        messages.compactMap { one in one.isHis ? one.at.map { Prompt(at: $0, texts: [one.content.text, one.shown?.text ?? one.content.text]) } : nil }
    }

    /// Nil without a word from him.
    func facts(in folder: String) -> Facts? {
        guard let id, let startedAt, !isChild else { return nil }
        let his = messages.filter { $0.isHis && $0.at != nil }
        guard let first = his.first, let last = his.last, let lastAt = last.at else { return nil }
        let said = messages.filter { ["user", "gemini"].contains($0.type) }.compactMap(\.at).max() ?? lastAt
        var facts = Facts(sessionID: "gemini:\(id)", cwd: folder, firstPrompt: first.words, startedAt: startedAt, lastMessageAt: said, lastHumanAt: lastAt,
                          lastHumanText: last.words, title: summary.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 })
        facts.agent = Agent(id: "gemini", name: "Gemini CLI")
        facts.turnStartedAt = lastAt
        facts.lastTypedAt = messages.filter(\.isCancelled).compactMap(\.at).reduce(lastAt, max)
        if let reply = messages.last(where: { $0.type == "gemini" && $0.calls.isEmpty && !$0.content.text.isEmpty }), let at = reply.at {
            facts.lastReply = Reply(id: reply.id, at: at, forYou: parseForYou(reply.content.text))
        }
        return facts
    }

    /// For a process that began at `start`. Nil when the file doesn't tell.
    func status(since start: Date) -> ClaudeStatus? {
        // Nothing goes on by itself after a resume.
        guard let index = messages.lastIndex(where: { $0.isHis }), let at = messages[index].at else { return nil }
        guard at >= start.addingTimeInterval(-1) else { return .idle }
        var status: ClaudeStatus? = .busy
        for one in messages[(index + 1)...] {
            switch one.type {
            case "gemini" where !one.calls.isEmpty:
                status = one.calls.allSatisfy { $0 == "cancelled" } ? .idle : one.calls.allSatisfy { ["success", "error", "cancelled"].contains($0) } ? .busy : nil
            case "gemini":
                // Gemini writes a tool down only when it is done. Until then a reply before a tool, or before the question whether it may run,
                // looks exactly like the last one of a turn. Only his own closing line tells them apart.
                status = parseForYou(one.content.text) == nil ? nil : .idle
            case "info" where one.isCancelled || one.content.text.hasPrefix("Agent execution stopped"), "error" where one.content.text.hasPrefix("[API Error"):
                status = .idle
            case "info", "warning", "error":
                // Some of them end a turn.
                if status == .busy { status = nil }
            default: break
            }
        }
        return status
    }
}

private struct Message: Decodable {
    let id, type: String
    let at: Date?
    var content: Content
    let shown: Content?
    /// How its tools ended.
    let calls: [String]

    enum Key: String, CodingKey { case id, type, timestamp, content, displayContent, toolCalls }
    private struct Call: Decodable { let status: String? }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        id = try values.decode(String.self, forKey: .id)
        type = try values.decode(String.self, forKey: .type)
        at = time(try? values.decode(String.self, forKey: .timestamp))
        content = (try? values.decode(Content.self, forKey: .content)) ?? Content()
        shown = try? values.decode(Content.self, forKey: .displayContent)
        calls = ((try? values.decode([Call].self, forKey: .toolCalls)) ?? []).map { $0.status ?? "" }
    }

    var words: String { shown.flatMap { $0.text.isEmpty ? nil : $0.text } ?? content.text }
    /// Gemini's own rule, and what tools gave back isn't his either.
    var isHis: Bool {
        type == "user" && !content.isFromTool && !["/", "?", "<session_context>", "<hook_context>"].contains(where: content.text.hasPrefix)
            && !(content.text.isEmpty && !content.hasMore)
    }
    var isCancelled: Bool { type == "info" && content.text == "Request cancelled." }
}

/// A text, a part, or a list of both.
private struct Content: Decodable {
    var text = ""
    var isFromTool = false
    /// Such as a picture.
    var hasMore = false

    private struct Part: Decodable {
        let text: String?
        let isFromTool: Bool
        enum Key: String, CodingKey { case text, functionResponse }

        init(from decoder: any Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                (self.text, isFromTool) = (text, false)
            } else {
                let values = try decoder.container(keyedBy: Key.self)
                text = try? values.decode(String.self, forKey: .text)
                isFromTool = values.contains(.functionResponse)
            }
        }
    }

    init() {}
    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        let parts = try (try? value.decode([Part].self)) ?? [value.decode(Part.self)]
        text = parts.compactMap(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        isFromTool = parts.contains(where: \.isFromTool)
        hasMore = parts.contains { $0.text == nil }
    }
}

private struct Header: Decodable {
    let sessionId, startTime, kind, summary: String?
    let messages: [Message]?
}

private struct Patch: Decodable {
    struct Change: Decodable { let id: String, content: Content? }
    let change: Change?
    let updates: [Change]?
    let removeIds, orderIds: [String]?

    enum Key: String, CodingKey { case updates, removeIds, orderIds }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        change = try? Change(from: decoder)
        updates = try? values.decode([Change].self, forKey: .updates)
        removeIds = try? values.decode([String].self, forKey: .removeIds)
        orderIds = try? values.decode([String].self, forKey: .orderIds)
    }
}

private struct Line: Decodable {
    let rewindTo: String?
    let patch: Patch?
    let set, header: Header?
    let message: Message?

    enum Key: String, CodingKey { case rewindTo = "$rewindTo", patch = "$patch", set = "$set", id }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        rewindTo = try? values.decode(String.self, forKey: .rewindTo)
        patch = try? values.decode(Patch.self, forKey: .patch)
        set = try? values.decode(Header.self, forKey: .set)
        message = values.contains(.id) ? try? Message(from: decoder) : nil
        header = values.contains(.id) ? nil : try? Header(from: decoder)
    }
}
