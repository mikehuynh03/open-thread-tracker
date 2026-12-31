#if os(Windows)
import CTracker
import Foundation
import WinSDK

/// Windows counts in tenths of a microsecond since 1601.
private func date(_ time: UInt64) -> Date { Date(timeIntervalSince1970: Double(Int64(time) - 116_444_736_000_000_000) / 1e7) }

func date(_ time: FILETIME) -> Date { date(UInt64(time.dwHighDateTime) << 32 | UInt64(time.dwLowDateTime)) }

/// Claude notes when it started as Windows does, or as .NET does, in tenths of a microsecond since the year 1 on the clock here, or else in milliseconds since 1970.
func startTime(ticks: String) -> Date? {
    guard let number = Int64(ticks) else { return nil }
    if ticks.count == 13 { return Date(timeIntervalSince1970: Double(number) / 1000) }
    // For .NET this would be in the year 1585, and for Windows after 3185.
    if ticks.count == 18, number < 500_000_000_000_000_000 { return date(UInt64(number)) }
    let clock = Date(timeIntervalSince1970: Double(number - 621_355_968_000_000_000) / 1e7)
    let guess = clock.addingTimeInterval(-Double(TimeZone.current.secondsFromGMT(for: clock)))
    // The clock can have been changed between the two.
    return clock.addingTimeInterval(-Double(TimeZone.current.secondsFromGMT(for: guess)))
}

/// Nil when the process is gone.
private func look(_ pid: Int32) throws -> TrackerProcess? {
    var found = TrackerProcess()
    switch tracker_process(pid, &found) {
    case TrackerRead: return found
    case TrackerGone: return nil
    default: throw LiveSessionsError.unreadable
    }
}

private func program(_ process: TrackerProcess) -> String {
    withUnsafeBytes(of: process.program) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}

/// Windows has no word for which of the programs in a terminal is in front. Of two in one pane neither is taken then.
func kernelInfo(_ pid: Int32) throws -> (startedAt: Date, isForeground: Bool)? {
    try look(pid).map { (date($0.started), true) }
}

/// Nil when the process is gone or its number now belongs to another program.
public func claudeProcess(pid: Int32) throws -> ClaudeProcess? {
    guard let process = try look(pid), programName(program(process)) == "claude" else { return nil }
    var variables: [String: String] = [:]
    for name in keptVariables {
        var value = [CChar](repeating: 0, count: 4096)
        switch tracker_variable(pid, name, &value, Int32(value.count)) {
        case TrackerRead: break
        case TrackerGone: return nil
        default: throw LiveSessionsError.unreadable
        }
        let text = String(decoding: value.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        if !text.isEmpty { variables[name] = text }
    }
    let around = parents(of: pid), programs = around.map(\.program)
    // Without an app around it, the console has a window, and that goes by the name of its shell.
    let app = appAround(programs) ?? programs.last { ["cmd", "powershell", "pwsh"].contains(programName($0)) }.map { URL(filePath: $0) }
    // The number can have changed hands in between.
    guard try look(pid)?.started == process.started else { return nil }
    return ClaudeProcess(environment: variables, tty: "", isForeground: true, startedAt: date(process.started),
                         app: app, parents: [pid] + around.map(\.pid))
}

/// The processes around this one, from the inside out, and their programs.
func parents(of pid: Int32) -> [(pid: Int32, program: String)] {
    var found: [(pid: Int32, program: String)] = []
    guard var child = try? look(pid) else { return [] }
    // Windows keeps the number of a parent that has ended, and gives it to another one. That one is younger than its child.
    while child.parent > 4, found.count < 32, let parent = try? look(child.parent), parent.started <= child.started {
        found.append((child.parent, program(parent)))
        child = parent
    }
    return found
}

/// The running Orca and its program. Its command has the same name.
public func orcaProgram() -> (pid: Int32, program: String)? {
    var all = [Int32](repeating: 0, count: 64)
    let count = tracker_named("orca.exe", &all, Int32(all.count))
    return all.prefix(Int(count)).lazy.compactMap { pid -> (pid: Int32, program: String)? in
        guard let process = try? look(pid) else { return nil }
        let path = program(process)
        // The windows belong to the outermost of its processes.
        guard FileManager.default.fileExists(atPath: URL(filePath: path).deletingLastPathComponent().appending(path: "resources/bin/orca.exe").path),
              (try? look(process.parent)).flatMap({ $0 }).map(program) != path else { return nil }
        return (pid, path)
    }.first
}
#endif
