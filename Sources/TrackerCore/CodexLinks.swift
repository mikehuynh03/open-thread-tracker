import Foundation
#if os(macOS)
import Darwin

/// The sessions a process has open, by the lock files it holds. Never tries a lock itself: that could stop Codex for a moment.
/// Throws when it can't be told, also for a process that is gone: one without locks looks like one that a daemon serves.
func codexLocks(heldBy pid: Int32, home: URL, query: (Int32, Int32, Int32, UnsafeMutableRawPointer?, Int32) -> Int32 = proc_pidfdinfo) throws -> Set<String> {
    let folder = home.appending(path: "thread-writer-locks").path(percentEncoded: false)
    errno = 0
    let real = realPath(folder)
    // Codex makes the folder with its first session.
    guard real != nil || errno == ENOENT else { throw LiveSessionsError.unreadable }
    let size = MemoryLayout<proc_fdinfo>.stride
    var files: [proc_fdinfo] = []
    var used = 0
    repeat {
        files = Array(repeating: proc_fdinfo(), count: max(256, files.count * 2))
        used = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * size))) / size
        guard used > 0 else { throw LiveSessionsError.unreadable }
    } while used == files.count
    guard let real else { return [] }
    return try Set(files.prefix(used).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) }.compactMap { file in
        var info = vnode_fdinfowithpath()
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        errno = 0
        guard query(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else {
            // Only a descriptor gone since the list was made can be left out.
            guard errno == EBADF || errno == ENOENT || errno == ESRCH else { throw LiveSessionsError.unreadable }
            return nil
        }
        let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard path.hasPrefix(real + "/"), path.hasSuffix(".lock") else { return nil }
        let id = String(path.dropFirst(real.count + 1).dropLast(5))
        return UUID(uuidString: id) == nil ? nil : id
    })
}

#endif
import Synchronization

enum CodexScreen {
    /// The one of `ids` that stands under the prompt, also when it wraps over two rows.
    /// Nil too while he has words in the prompt: they run on below it, and an id among them would look the same.
    static func id(on screen: OrcaScreen, among ids: Set<String>) -> String? {
        guard let below = belowEmptyPrompt(screen) else { return nil }
        // A row break can end the id before the hints, but can't start a field inside a folder or name.
        var found = Set<String>()
        for field in below.joined(separator: "\n").split(separator: "·") {
            let rows = field.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
            var candidate = ""
            for row in rows.prefix(2) {
                candidate += row.trimmingCharacters(in: .whitespaces)
                if ids.contains(candidate) { found.insert(candidate) }
            }
        }
        return found.count == 1 ? found.first : nil
    }

    /// Only the placeholder, no menu, and no turn that runs.
    static func isPromptEmpty(_ screen: OrcaScreen) -> Bool {
        belowEmptyPrompt(screen) != nil && !isAtMenu(screen) && !screen.lines.contains { $0.contains("esc to interrupt") }
    }

    /// The menu stands in place of the prompt, so the last mark is the selected choice or his last message.
    static func isAtMenu(_ screen: OrcaScreen) -> Bool {
        guard screen.source == "screen" else { return false }
        let start = screen.lines.lastIndex(where: hasPromptMark) ?? 0
        return screen.lines[start...].contains { $0.contains("Press enter to confirm") || $0.contains("enter to submit") }
    }

    private static func hasPromptMark(_ line: String) -> Bool { line.hasPrefix("›") || line.hasPrefix("»") }

    private static func belowEmptyPrompt(_ screen: OrcaScreen) -> ArraySlice<String>? {
        // In a session without messages Codex lets dots drift over the blank cells.
        let lines = screen.lines.map { $0.replacing(#/[\u{2800}-\u{28FF}]/#, with: " ") }
        guard screen.source == "screen", screen.draft ?? "" == "", let prompt = lines.lastIndex(where: hasPromptMark),
              lines[prompt].trimmingCharacters(in: .whitespaces).dropFirst() == " Ask Codex to do anything" else { return nil }
        // Recalled images leave the placeholder in place, one blank row below them.
        let above = lines[..<prompt].last { !$0.allSatisfy(\.isWhitespace) }
        guard above?.wholeMatch(of: #/\s*\[Image #\d+\]\s*/#) == nil else { return nil }
        return lines[(prompt + 1)...]
    }
}

/// Which session each Codex terminal shows.
final class CodexLinks: Sendable {
    /// Only a certain one may be typed into. `id` can be a session without a file: a new one before its first message.
    struct Link: Equatable, Sendable { let id: String; let isCertain: Bool }

    private struct Seen {
        let startedAt: Date
        let locks: Set<String>
        let at: Double
        /// The last id read, and whether it was seen with these locks.
        let id: String?
        let isCertain: Bool
    }

    private let seen = Mutex<[Int32: Seen]>([:])

    /// `held` are the locks of each terminal's own process, `served` those of the daemons. A terminal that is missing in `held` gets no link.
    /// `sessions` has the folder and start of each of his. `screen` reads one pane, and is nil outside Orca.
    func links(of terminals: [AgentProcess], held: [Int32: Set<String>], served: Set<String>, sessions: [String: CodexFiles.Session],
               screen: (AgentProcess) -> OrcaScreen?, uptime: Double) -> [Int32: Link] {
        let codex = terminals.filter { $0.agent.id == "codex" }
        let before = seen.withLock { $0 }
        var now: [Int32: Seen] = [:]
        var links: [Int32: Link] = [:]
        for one in codex {
            guard let own = held[one.pid] else { continue }
            let locks = own.isEmpty ? served : own
            let last = look(at: one, locks: locks, before: before[one.pid], screen: screen, uptime: uptime)
            now[one.pid] = last
            if let id = last.id, locks.contains(id) {
                links[one.pid] = Link(id: id, isCertain: last.isCertain)
            } else if !own.isEmpty {
                // After /new the process can keep the old lock too.
                let his = own.compactMap { id in
                    sessions[id].map { ($0.facts.lastHumanAt ?? $0.facts.startedAt, $0.facts.startedAt, id) }
                }
                if let (_, _, id) = his.max(by: <) { links[one.pid] = Link(id: id, isCertain: false) }
            } else if let resume = one.arguments.firstIndex(of: "resume"), let id = one.arguments[resume...].first(where: served.contains) {
                // True until his first `/new`.
                links[one.pid] = Link(id: id, isCertain: false)
            }
        }
        seen.withLock { $0 = now }

        let claims = Dictionary(grouping: links.values, by: \.id)
        // One session never stands in two terminals. Of two guesses, or two that both seem certain, neither counts.
        links = links.filter { _, link in claims[link.id]!.count == 1 || link.isCertain && claims[link.id]!.count(where: \.isCertain) == 1 }
        let unlinked = codex.filter { links[$0.pid] == nil }
        for one in unlinked where held[one.pid]?.isEmpty == true {
            guard let folder = one.folder, unlinked.count(where: { $0.folder == folder }) == 1 else { continue }
            let fitting = served.filter { id in
                claims[id] == nil && sessions[id].map { $0.facts.cwd == folder && $0.facts.startedAt >= one.process.startedAt } == true
            }
            if fitting.count == 1 { links[one.pid] = Link(id: fitting.first!, isCertain: false) }
        }
        return links
    }

    /// He can switch between loaded sessions without changing the locks.
    private func look(at one: AgentProcess, locks: Set<String>, before: Seen?, screen: (AgentProcess) -> OrcaScreen?, uptime: Double) -> Seen {
        let old = before?.startedAt == one.process.startedAt ? before : nil
        let sameLocks = old?.locks == locks
        if let old, sameLocks, uptime - old.at < 15 || (old.isCertain && locks.count == 1) { return old }
        let id = locks.isEmpty ? nil : screen(one).flatMap { CodexScreen.id(on: $0, among: locks) }
        // Typing and menus hide the id. Actions check the screen again.
        return Seen(startedAt: one.process.startedAt, locks: locks, at: uptime, id: id ?? old?.id, isCertain: id != nil || (sameLocks && old?.isCertain == true))
    }
}
