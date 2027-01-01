import Foundation

/// Whose session it is, when it isn't Claude's.
public struct Agent: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
}

/// How to tell an agent among the programs in the terminals.
public struct KnownAgent: Codable, Equatable, Sendable {
    public let id, name: String
    /// With a slash it is a piece of the program's path, without one its file name. For a script it is the script's path that counts.
    public let programs: [String]
    /// An argument that means nobody sits in front of it.
    public let headless: [String]
}

/// The first one that fits counts.
public let builtInAgents = [
    KnownAgent(id: "opencode", name: "OpenCode", programs: ["opencode", "opencode.exe"], headless: []),
    KnownAgent(id: "gemini", name: "Gemini CLI", programs: ["gemini", "/@google/gemini-cli/bundle/gemini.js", "/@google/gemini-cli/dist/index.js"], headless: []),
    KnownAgent(id: "codex", name: "Codex", programs: ["codex"], headless: ["exec", "e", "review", "app-server", "mcp-server", "proto"]),
]

func agent(_ id: String) -> Agent {
    Agent(id: id, name: builtInAgents.first { $0.id == id }?.name ?? id)
}

/// What was found of all agents but Claude.
public struct AgentsFound: Equatable, Sendable {
    public var facts: [Facts] = []
    /// The open ones. Each also has its `facts`.
    public var live: [Live] = []
    /// Every id that may come back, or nil when some may be missing.
    public var known: Set<String>? = []
    var timedOut = false
    /// A missing history must not discard the user's saved state for that CLI.
    var historyIncomplete = false
}

/// One session, read afresh right before something is typed into it or its pane is closed.
public struct AgentNow: Equatable, Sendable {
    public let live: Live
    public let facts: Facts
    public let isPromptEmpty: Bool
}

public protocol AgentSessions: Sendable {
    /// `orca` is nil while it doesn't run. `taken` are the leaf ids of the panes Claude is in. Never throws: a source that fails keeps its last answer.
    func look(orca: (any Orca)?, taken: Set<String>, now: Date, forAction: Bool) -> AgentsFound
    /// The sessions some process still holds. Throws without a fresh, complete list.
    func loaded() throws(ActionError) -> Set<String>
    /// Throws `moved` when the session isn't proven to be in a pane of Orca at this moment, and `unreadable` when that can't be told.
    func check(_ id: String, orca: any Orca, now: Date) throws(ActionError) -> AgentNow
}
