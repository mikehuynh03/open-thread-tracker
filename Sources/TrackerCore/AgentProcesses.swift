#if os(macOS)
import Darwin
#elseif os(Linux)
import Glibc
#endif
import Foundation
import Synchronization

public struct AgentProcess: Equatable, Sendable {
    public let pid: Int32
    public let agent: Agent
    public let arguments: [String]
    public let folder: String?
    public let process: ClaudeProcess
}

#if os(macOS)
/// The agents that run in the foreground of a terminal now, except Claude.
public final class AgentProcesses: Sendable {
    /// What stays the same for as long as a process runs one program.
    private struct Known {
        let start: timeval
        /// A shell's child has its number and start before it turns into the agent.
        let command: String
        /// Nil for a program that is no agent.
        let program: Program?
    }

    private struct Program {
        let agent: Agent
        let arguments: [String]
        let isHeadless, isDaemon: Bool
        let process: ClaudeProcess
    }

    private let agents: [KnownAgent]
    private let known = Mutex<[Int32: Known]>([:])

    public init(_ agents: [KnownAgent]) {
        self.agents = agents
    }

    /// `daemons` are the Codex processes that serve others, by pid. `others` are his further ones, such as `codex exec`: they too hold sessions.
    func all() throws -> OtherAgents.Processes {
        let running = try ownProcesses()
        let found = known.withLock { known in
            var next: [Int32: Known] = [:]
            for info in running {
                let pid = info.kp_proc.p_pid, start = info.kp_proc.p_un.__p_starttime, command = name(of: info)
                // A suspended or noninteractive CLI can still own a saved conversation.
                guard isInFront(info) || command.hasPrefix("codex") || command.hasPrefix("gemini") || command.hasPrefix("opencode") || isInterpreter(command) else { continue }
                if let old = known[pid], old.start.tv_sec == start.tv_sec, old.start.tv_usec == start.tv_usec, old.command == command {
                    next[pid] = old
                } else if let program = read(info) {
                    next[pid] = Known(start: start, command: command, program: program)
                }
            }
            known = next
            return next.compactMapValues(\.program)
        }
        let front = Set(running.filter(isInFront).map(\.kp_proc.p_pid))
        let sitting = found.filter { front.contains($0.key) && !$0.value.isHeadless }
        let terminals = terminalOwners(sitting.mapValues { ($0.agent, $0.process) })
        let codex = found.filter { $0.value.agent.id == "codex" && !terminals.contains($0.key) }
        var hidden: [String: Set<String?>] = [:]
        for (pid, program) in found where program.agent.id != "codex" && sitting[pid] == nil {
            hidden[program.agent.id, default: []].insert(program.agent.id == "opencode" ? nil : folder(of: pid))
        }
        return (sitting.filter { terminals.contains($0.key) }.map { pid, one in
                    AgentProcess(pid: pid, agent: one.agent, arguments: one.arguments, folder: folder(of: pid), process: one.process)
                }.sorted { $0.pid < $1.pid },
                codex.filter(\.value.isDaemon).keys.sorted(), codex.filter { !$0.value.isDaemon }.keys.sorted(), hidden)
    }

    /// Nil when it can't be read, because it is just starting or ending. The inner nil is no agent.
    private func read(_ info: kinfo_proc) -> Program?? {
        let pid = info.kp_proc.p_pid, path = path(of: pid)
        guard !path.isEmpty else { return nil }
        guard isInterpreter(path) || agents.contains(where: { $0.fits([path]) }) else { return .some(nil) }
        guard let (arguments, environment) = variables(of: pid).flatMap(parseArguments) else { return nil }
        guard let (agent, own, rest) = findAgent(path: path, arguments: arguments, among: agents) else { return .some(nil) }
        let around = parents(of: pid)
        // A bundled executable can belong to an app inside the terminal host.
        let ownApp = appAround([own]).map { $0.path(percentEncoded: false) }
        let process = ClaudeProcess(environment: environment, tty: terminal(of: info), isForeground: true,
                                    startedAt: Date(timeIntervalSince1970: TimeInterval(info.kp_proc.p_un.__p_starttime.tv_sec)),
                                    app: appAround(around.map(\.program).filter { program in ownApp.map { !program.hasPrefix($0) } ?? true }),
                                    parents: [pid] + around.map(\.pid))
        return Program(agent: Agent(id: agent.id, name: agent.name), arguments: arguments, isHeadless: !agent.isInteractive(rest),
                       isDaemon: rest.contains("app-server"), process: process)
    }
}

#endif

extension AgentProcess {
    /// The pane of Orca it says it is in. One in a terminal opened from inside that pane says the same.
    var leafID: String? {
        guard process.app?.lastPathComponent.lowercased().hasPrefix("orca") ?? true, process.environment["TERM_PROGRAM"] == "Orca",
              let key = process.environment["ORCA_PANE_KEY"], !key.isEmpty else { return nil }
        return leaf(key)
    }
}

/// Terminal wrappers can remain alive alongside their child. Count only the innermost
/// wrapper of one CLI, and leave agents launched by a different CLI out of its terminal.
func terminalOwners(_ sitting: [Int32: (agent: Agent, process: ClaudeProcess)]) -> Set<Int32> {
    Set(sitting.filter { pid, one in
        !sitting.contains { other, two in
            guard other != pid, two.process.tty == one.process.tty else { return false }
            return two.agent == one.agent ? two.process.parents.contains(pid) : one.process.parents.contains(other)
        }
    }.keys)
}

extension KnownAgent {
    func isInteractive(_ rest: ArraySlice<String>) -> Bool {
        #if !os(Windows)
        if id == "gemini" { return GeminiSessions.isInteractive(Array(rest)) }
        if id == "opencode" { return OpenCodeSessions.isInteractive(Array(rest)) }
        #endif
        return !rest.contains(where: headless.contains)
    }

    func fits(_ paths: [String]) -> Bool {
        programs.contains { one in paths.contains { one.contains("/") ? $0.contains(one) : $0.split(separator: "/").last.map(String.init) == one } }
    }
}

func isInterpreter(_ path: String) -> Bool {
    let name = path.split(separator: "/").last?.lowercased() ?? ""
    return ["node", "bun", "deno"].contains(name) || name.hasPrefix("python")
}

/// Which agent a process is, the path of the agent's own program, and the arguments that program got.
func findAgent(path: String, arguments: [String], among agents: [KnownAgent]) -> (agent: KnownAgent, program: String, rest: ArraySlice<String>)? {
    var paths = [path], rest = arguments.dropFirst()
    if isInterpreter(path) {
        guard let script = rest.firstIndex(where: { !$0.hasPrefix("-") }) else { return nil }
        // Installed scripts are started by a link, and only the file behind it tells some of them.
        let file = arguments[script]
        paths = file.hasPrefix("/") ? [file, realPath(file) ?? file] : [file]
        rest = rest[(script + 1)...]
    }
    return agents.first { $0.fits(paths) }.map { ($0, paths.last!, rest) }
}

/// What `KERN_PROCARGS2` gives: the number of arguments, the program's path, zeros, the arguments, the variables.
#if os(macOS)
func parseArguments(_ data: Data) -> (arguments: [String], environment: [String: String])? {
    let size = MemoryLayout<Int32>.size
    guard data.count > size else { return nil }
    let count = Int(data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
    let texts = data.dropFirst(size).drop { $0 != 0 }.drop { $0 == 0 }.split(separator: 0, omittingEmptySubsequences: false)
    guard count > 0, texts.count >= count else { return nil }
    var environment: [String: String] = [:]
    for text in texts.dropFirst(count) {
        // Passwords and keys can be among the rest, so nothing else is kept.
        for name in ["TERM_PROGRAM", "ORCA_PANE_KEY", "WARP_FOCUS_URL", "CODEX_HOME", "GEMINI_CLI_HOME", "XDG_DATA_HOME", "OPENCODE_DB"] where environment[name] == nil && text.starts(with: Data("\(name)=".utf8)) {
            environment[name] = String(decoding: text.dropFirst(name.utf8.count + 1), as: UTF8.self)
        }
    }
    return (texts.prefix(count).map { String(decoding: $0, as: UTF8.self) }, environment)
}

#endif

#if os(Windows)
func realPath(_ path: String) -> String? { URL(filePath: path).resolvingSymlinksInPath().path }
#else
func realPath(_ path: String) -> String? {
    guard let real = realpath(path, nil) else { return nil }
    defer { free(real) }
    return String(cString: real)
}

#endif

#if os(macOS)
private func ownProcesses() throws -> [kinfo_proc] {
    var request = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
    // Too little room is an error, and the list can grow in between.
    for room in [2048, 16384] {
        var failed = false
        let found = [kinfo_proc](unsafeUninitializedCapacity: room) { buffer, count in
            var size = room * MemoryLayout<kinfo_proc>.stride
            failed = sysctl(&request, UInt32(request.count), buffer.baseAddress, &size, nil, 0) != 0
            count = failed ? 0 : size / MemoryLayout<kinfo_proc>.stride
        }
        if !failed { return found }
    }
    throw LiveSessionsError.unreadable
}

private func isInFront(_ info: kinfo_proc) -> Bool {
    info.kp_eproc.e_tdev != -1 && info.kp_eproc.e_tpgid == info.kp_eproc.e_pgid
}

private func name(of info: kinfo_proc) -> String {
    withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}

private func terminal(of info: kinfo_proc) -> String {
    var name = [CChar](repeating: 0, count: 64)
    guard info.kp_eproc.e_tdev != -1, devname_r(info.kp_eproc.e_tdev, S_IFCHR, &name, Int32(name.count)) != nil else { return "" }
    return String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
}

private func variables(of pid: Int32) -> Data? {
    var request = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&request, UInt32(request.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var data = Data(count: size)
    guard data.withUnsafeMutableBytes({ sysctl(&request, UInt32(request.count), $0.baseAddress, &size, nil, 0) }) == 0 else { return nil }
    return data.prefix(size)
}

private func path(of pid: Int32) -> String {
    var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let length = proc_pidpath(pid, &path, UInt32(path.count))
    return String(decoding: path.prefix(Int(max(length, 0))), as: UTF8.self)
}

private func folder(of pid: Int32) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    return path.isEmpty ? nil : path
}
#endif
