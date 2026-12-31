#if !os(macOS)
import Foundation
import Testing
@testable import TrackerCore

@Test(arguments: [
    (["/usr/bin/bash", "/usr/libexec/gnome-terminal-server", "/usr/lib/systemd/systemd"], "Terminal"),
    (["/usr/bin/zsh", "/usr/share/code/code", "/usr/share/code/code", "/usr/bin/gnome-shell"], "Visual Studio Code"),
    (["/usr/bin/fish", "/usr/bin/kitty", "/usr/bin/plasmashell"], "kitty"),
    // An editor can itself have been launched from another terminal.
    (["/usr/bin/bash", "/home/sample/.local/zed.app/libexec/zed-editor", "/usr/bin/bash", "/usr/bin/konsole"], "Zed"),
    (["/usr/bin/bash", "/opt/tools/some-terminal"], "Some-terminal"),
    (["C:/Program Files/PowerShell/7/pwsh.exe", "C:/Program Files/WindowsApps/Microsoft.WindowsTerminal/WindowsTerminal.exe", "C:/Windows/explorer.exe"], "Windows Terminal"),
    (["C:/Windows/System32/cmd.exe", "C:/Users/sample/AppData/Local/Programs/cursor/Cursor.exe"], "Cursor"),
])
func theAppIsTheInnermostWithAWindow(programs: [String], name: String) {
    #expect(appAround(programs).map { OtherApp(app: $0).name } == name)
}

@Test(arguments: [
    // tmux belongs to no window, and neither does a Claude started over SSH.
    ["/usr/bin/bash", "/usr/bin/tmux", "/usr/lib/systemd/systemd"], ["/usr/bin/bash", "/usr/sbin/sshd"], ["/usr/bin/bash", "/usr/bin/gnome-shell"],
    ["C:/Windows/System32/cmd.exe", "C:/Windows/explorer.exe"], ["", "/usr/bin/python3.12"], [],
])
func whatHasNoWindowIsNoApp(programs: [String]) {
    #expect(appAround(programs) == nil)
}

@Test func theSizeOfAPictureStandsInItsHead() {
    func picture(_ bytes: [UInt8]) -> [Double]? { pictureSize(Data(bytes + [UInt8](repeating: 0, count: 40))).map { [$0.width, $0.height] } }
    #expect(picture([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 5, 0, 0, 0, 3, 32]) == [1280, 800])
    #expect(picture(Array("GIF89a".utf8) + [0x80, 2, 0xE0, 1]) == [640, 480])
    #expect(picture([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, 0xC4, 0, 3, 0, 0xFF, 0xC2, 0, 17, 8, 1, 0xE0, 2, 0x80]) == [640, 480])
    #expect(picture(Array("RIFF0000WEBPVP8X".utf8) + [10, 0, 0, 0, 0, 0, 0, 0, 0x7F, 2, 0, 0xDF, 1, 0]) == [640, 480])
    #expect(picture(Array("RIFF0000WEBPVP8L".utf8) + [0, 0, 0, 0, 0x2F, 0x7F, 0xC2, 0x77, 0]) == [640, 480])
    #expect(picture(Array("RIFF0000WEBPVP8 ".utf8) + [0, 0, 0, 0, 0, 0, 0, 0x9D, 1, 0x2A, 0x80, 2, 0xE0, 1]) == [640, 480])
    #expect(picture(Array("<svg>".utf8)) == nil)
    #expect(pictureSize(Data([0xFF, 0xD8])) == nil)
}

#if os(Linux)
/// A program called `claude`, with these variables.
private func sleeper(_ variables: [String: String]) throws -> Process {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "claude").path, withDestinationPath: "/usr/bin/sleep")
    let process = Process()
    process.executableURL = folder.appending(path: "claude")
    process.arguments = ["30"]
    process.environment = variables
    try process.run()
    return process
}

@Test func aClaudeIsReadFromProc() throws {
    let process = try sleeper(["ORCA_PANE_KEY": "tab-1:leaf-1", "TERM_PROGRAM": "Some=Terminal", "SECRET": "1"])
    let pid = process.processIdentifier
    // Between the fork and its own program it is still a copy of this one.
    let end = Date.now.addingTimeInterval(2)
    while try claudeProcess(pid: pid) == nil, Date.now < end { usleep(10_000) }
    let read = try #require(try claudeProcess(pid: pid))
    // Passwords and keys can be among the rest, so nothing else is kept.
    #expect(read.environment == ["ORCA_PANE_KEY": "tab-1:leaf-1", "TERM_PROGRAM": "Some=Terminal"])
    #expect(read.parents.prefix(2) == [pid, getpid()])
    let written = try String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8).split(separator: " ")[21]
    #expect(read.startedAt == startTime(ticks: String(written)))

    let reader = ProcessReader()
    #expect(try reader.process(pid) == read)
    #expect(try reader.process(pid) == read)
    // Tests run on threads that hold back the milder signals, and the program inherits that.
    kill(pid, SIGKILL)
    process.waitUntilExit()
    #expect(try reader.process(pid) == nil)
}
#endif

#if os(Windows)
private let system = "C:/Windows/System32/"

@Test func aCommandRunsOnWindows() throws {
    let ran = try runCommand(system + "cmd.exe", ["/d", "/c", "echo hi& exit 3"], timeout: 10)
    #expect(String(decoding: ran.output, as: UTF8.self) == "hi\r\n")
    #expect(ran.status == 3)
    let start = Date.now
    #expect(throws: CommandTimeout.self) { try runCommand(system + "ping.exe", ["-n", "20", "127.0.0.1"], timeout: 0.5) }
    #expect(Date.now.timeIntervalSince(start) < 5)
}

@Test func aClaudeIsReadFromWindows() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(filePath: system + "ping.exe"), to: folder.appending(path: "claude.exe"))
    let process = Process()
    process.executableURL = folder.appending(path: "claude.exe")
    process.arguments = ["-n", "30", "127.0.0.1"]
    process.standardOutput = FileHandle.nullDevice
    process.environment = ProcessInfo.processInfo.environment.merging(["ORCA_PANE_KEY": "tab-1:leaf-1", "TERM_PROGRAM": "Some=Terminal", "SECRET": "1"]) { $1 }
    try process.run()
    defer { process.terminate() }
    let pid = process.processIdentifier, read = try #require(try claudeProcess(pid: pid))
    #expect(read.environment == ["ORCA_PANE_KEY": "tab-1:leaf-1", "TERM_PROGRAM": "Some=Terminal"])
    #expect(read.parents.prefix(2) == [pid, ProcessInfo.processInfo.processIdentifier])
    #expect(abs(read.startedAt.timeIntervalSinceNow) < 10)
    // Claude asks Windows this way for what it notes.
    let asked = try runCommand(system + "WindowsPowerShell/v1.0/powershell.exe",
                               ["-NoProfile", "-Command", "(Get-CimInstance Win32_Process -Filter 'ProcessId=\(pid)').CreationDate.Ticks"], timeout: 30)
    let ticks = String(decoding: asked.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(abs(try #require(startTime(ticks: ticks)).timeIntervalSince(read.startedAt)) < 0.001)
    process.terminate()
    process.waitUntilExit()
    #expect(try claudeProcess(pid: pid) == nil)
}
#endif
#endif
