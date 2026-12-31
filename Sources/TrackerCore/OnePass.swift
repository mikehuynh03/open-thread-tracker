import Foundation
import Synchronization

/// Orca for one pass: each of its two lists is asked for once, and the answer or the error is kept. So two readers cost one command.
final class OnePass: Orca {
    private let orca: any Orca
    private let trees = Mutex<Result<[OrcaWorktree], any Error>?>(nil)
    private let panes = Mutex<Result<OrcaTerminals, any Error>?>(nil)

    init(_ orca: any Orca) { self.orca = orca }

    func worktrees() throws -> [OrcaWorktree] {
        try trees.withLock { kept in
            let answer = kept ?? Result { try orca.worktrees() }
            kept = answer
            return answer
        }.get()
    }

    func terminals() throws -> OrcaTerminals {
        try panes.withLock { kept in
            let answer = kept ?? Result { try orca.terminals() }
            kept = answer
            return answer
        }.get()
    }

    func screen(_ terminal: String) throws -> OrcaScreen { try orca.screen(terminal) }
    func show(_ terminal: String) throws { try orca.show(terminal) }
    func send(_ text: String, to terminal: String) throws -> SendResult { try orca.send(text, to: terminal) }
    func close(_ terminal: String) throws { try orca.close(terminal) }
    func create(worktree: String, command: String, title: String) throws -> String { try orca.create(worktree: worktree, command: command, title: title) }
    func browserTabs() throws -> [OrcaBrowserTab] { try orca.browserTabs() }
    func show(browserTab id: String, in worktree: String) throws { try orca.show(browserTab: id, in: worktree) }
    func createBrowserTab(_ url: String, in worktree: String) throws { try orca.createBrowserTab(url, in: worktree) }
}
