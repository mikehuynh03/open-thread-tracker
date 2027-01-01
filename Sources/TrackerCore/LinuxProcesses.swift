#if os(Linux)
import Foundation
import Glibc

/// The fields of `/proc/<pid>/stat` after the program's name, which can itself hold spaces and brackets. Nil without such a process.
private func fields(of pid: Int32) throws -> [Substring]? {
    guard let text = try contents(of: "/proc/\(pid)/stat") else { return nil }
    let line = String(decoding: text, as: UTF8.self)
    guard let end = line.lastIndex(of: ")") else { throw LiveSessionsError.unreadable }
    let fields = line[line.index(after: end)...].split(separator: " ")
    guard fields.count > 19 else { throw LiveSessionsError.unreadable }
    // One that has ended and that its parent hasn't asked about yet.
    return ["Z", "X"].contains(fields[0]) ? nil : fields
}

/// Nil when the process is gone, which can also happen between opening and reading.
private func contents(of file: String) throws -> Data? {
    let descriptor = open(file, O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else {
        if errno == ENOENT { return nil }
        throw LiveSessionsError.unreadable
    }
    defer { close(descriptor) }
    var all = Data(), chunk = [UInt8](repeating: 0, count: 1 << 16)
    while true {
        let count = read(descriptor, &chunk, chunk.count)
        if count == 0 { return all }
        if count < 0 {
            if errno == ESRCH { return nil }
            throw LiveSessionsError.unreadable
        }
        all += chunk[..<count]
    }
}

private func words(_ data: Data) -> [String] { data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) } }

/// Claude notes when it started as Linux does: in ticks since the computer did. As a date that is wrong, but it only has to be the same, or earlier than another.
func startTime(ticks: String) -> Date? { UInt64(ticks).map { Date(timeIntervalSince1970: TimeInterval($0)) } }

func kernelInfo(_ pid: Int32) throws -> (startedAt: Date, isForeground: Bool)? {
    guard let fields = try fields(of: pid) else { return nil }
    guard let start = startTime(ticks: String(fields[19])) else { throw LiveSessionsError.unreadable }
    return (start, fields[2] == fields[5])
}

/// Nil when the process is gone or its number now belongs to another program.
public func claudeProcess(pid: Int32) throws -> ClaudeProcess? {
    try terminalProcess(pid, named: "claude")
}

private func terminalProcess(_ pid: Int32, named name: String) throws -> ClaudeProcess? {
    guard let fields = try fields(of: pid), let now = try kernelInfo(pid), let command = try contents(of: "/proc/\(pid)/cmdline") else { return nil }
    let args = words(command)
    if name == "claude" {
        guard args.first?.split(separator: "/").last == "claude" else { return nil }
    } else {
        guard findAgent(path: program(of: pid), arguments: args, among: builtInAgents)?.agent.id == name else { return nil }
    }
    guard let variables = try contents(of: "/proc/\(pid)/environ") else { return nil }
    let pairs = words(variables).compactMap { text in
        text.firstIndex(of: "=").map { (String(text[..<$0]), String(text[text.index(after: $0)...])) }
    }.filter { key, _ in
        keptVariables.contains(key) || name == "codex" && key == "CODEX_HOME" ||
            name == "gemini" && key == "GEMINI_CLI_HOME" || name == "opencode" && ["XDG_DATA_HOME", "OPENCODE_DB"].contains(key)
    }
    let around = parents(of: pid)
    // The number can have changed hands in between.
    guard try kernelInfo(pid)?.startedAt == now.startedAt else { return nil }
    // Claude compares raw ticks. Codex timestamps and rollouts use wall time.
    var start = now.startedAt
    if name != "claude" {
        guard let boot = bootTime, ticksPerSecond > 0 else { throw LiveSessionsError.unreadable }
        start = boot.addingTimeInterval(start.timeIntervalSince1970 / ticksPerSecond)
    }
    return ClaudeProcess(environment: Dictionary(pairs) { first, _ in first }, tty: String(fields[4]), isForeground: now.isForeground, startedAt: start,
                         app: appAround(around.map(\.program)), parents: [pid] + around.map(\.pid))
}

/// The processes around this one, from the inside out, and their programs.
func parents(of pid: Int32) -> [(pid: Int32, program: String)] {
    func parent(of pid: Int32) -> Int32? { (try? fields(of: pid)).flatMap { $0.flatMap { Int32($0[1]) } } }
    var found: [(pid: Int32, program: String)] = []
    var next = parent(of: pid)
    // The limit is for numbers that change hands while this looks.
    while let pid = next, pid > 1, found.count < 32 {
        found.append((pid, program(of: pid)))
        next = parent(of: pid)
    }
    return found
}

/// Empty for a program of another user, such as `login`.
func program(of pid: Int32) -> String {
    let path = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/exe")) ?? ""
    // After an update the running program is still the old one, and Linux says so behind its path.
    return path.hasSuffix(" (deleted)") ? String(path.dropLast(10)) : path
}

/// The running Orca and its program. GNOME's screen reader is called `orca`, and is something else.
public func orcaProgram() -> (pid: Int32, program: String)? {
    let mine = getuid()
    return ((try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []).lazy.compactMap { Int32($0) }.sorted().lazy.compactMap { pid in
        var info = stat()
        guard stat("/proc/\(pid)", &info) == 0, info.st_uid == mine else { return nil }
        let program = program(of: pid)
        return program.hasSuffix("/orca-ide") ? (pid, program) : nil
    }.first
}

private let ticksPerSecond = Double(sysconf(Int32(_SC_CLK_TCK)))
private let bootTime: Date? = {
    guard let stats = try? contents(of: "/proc/stat"),
          let line = String(decoding: stats, as: UTF8.self).split(separator: "\n").first(where: { $0.hasPrefix("btime ") }),
          let seconds = Double(line.dropFirst(6)) else { return nil }
    return Date(timeIntervalSince1970: seconds)
}()

struct AgentProcesses: Sendable {
    let agents: [KnownAgent]
    init(_ agents: [KnownAgent]) { self.agents = agents }

    func all() throws -> OtherAgents.Processes {
        var result: OtherAgents.Processes = ([], [], [], [:])
        for pid in try FileManager.default.contentsOfDirectory(atPath: "/proc").compactMap({ Int32($0) }) {
            let executable = program(of: pid)
            guard agents.contains(where: { $0.fits([executable]) }) || isInterpreter(executable) else { continue }
            var info = stat()
            guard stat("/proc/\(pid)", &info) == 0, info.st_uid == getuid(),
                  let args = try contents(of: "/proc/\(pid)/cmdline"),
                  let (agent, _, rest) = findAgent(path: executable, arguments: words(args), among: agents) else { continue }
            if agent.id == "codex", rest.contains("app-server") { result.daemons.append(pid); continue }
            let folder = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/cwd")
            guard agent.isInteractive(rest), let process = try terminalProcess(pid, named: agent.id),
                  process.isForeground, process.tty != "0" else {
                if agent.id == "codex" { result.others.append(pid) }
                if agent.id == "gemini" { result.hidden[agent.id, default: []].insert(folder) }
                if agent.id == "opencode" { result.hidden[agent.id, default: []].insert(nil) }
                continue
            }
            result.terminals.append(AgentProcess(pid: pid, agent: TrackerCore.agent(agent.id), arguments: words(args), folder: folder, process: process))
        }
        let owners = terminalOwners(Dictionary(uniqueKeysWithValues: result.terminals.map { ($0.pid, ($0.agent, $0.process)) }))
        result.others += result.terminals.filter { $0.agent.id == "codex" && !owners.contains($0.pid) }.map(\.pid)
        result.terminals.removeAll { !owners.contains($0.pid) }
        return result
    }
}

func locksIfThere(_ pid: Int32, _ home: URL) throws -> Set<String>? {
    let directory = "/proc/\(pid)/fd", files = FileManager.default
    let locks = home.appending(path: "thread-writer-locks").resolvingSymlinksInPath().path + "/"
    guard let names = try? files.contentsOfDirectory(atPath: directory) else {
        if isMissing(URL(filePath: directory)) { return nil }
        throw LiveSessionsError.unreadable
    }
    var ids = Set<String>()
    for name in names {
        let file = directory + "/" + name
        let path: String
        do { path = try files.destinationOfSymbolicLink(atPath: file) }
        catch {
            var info = stat()
            if lstat(file, &info) != 0 && errno == ENOENT { continue }
            throw error
        }
        guard path.hasPrefix(locks), path.hasSuffix(".lock") else { continue }
        let id = String(path.dropFirst(locks.count).dropLast(5))
        if UUID(uuidString: id) != nil { ids.insert(id) }
    }
    return ids
}
#endif
