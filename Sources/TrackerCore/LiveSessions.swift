import Foundation
import Synchronization

public enum ClaudeStatus: String, Sendable {
    case busy, idle, shell
    /// A menu is open, and Claude can't go on until he picks something in it.
    case waiting
}

public enum Spot: Equatable, Sendable {
    case orca(OrcaSpot)
    case app(OtherApp)
}

/// One pane of Orca.
public struct OrcaSpot: Equatable, Sendable {
    public let paneKey: String
    public let terminal: String
    public let worktreeID: String
}

public struct Live: Equatable, Sendable {
    public let sessionID: String
    public internal(set) var status: ClaudeStatus
    /// False when Claude wrote a status this app does not know, or none. `status` is then only a guess for the row.
    public let isStatusKnown: Bool
    /// Claude's own words with `waiting`: "permission prompt" or "input needed".
    public let waitingFor: String?
    public let spot: Spot
    public let project: String
    public let tabName: String?
    public let statusLine: String?
    public let isFront: Bool

    /// Nil when it runs in another app. Whatever types into a session or closes it asks for this, so it can't reach one there.
    public var orca: OrcaSpot? { if case .orca(let pane) = spot { pane } else { nil } }
    public var otherApp: OtherApp? { if case .app(let app) = spot { app } else { nil } }

    public init(sessionID: String, status: ClaudeStatus, isStatusKnown: Bool = true, waitingFor: String? = nil, paneKey: String, terminal: String, worktreeID: String, project: String,
                tabName: String?, statusLine: String?, isFront: Bool) {
        self.init(sessionID: sessionID, status: status, isStatusKnown: isStatusKnown, waitingFor: waitingFor,
                  spot: .orca(OrcaSpot(paneKey: paneKey, terminal: terminal, worktreeID: worktreeID)), project: project, tabName: tabName, statusLine: statusLine, isFront: isFront)
    }

    public init(sessionID: String, status: ClaudeStatus, isStatusKnown: Bool = true, waitingFor: String? = nil, spot: Spot, project: String,
                tabName: String? = nil, statusLine: String? = nil, isFront: Bool = false) {
        self.sessionID = sessionID
        self.status = status
        self.isStatusKnown = isStatusKnown
        self.waitingFor = waitingFor
        self.spot = spot
        self.project = project
        self.tabName = tabName
        self.statusLine = statusLine
        self.isFront = isFront
    }
}

public enum LiveSessionsError: Error {
    case unreadable, transcript
    /// A session runs in Orca, and Orca itself doesn't.
    case noOrca
}

/// A running Claude, as `ps` shows it.
public struct ClaudeProcess: Equatable, Sendable {
    public let environment: [String: String]
    public let tty: String
    public let isForeground: Bool
    public let startedAt: Date
    /// The app around it, and the numbers of this process and those in between.
    public let app: URL?
    public let parents: [Int32]

    public init(environment: [String: String], tty: String, isForeground: Bool, startedAt: Date, app: URL? = nil, parents: [Int32] = []) {
        self.environment = environment
        self.tty = tty
        self.isForeground = isForeground
        self.startedAt = startedAt
        self.app = app
        self.parents = parents
    }
}

/// The Claude sessions open in a terminal or in T3 Code right now, and Orca's worktrees. `t3` is T3's own list. `orca` is nil while it isn't running, or isn't there at all. `process` is nil for a pid that is gone or isn't Claude.
/// `running` has every session a Claude runs anywhere, also those without a known pane, by the number of its process.
/// `closedInT3` has the ones T3 has taken off its list of open threads but hasn't stopped yet.
/// Throws when anything can't be read, because a session left out looks closed: keep the last good answer then.
/// `onUnsure` can choose otherwise. It hears which process can't be told, its session if that is known, and why.
public func liveSessions(orca: (any Orca)?, claudeSessionsFolder: URL, t3: [String: T3Thread] = [:], now: Date = .now, process: (Int32) throws -> ClaudeProcess?,
                         onUnsure: (Int32, String?, any Error) throws -> Void = { throw $2 }) throws
    -> (live: [Live], worktrees: [OrcaWorktree], running: [Int32: String], closedInT3: Set<String>) {
    var running: [Int32: String] = [:]
    var claims: [String: [(session: Running, process: ClaudeProcess)]] = [:]
    var others: [(session: Running, process: ClaudeProcess)] = []
    // Their project comes from the transcript, because that is there with and without a process.
    var threads = t3.filter { $0.value.open?.contains(now) == true }
    var inT3: [Live] = []
    var closedInT3: Set<String> = []
    for file in try claudeFiles(in: claudeSessionsFolder) where file.pathExtension == "json" {
        guard let session = readRunning(file) else {
            guard let pid = Int32(file.deletingPathExtension().lastPathComponent) else { continue }
            do { if try process(pid) != nil { throw LiveSessionsError.unreadable } } catch { try onUnsure(pid, nil, error) }
            continue
        }
        // A `claude -p` or background Claude started by a session inherits that session's pane.
        let thread = session.entrypoint == "t3-code" ? t3[session.sessionId] : nil
        guard session.kind == "interactive", session.entrypoint == "cli" || thread != nil else {
            // One that can't be checked counts as running. It has no place on the row, so it is no reason to stop.
            do { if try find(session, process) == nil { continue } } catch {}
            running[session.pid] = session.sessionId
            threads[session.sessionId] = nil
            continue
        }
        let found: ClaudeProcess?
        do { found = try find(session, process) } catch {
            threads[session.sessionId] = nil
            try onUnsure(session.pid, session.sessionId, error)
            continue
        }
        guard let process = found else { continue }
        running[session.pid] = session.sessionId
        threads[session.sessionId] = nil
        if let thread {
            if thread.open?.contains(now) == true {
                inT3.append(session.live(at: OtherApp(app: nil, link: thread.link), project: ""))
            } else {
                closedInT3.insert(session.sessionId)
            }
            continue
        }
        // So does an editor opened from the pane, with every Claude in it, but it names itself here.
        // Not every one does. Orca's own terminals run in Orca.app or in a helper, Orca Agents.app.
        guard process.app?.lastPathComponent.lowercased().hasPrefix("orca") ?? true, process.environment["TERM_PROGRAM"] == "Orca",
              let key = process.environment["ORCA_PANE_KEY"], !key.isEmpty else {
            others.append((session, process))
            continue
        }
        claims[leaf(key), default: []].append((session, process))
    }

    if orca == nil, !claims.isEmpty { throw LiveSessionsError.noOrca }
    // Without a session in Orca nothing depends on it but some names.
    let worktrees = claims.isEmpty ? (try? orca?.worktrees()) ?? [] : try orca?.worktrees() ?? []
    let terminals = claims.isEmpty ? nil : try orca?.terminals()
    let live = (terminals?.panes ?? []).compactMap { pane -> Live? in
        // Orca gives a pane a new tab id when it moves to its own tab. Only the leaf id stays.
        let leafID = leaf(pane.paneKey)
        guard let one = claims[leafID].flatMap(owner) else { return nil }
        let worktree = worktrees.first { $0.id == pane.worktreeID }
        let tab = terminals?.tabs.first { $0.worktreeID == pane.worktreeID && pane.paneKey.hasPrefix("\($0.id):") }
        let status = one.status.flatMap(ClaudeStatus.init)
        return Live(
            sessionID: one.sessionId,
            // A status this app does not know yet reads as stopped, because a session left out here would look closed.
            status: status ?? .idle, isStatusKnown: status != nil, waitingFor: one.waitingFor,
            paneKey: pane.paneKey, terminal: pane.handle, worktreeID: pane.worktreeID,
            project: worktree?.project ?? project(of: pane, among: worktrees),
            tabName: tab?.title, statusLine: worktree?.statusLines.first { leaf($0.key) == leafID }?.value,
            isFront: worktree?.isActive == true && tab?.isActive == true && tab?.activeLeafID == leafID)
    }
    let all = live + others.map { session, process in
        let warp = warps.contains(process.app?.lastPathComponent.lowercased() ?? "")
        let link = warp && process.environment["TERM_PROGRAM"] == "WarpTerminal" ? warpLink(process.environment["WARP_FOCUS_URL"]) : nil
        return session.live(at: OtherApp(app: process.app, parents: process.parents, link: link, folder: session.cwd), project: project(of: session.cwd ?? "", among: worktrees))
    } + inT3 + threads.map { Live(sessionID: $0, status: .idle, spot: .app(OtherApp(app: nil, link: $1.link)), project: "") }
    // A card identifies the transcript, not a particular copy of a session running twice.
    let counts = Dictionary(running.values.map { ($0, 1) }, uniquingKeysWith: +)
    return (all.filter { counts[$0.sessionID] ?? 1 == 1 }, worktrees, running, closedInT3.filter { counts[$0] == 1 })
}

private let warps: Set = ["warp.app", "warppreview.app", "warp preview.app", "warp", "warp-terminal", "warp-terminal-preview", "warp.exe"]

/// Nil when the session has ended. Its file can be left behind, with a number that now belongs to another Claude.
private func find(_ session: Running, _ process: (Int32) throws -> ClaudeProcess?) throws -> ClaudeProcess? {
    guard let process = try process(session.pid) else { return nil }
    guard let text = session.procStart else { return process }
    guard let start = startTime(text) else { throw LiveSessionsError.unreadable }
    return isSameStart(start, process.startedAt) ? process : nil
}

func leaf(_ paneKey: String) -> String { String(paneKey.split(separator: ":").last ?? "") }

/// Which of the sessions that claim one pane is really in it, or nil when that can't be told: a wrong guess sends his answer to the wrong session.
private func owner(of claims: [(session: Running, process: ClaudeProcess)]) -> Running? {
    // A terminal opened from inside the pane is younger than the pane's own.
    let start = claims.map(\.process.startedAt).min()
    let terminals = Set(claims.filter { $0.process.startedAt == start }.map(\.process.tty))
    guard terminals.count == 1 else { return nil }
    let own = claims.filter { terminals.contains($0.process.tty) }
    let front = own.filter(\.process.isForeground)
    return front.count == 1 ? front[0].session : nil
}

/// Orca leaves worktrees that Claude made for itself out of its list. Their id still starts with the repo's.
private func project(of pane: OrcaPane, among worktrees: [OrcaWorktree]) -> String {
    let repo = pane.worktreeID.range(of: "::").map { pane.worktreeID[..<$0.upperBound] }
    return worktrees.first { repo != nil && $0.id.hasPrefix(repo!) }?.project ?? URL(filePath: pane.worktreePath).lastPathComponent
}

private struct Running: Decodable {
    let pid: Int32
    let sessionId: String
    let status, waitingFor, kind, entrypoint, procStart, cwd: String?

    func live(at place: OtherApp, project: String) -> Live {
        let status = status.flatMap(ClaudeStatus.init)
        return Live(sessionID: sessionId, status: status ?? .idle, isStatusKnown: status != nil, waitingFor: waitingFor, spot: .app(place), project: project)
    }
}

/// Read twice if need be: Claude may be writing the file right now.
private func readRunning(_ file: URL) -> Running? {
    func read() -> Running? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Running.self, from: $0) } }
    if let running = read() { return running }
    Thread.sleep(forTimeInterval: 0.05)
    return read()
}

/// The variables of a Claude that are kept.
let keptVariables: Set = ["TERM_PROGRAM", "ORCA_PANE_KEY", "WARP_FOCUS_URL"]

/// Claude writes when it started the way each system says it.
private func startTime(_ text: String) -> Date? {
    #if os(macOS)
    writtenTime(text)
    #else
    startTime(ticks: text)
    #endif
}

private func isSameStart(_ one: Date, _ other: Date) -> Bool {
    #if os(Windows)
    // Claude's is cut off at a millionth of a second.
    abs(one.timeIntervalSince(other)) < 0.001
    #else
    one == other
    #endif
}

#if os(macOS)
/// Claude and `ps` write a start time the same way: `Thu Dec  3 18:40:36 2026`, here always in UTC.
private func writtenTime(_ text: String) -> Date? {
    var parts = tm()
    guard strptime(text, "%a %b %e %H:%M:%S %Y", &parts) != nil else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(timegm(&parts)))
}

/// Nil when the process is gone or its number now belongs to another program.
public func claudeProcess(pid: Int32) throws -> ClaudeProcess? {
    let shown = try runCommand("/usr/bin/env", ["TZ=UTC", "/bin/ps", "eww", "-o", "tty=,stat=,lstart=,command=", "-p", String(pid)], timeout: 5)
    // 1 is how ps says there is no such process.
    if shown.status == 1 { return nil }
    guard shown.status == 0 else { throw LiveSessionsError.unreadable }
    guard let process = try parseProcess(String(decoding: shown.output, as: UTF8.self)) else { return nil }
    let around = parents(of: pid)
    return ClaudeProcess(environment: process.environment, tty: process.tty, isForeground: process.isForeground, startedAt: process.startedAt,
                         app: appAround(around.map(\.program)), parents: [pid] + around.map(\.pid))
}

/// One line of `ps`: terminal, state, start time in five words, command, variables.
public func parseProcess(_ line: String) throws -> ClaudeProcess? {
    let columns = line.split(separator: " ", maxSplits: 7)
    guard columns.count == 8, let start = writtenTime(columns[2...6].joined(separator: " ")) else { throw LiveSessionsError.unreadable }
    let command = columns[7].trimmingCharacters(in: .whitespacesAndNewlines)
    guard command.prefix(while: { $0 != " " }).split(separator: "/").last == "claude" else { return nil }
    return ClaudeProcess(environment: environment(in: command), tty: String(columns[0]), isForeground: columns[1].contains("+"), startedAt: start)
}

/// `ps` prints the arguments, then the variables, with only spaces between. A name seen twice keeps the last value,
/// so a prompt that mentions a variable can't replace the real one.
private func environment(in command: String) -> [String: String] {
    let words = command.split(separator: " ", omittingEmptySubsequences: false)
    var found: [String: String] = [:]
    var name: String?
    for word in words.dropFirst() {
        if let start = word.prefixMatch(of: #/([A-Za-z_][A-Za-z0-9_]*)=/#) {
            name = keptVariables.contains(String(start.1)) ? String(start.1) : nil
            if let name { found[name] = String(word[start.range.upperBound...]) }
        } else if let name {
            found[name]! += " \(word)"
        }
    }
    return found
}
#endif

/// Like `claudeProcess`, but it asks `ps` only once about each process. Its variables never change, and starting `ps` for every
/// session in every pass took a third of the work.
public final class ProcessReader: Sendable {
    private let known = Mutex<[Int32: ClaudeProcess]>([:])
    private let ask: @Sendable (Int32) throws -> ClaudeProcess?

    public init(ask: @escaping @Sendable (Int32) throws -> ClaudeProcess? = claudeProcess) {
        self.ask = ask
    }

    public func process(_ pid: Int32) throws -> ClaudeProcess? {
        guard let now = try kernelInfo(pid) else {
            known.withLock { $0[pid] = nil }
            return nil
        }
        // The same number with the same start is the same process.
        if let old = known.withLock({ $0[pid] }), old.startedAt == now.startedAt {
            // One of those around it can have ended since, and its number belong to a program that came later.
            let parents = old.parents.filter { (try? kernelInfo($0)).map { $0.startedAt <= now.startedAt } ?? false }
            return ClaudeProcess(environment: old.environment, tty: old.tty, isForeground: now.isForeground, startedAt: old.startedAt, app: old.app, parents: parents)
        }
        let process = try ask(pid)
        known.withLock { known in
            // Claude normally removes its file on exit, so the reader won't be asked about that pid again.
            if known.count >= 64 { known = known.filter { (try? kernelInfo($0.key))?.startedAt == $0.value.startedAt } }
            known[pid] = process
        }
        return process
    }
}

#if os(macOS)
private func kernelInfo(_ pid: Int32) throws -> (startedAt: Date, isForeground: Bool)? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0 else { throw LiveSessionsError.unreadable }
    // No such process is not an error here, only an empty answer.
    if size == 0 { return nil }
    return (Date(timeIntervalSince1970: TimeInterval(info.kp_proc.p_un.__p_starttime.tv_sec)), info.kp_eproc.e_tpgid == info.kp_eproc.e_pgid)
}
#endif
