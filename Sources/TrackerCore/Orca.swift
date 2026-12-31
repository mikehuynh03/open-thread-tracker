import Foundation

public struct OrcaWorktree: Equatable, Sendable {
    public let id: String
    public let path: String
    /// Orca's own name for the project, as in its sidebar.
    public let project: String
    public let isActive: Bool
    /// What each agent last said it was doing, by pane key. Empty when it said nothing since its last start.
    public let statusLines: [String: String]

    public init(id: String, path: String, project: String, isActive: Bool, statusLines: [String: String]) {
        self.id = id
        self.path = path
        self.project = project
        self.isActive = isActive
        self.statusLines = statusLines
    }
}

public struct OrcaPane: Equatable, Sendable {
    public let handle: String
    /// `tabId:leafId`, the same text as `ORCA_PANE_KEY` in the pane's programs.
    public let paneKey: String
    public let worktreeID: String
    public let worktreePath: String

    public init(handle: String, paneKey: String, worktreeID: String, worktreePath: String) {
        self.handle = handle
        self.paneKey = paneKey
        self.worktreeID = worktreeID
        self.worktreePath = worktreePath
    }
}

public struct OrcaTab: Equatable, Sendable {
    public let worktreeID: String
    public let id: String
    public let title: String?
    public let activeLeafID: String?
    /// The tab on show in its worktree (one per side when the window is split).
    public let isActive: Bool

    public init(worktreeID: String, id: String, title: String?, activeLeafID: String?, isActive: Bool) {
        self.worktreeID = worktreeID
        self.id = id
        self.title = title
        self.activeLeafID = activeLeafID
        self.isActive = isActive
    }
}

public struct OrcaTerminals: Equatable, Sendable {
    public let panes: [OrcaPane]
    public let tabs: [OrcaTab]

    public init(panes: [OrcaPane], tabs: [OrcaTab]) {
        self.panes = panes
        self.tabs = tabs
    }
}

public struct OrcaBrowserTab: Equatable, Sendable {
    public let id: String
    public let url: String
    public let worktreeID: String?

    public init(id: String, url: String, worktreeID: String?) {
        self.id = id
        self.url = url
        self.worktreeID = worktreeID
    }
}

public struct OrcaScreen: Equatable, Sendable {
    public let lines: [String]
    /// Only `screen` is what the terminal really shows.
    public let source: String?
    /// Text in the prompt that isn't sent. Orca leaves it out of `lines`.
    public let draft: String?

    public init(lines: [String], source: String?, draft: String?) {
        self.lines = lines
        self.source = source
        self.draft = draft
    }
}

public struct SendResult: Equatable, Sendable {
    /// `input_accepted`, then `turn_started` once Claude is seen to start.
    public let stages: [String]
    /// Why Orca did not accept the text. Nothing was sent then.
    public let blocked: String?

    public init(stages: [String], blocked: String?) {
        self.stages = stages
        self.blocked = blocked
    }
}

public protocol Orca: Sendable {
    func worktrees() throws -> [OrcaWorktree]
    func terminals() throws -> OrcaTerminals
    func screen(_ terminal: String) throws -> OrcaScreen
    func show(_ terminal: String) throws
    func send(_ text: String, to terminal: String) throws -> SendResult
    /// Closes one pane. The other half of a split tab stays.
    func close(_ terminal: String) throws
    /// Starts a terminal and shows it. `worktree` is an exact `OrcaWorktree.id`. Returns the new terminal's handle.
    func create(worktree: String, command: String, title: String) throws -> String
    func browserTabs() throws -> [OrcaBrowserTab]
    func show(browserTab id: String, in worktree: String) throws
    /// Opens a page beside what is on show in the worktree.
    func createBrowserTab(_ url: String, in worktree: String) throws
}

public enum OrcaError: Error, Equatable {
    case refused(String)
    /// The same, and Orca says itself that nothing was done.
    case unsent(String)
    case unreadable
}

#if os(macOS)
public let orcaApp = URL(filePath: "/Applications/Orca.app", directoryHint: .isDirectory)
#else
/// Only for its name.
let orcaApp = URL(filePath: "/orca-ide")
#endif

public struct OrcaCLI: Orca {
    private let path: @Sendable () -> String?

    #if os(macOS)
    public init(path: String = orcaApp.appending(path: "Contents/Resources/bin/orca").path) { self.path = { path } }
    #else
    public init(path: String) { self.path = { path } }

    /// The command that comes with the Orca that runs. There is no one place for it.
    public init(beside program: @escaping @Sendable () -> String?) {
        path = {
            program().map { program in
                let bin = URL(filePath: program).deletingLastPathComponent().appending(path: "resources/bin")
                #if os(Windows)
                return nativePath(bin.appending(path: "orca.exe"))
                #else
                return bin.appending(path: "orca-ide").path
                #endif
            }
        }
    }
    #endif

    public func worktrees() throws -> [OrcaWorktree] {
        struct Result: Decodable {
            struct Worktree: Decodable {
                struct Agent: Decodable {
                    struct Status: Decodable { let message: String? }
                    let paneKey: String
                    let programStatus: Status?
                }
                let worktreeId, path, repo: String
                let isActive: Bool
                let agents: [Agent]
            }
            let worktrees: [Worktree]
        }
        return try call(Result.self, ["worktree", "ps", "--limit", "10000"]).worktrees.map { tree in
            let lines = tree.agents.compactMap { agent in agent.programStatus.map { (agent.paneKey, $0.message ?? "") } }
            return OrcaWorktree(id: tree.worktreeId, path: tree.path, project: tree.repo, isActive: tree.isActive,
                                statusLines: Dictionary(lines) { $1 })
        }
    }

    public func terminals() throws -> OrcaTerminals {
        struct Result: Decodable {
            struct Terminal: Decodable { let handle, worktreeId, worktreePath, tabId, leafId: String }
            struct Layout: Decodable {
                let worktreeId: String
                let root: LayoutNode
            }
            let terminals: [Terminal]
            let visualLayouts: [Layout]
        }
        let result = try call(Result.self, ["terminal", "list", "--include-visual-layouts", "--limit", "10000"])
        return OrcaTerminals(
            panes: result.terminals.map {
                OrcaPane(handle: $0.handle, paneKey: "\($0.tabId):\($0.leafId)", worktreeID: $0.worktreeId, worktreePath: $0.worktreePath)
            },
            tabs: result.visualLayouts.flatMap { layout in
                layout.root.groups.flatMap { group in
                    group.tabs.map {
                        OrcaTab(worktreeID: layout.worktreeId, id: $0.tabId, title: $0.title, activeLeafID: $0.activeLeafId, isActive: $0.tabId == group.activeTabId)
                    }
                }
            })
    }

    public func screen(_ terminal: String) throws -> OrcaScreen {
        struct Result: Decodable {
            struct Terminal: Decodable {
                let tail: [String]
                let source, draft: String?
            }
            let terminal: Terminal
        }
        let read = try call(Result.self, ["terminal", "read", "--terminal", terminal, "--screen"]).terminal
        return OrcaScreen(lines: read.tail, source: read.source, draft: read.draft)
    }

    public func show(_ terminal: String) throws {
        struct Result: Decodable {
            struct Focus: Decodable { let navigated: Bool? }
            let focus: Focus
        }
        if try call(Result.self, ["terminal", "switch", "--terminal", terminal]).focus.navigated == false {
            throw OrcaError.refused("not_navigated")
        }
    }

    public func send(_ text: String, to terminal: String) throws -> SendResult {
        struct Result: Decodable {
            struct Send: Decodable {
                struct Prompt: Decodable { let stages: [String] }
                let accepted: Bool
                let refusedReason: String?
                let prompt: Prompt?
            }
            let send: Send
        }
        // `--text=`, because orca reads a separate argument that starts with -- as another option.
        let send = try call(Result.self, ["terminal", "send", "--terminal", terminal, "--text=\(text)", "--enter", "--wait-submit", "8"], timeout: 12).send
        return SendResult(stages: send.prompt?.stages ?? [], blocked: send.accepted ? nil : send.refusedReason ?? "refused")
    }

    public func close(_ terminal: String) throws {
        struct Result: Decodable {}
        _ = try call(Result.self, ["terminal", "close", "--terminal", terminal])
    }

    public func create(worktree: String, command: String, title: String) throws -> String {
        struct Result: Decodable {
            struct Terminal: Decodable { let handle: String }
            let terminal: Terminal
        }
        return try call(Result.self, ["terminal", "create", "--worktree", selector(worktree), "--command=\(command)", "--title=\(title)", "--focus"]).terminal.handle
    }

    public func browserTabs() throws -> [OrcaBrowserTab] {
        struct Result: Decodable {
            struct Tab: Decodable {
                let browserPageId, url: String
                let worktreeId: String?
            }
            let tabs: [Tab]
        }
        return try call(Result.self, ["tab", "list", "--worktree", "all"]).tabs.map { OrcaBrowserTab(id: $0.browserPageId, url: $0.url, worktreeID: $0.worktreeId) }
    }

    // Orca answers these two only once the page has loaded.
    public func show(browserTab id: String, in worktree: String) throws {
        struct Result: Decodable {}
        _ = try call(Result.self, ["tab", "switch", "--page", id, "--worktree", selector(worktree), "--focus"], timeout: 15)
    }

    public func createBrowserTab(_ url: String, in worktree: String) throws {
        struct Result: Decodable {}
        _ = try call(Result.self, ["tab", "create", "--url", url, "--worktree", selector(worktree), "--split", "right", "--focus"], timeout: 15)
    }

    private func selector(_ worktree: String) -> String { worktree.hasPrefix("folder:") ? worktree : "id:\(worktree)" }

    private func call<Result: Decodable>(_ type: Result.Type, _ arguments: [String], timeout: TimeInterval = 5) throws -> Result {
        guard let path = path() else { throw OrcaError.unreadable }
        let answer = try runCommand(path, arguments + ["--json"], timeout: timeout).output
        if let refusal = try? JSONDecoder().decode(Refusal.self, from: answer) {
            throw refusal.error.isUnsent ? OrcaError.unsent(refusal.error.code) : .refused(refusal.error.code)
        }
        guard let result = try? JSONDecoder().decode(Answer<Result>.self, from: answer).result else { throw OrcaError.unreadable }
        return result
    }
}

private struct Answer<Result: Decodable>: Decodable { let result: Result }

private struct Refusal: Decodable {
    struct Reason: Decodable {
        struct Effects: Decodable { let requestSent, effectsApplied: Bool? }
        let code: String
        let isUnsent: Bool

        enum Key: String, CodingKey { case code, data }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            code = try values.decode(String.self, forKey: .code)
            // Each error puts something else in it.
            let effects = try? values.decode(Effects.self, forKey: .data)
            isUnsent = effects?.requestSent == false || effects?.effectsApplied == false
        }
    }
    let error: Reason
}

/// Orca draws a worktree as one group of tabs, or as a split of two nodes, and so on down.
private struct LayoutNode: Decodable {
    struct Group: Decodable {
        struct Tab: Decodable {
            let tabId: String
            let title, activeLeafId: String?
        }
        let activeTabId: String?
        let tabs: [Tab]
    }
    let groups: [Group]

    enum Key: String, CodingKey { case type, first, second }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        groups = try values.decode(String.self, forKey: .type) == "split"
            ? values.decode(LayoutNode.self, forKey: .first).groups + values.decode(LayoutNode.self, forKey: .second).groups
            : [Group(from: decoder)]
    }
}
