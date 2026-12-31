import Foundation

/// Most urgent first, which is also the stepping order. Only `needsYou` waits for his answer. `stopped` may want nothing, and goes once he opens it.
public enum SessionState: Comparable, CaseIterable, Sendable { case needsYou, stopped, running, resting }

public struct Session: Equatable, Sendable {
    public let facts: Facts
    public let live: Live?
    public let number: Int?
    /// Its first message or its tab says which one of the thread it is. The one that only wrote the handoff is number 1 without that.
    let saysItsNumber: Bool
    public let state: SessionState

    /// A menu is open in the session, so nothing can be answered from the row, whatever its last reply asked. Offer only Open.
    public var isAtMenu: Bool { live?.status == .waiting }
    /// A busy Codex keeps working in its daemon after a close. Other agents only support Open.
    var canUsePane: Bool {
        guard let live, live.orca != nil, !live.opensOnly else { return false }
        return facts.agent == nil || (facts.agent?.id == "codex" && live.isStatusKnown && live.status == .idle)
    }
    /// Something runs in it, or waits at a menu, whatever its last reply said.
    public var isWorking: Bool { live.map { $0.status != .idle } ?? false }
}

public extension Facts {
    /// The last reply, unless he has written since. Only its question is still open.
    var openReply: Reply? { lastReply.flatMap { lastHumanAt ?? .distantPast > $0.at ? nil : $0 } }
}

public struct SessionThread: Equatable, Sendable {
    /// The thread's name, its handoff file or its only session's id.
    public let key: String
    public let name: String
    public let project: String
    /// Oldest first, never empty.
    public let sessions: [Session]
    public let state: SessionState
}

/// Every thread to show, in stepping order. `clears` holds each `/clear` by the session that came after it.
public func buildThreads(facts: [Facts], live: [Live], worktrees: [OrcaWorktree], saved: Saved, clears: [String: Clear] = [:], now: Date) -> [SessionThread] {
    let open = Dictionary(live.map { ($0.sessionID, $0) }) { first, _ in first }
    // The session after a `/clear` sits in the old one's tab, so that name says nothing about it.
    let tabNames = live.reduce(into: saved.tabName) { names, session in names[session.sessionID] = session.tabName ?? names[session.sessionID] }
        .filter { clears[$0.key] == nil }
    let clearedAt = Dictionary(clears.values.flatMap { clear in clear.sessionIDs.map { ($0, clear.at) } }, uniquingKeysWith: max)
    return groups(facts, tabNames).compactMap { group -> (thread: SessionThread, lastMessageAt: Date)? in
        // Deleted and cleared sessions are dropped after the states are set, so deleting one never wakes the one before it.
        let sessions = group.members.enumerated().map { index, member in
            let id = member.facts.sessionID
            let isUnknown = member.facts.agent != nil && open[id]?.isStatusKnown == false
            let next = index + 1 < group.members.count ? group.members[index + 1].facts.startedAt : nil
            return Session(facts: member.facts, live: open[id], number: member.number, saysItsNumber: member.saysItsNumber,
                           state: isUnknown ? .resting : state(of: member.facts, status: open[id]?.status, nextStartedAt: next, seenAt: saved.seenAt[id]))
        }.filter { session in
            let id = session.facts.sessionID
            guard let doneAt = [saved.deletedAt[id], clearedAt[id]].compactMap({ $0 }).max() else { return true }
            return session.facts.lastHumanAt ?? .distantPast > doneAt
        }
        guard let newest = sessions.last, let lastMessageAt = sessions.map(\.facts.lastMessageAt).max(), let state = sessions.map(\.state).min(),
              sessions.contains(where: { $0.live != nil }) || now.timeIntervalSince(lastMessageAt) < 7 * 24 * 3600 else { return nil }
        let project = filled(newest.live?.project ?? "") ?? filled(project(of: newest.facts.cwd, among: worktrees)) ?? "Unknown folder"
        return (SessionThread(key: group.key, name: group.name, project: project, sessions: sessions, state: state), lastMessageAt)
    }.sorted {
        ($0.thread.state, $1.lastMessageAt, $0.thread.key) < ($1.thread.state, $0.lastMessageAt, $1.thread.key)
    }.map(\.thread)
}

public func needsYouCount(_ threads: [SessionThread]) -> Int {
    threads.count { $0.state == .needsYou }
}

private func state(of facts: Facts, status: ClaudeStatus?, nextStartedAt: Date?, seenAt: Date?) -> SessionState {
    guard let status else { return .resting }
    if status == .busy { return .running }
    if status == .waiting { return .needsYou }
    let lastHumanAt = facts.lastHumanAt ?? .distantPast
    if let nextStartedAt, lastHumanAt <= nextStartedAt { return .resting }

    switch facts.openReply?.forYou {
    case .ask: return .needsYou
    case .nothing: return .resting
    case nil:
        if status == .shell { return .running }
        // With no reply to his last message, Claude crashed, was stopped or said nothing.
        return seenAt ?? .distantPast > facts.openReply?.at ?? lastHumanAt ? .resting : .stopped
    }
}

/// Orca's name for it, else that of the repo's folder, also from deeper inside and from another worktree of it.
func project(of cwd: String, among worktrees: [OrcaWorktree]) -> String {
    closestWorktrees(to: cwd, among: worktrees).first?.project ?? folders(in: checkout(cwd)?.path ?? cwd).last.map(String.init) ?? cwd
}

/// The worktrees with the longest path around `cwd`. There can be more than one, because Orca lets workspaces share a path.
func closestWorktrees(to cwd: String, among worktrees: [OrcaWorktree]) -> [OrcaWorktree] {
    let inside = folders(in: cwd)
    let around = worktrees.filter { inside.starts(with: folders(in: $0.path), by: isSameFolder) }
    let longest = around.map(\.path.count).max()
    return around.filter { $0.path.count == longest }
}

// MARK: Grouping

private struct Group {
    let key: String
    var name: String
    var members: [(facts: Facts, number: Int?, saysItsNumber: Bool)] = []
    /// The handoff file its oldest session started from.
    var file: String?
}

/// `<name>-<number>`, as in a handoff's first message or a tab.
private struct Title {
    let name: String
    let number: Int?
    var key: String { name.lowercased() }
}

private func groups(_ facts: [Facts], _ tabNames: [String: String]) -> [Group] {
    // Another agent's session is a thread of its own, or it would put the one before it in Claude's thread to rest.
    let others = facts.filter { $0.agent != nil }.map { facts in
        Group(key: facts.sessionID, name: tabNames[facts.sessionID] ?? facts.title ?? firstLine(of: facts.firstPrompt), members: [(facts, nil, false)])
    }
    let sessions = facts.filter { $0.agent == nil }.sorted { ($0.startedAt, $0.sessionID) < ($1.startedAt, $1.sessionID) }.map { facts in
        (facts: facts, file: handoffFile(in: facts.firstPrompt),
         title: titleInPrompt(facts.firstPrompt) ?? tabNames[facts.sessionID].flatMap(titleOfTab))
    }
    var threadsByFile: [String: Set<String>] = [:]
    for case let (_, file?, title?) in sessions { threadsByFile[file, default: []].insert(title.key) }

    var groups: [String: Group] = [:]
    for (facts, file, title) in sessions {
        let named = file.flatMap { threadsByFile[$0] } ?? []
        let key = title?.key ?? (named.count == 1 ? named.first : nil) ?? file ?? facts.sessionID
        var group = groups[key] ?? Group(key: key, name: file.map { spaced(URL(filePath: $0).deletingPathExtension().lastPathComponent) }
            ?? tabNames[facts.sessionID] ?? facts.title ?? firstLine(of: facts.firstPrompt))
        if let title { group.name = spaced(title.name) }
        group.members.append((facts, title?.number, title != nil))
        // A file that two named threads start from says nothing about who began either.
        if named.count < 2 { group.file = group.file ?? file }
        groups[key] = group
    }

    let threadOfFile = Dictionary(groups.values.compactMap { group in group.file.map { ($0, group.key) } }) { first, _ in first }
    for (writer, _, title) in sessions where title == nil {
        func isFirst(in group: Group) -> Bool { group.members[0].facts.sessionID == writer.sessionID }
        let begun = writer.handoffsWritten.first { file in
            guard let group = threadOfFile[file].flatMap({ groups[$0] }), !group.members.contains(where: { $0.number == 1 }),
                  sessions.first(where: { $0.facts.handoffsWritten.contains(file) })?.facts.sessionID == writer.sessionID else { return false }
            return isFirst(in: group) || groups[writer.sessionID] != nil && group.members[0].facts.startedAt > writer.startedAt
        }
        guard let begun, let key = threadOfFile[begun], var group = groups[key] else { continue }
        if isFirst(in: group) {
            group.members[0].number = 1
        } else {
            group.members.insert((writer, 1, false), at: 0)
            groups[writer.sessionID] = nil
        }
        groups[key] = group
    }
    return groups.values + others
}

private func spaced(_ name: String) -> String { name.replacing("-", with: " ") }

// The two below run on every message every few seconds. A plain search first keeps the slow patterns to where they can match.

private func titleInPrompt(_ prompt: String) -> Title? {
    guard let start = prompt.range(of: "You are session")?.lowerBound else { return nil }
    return prompt[start...].firstMatch(of: #/You are session\s+["'`*“‘]*([\w-]*\w)-(\d+)(?![\w-])/#).map { Title(name: String($0.1), number: Int($0.2)) }
}

/// The first handoff file a message names, with `~` written out so it matches the paths tools write to.
private func handoffFile(in prompt: String) -> String? {
    #if os(Windows)
    guard prompt.contains(".claude") else { return nil }
    let prompt = prompt.replacing("\\", with: "/"), path = #/(~|(?:[A-Za-z]:)?/[^\s"'`<>(),]*)(/\.claude/handoffs/[^\s"'`<>(),]+?\.md)\b/#
    #else
    let path = #/(~|/[^\s"'`<>(),]*)(/\.claude/handoffs/[^\s"'`<>(),]+?\.md)\b/#
    #endif
    guard let folder = prompt.range(of: "/.claude/handoffs/")?.lowerBound else { return nil }
    let start = prompt[..<folder].lastIndex(where: \.isWhitespace) ?? prompt.startIndex
    return prompt[start...].firstMatch(of: path).map { match in
        plainShellPath((match.1 == "~" ? homeFolder : String(match.1)) + match.2)
    }
}

/// A name needs a letter here, so a tab that starts with a date is no thread.
private func titleOfTab(_ tab: String) -> Title? {
    tab.prefixMatch(of: #/([\w-]*\w)-(\d+)(?![\w-])/#).flatMap { $0.1.contains(where: \.isLetter) ? Title(name: String($0.1), number: Int($0.2)) : nil }
}

func firstLine(of prompt: String) -> String {
    // What Claude Code and T3 Code put before the words themselves.
    let line = prompt.split(whereSeparator: \.isNewline).first { line in
        !line.allSatisfy(\.isWhitespace) && !line.hasPrefix("<pasted_content")
            && line != "[T3 Code: this message came through T3 Code's tools, not from the user typing in this chat.]"
    }
    return String((line ?? "").prefix(80))
}
