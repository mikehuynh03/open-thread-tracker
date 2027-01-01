#if !os(macOS)
import Foundation
import Testing
#if os(Windows)
import WinSDK
#endif
@testable import TrackerCore

@Test(arguments: [
    (["/usr/bin/bash", "/usr/libexec/gnome-terminal-server", "/usr/lib/systemd/systemd"], "Terminal"),
    (["/usr/bin/zsh", "/usr/share/code/code", "/usr/share/code/code", "/usr/bin/gnome-shell"], "Visual Studio Code"),
    (["/usr/bin/fish", "/usr/bin/kitty", "/usr/bin/plasmashell"], "kitty"),
    (["/opt/bin/opencode", "/usr/bin/bash", "/opt/cursor/cursor"], "Cursor"),
    (["/usr/bin/node", "/usr/bin/gemini", "/usr/bin/konsole"], "Konsole"),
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

/// From `sha256sum`, around the lengths where another block begins.
@Test(arguments: [
    (0, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
    (1, "6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d"),
    (55, "463eb28e72f82e0a96c0a4cc53690c571281131f672aa229e0d45ae59b598b59"),
    (56, "da2ae4d6b36748f2a318f23e7ab1dfdf45acdc9d049bd80e59de82a60895f562"),
    (63, "29af2686fd53374a36b0846694cc342177e428d1647515f078784d69cdb9e488"),
    (64, "fdeab9acf3710362bd2658cdc9a29e8f9c757fcf9811603a8c447cd1d9151108"),
    (65, "4bfd2c8b6f1eec7a2afeb48b934ee4b2694182027e6d0fc075074f2fabb31781"),
    (119, "da18797ed7c3a777f0847f429724a2d8cd5138e6ed2895c3fa1a6d39d18f7ec6"),
    (120, "f52b23db1fbb6ded89ef42a23ce0c8922c45f25c50b568a93bf1c075420bbb7c"),
    (1000, "4e4c294b331f7a2099a379bec34b9f9fc03dc46ab465d998f4d683da53487e6d"),
])
func theHashIsTheOneOfOtherPrograms(length: Int, hash: String) {
    #expect(SHA256.hash(data: Data((0..<length).map { UInt8($0 % 251) })).map { String(format: "%02x", $0) }.joined() == hash)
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

@Test func aNumberThatWentToALaterProgramIsNoParent() throws {
    let later = try sleeper([:]), own = getpid(), start = try #require(try kernelInfo(own)).startedAt
    defer { kill(later.processIdentifier, SIGKILL) }
    let reader = ProcessReader { _ in ClaudeProcess(environment: [:], tty: "", isForeground: true, startedAt: start, parents: [own, later.processIdentifier, getppid()]) }
    _ = try reader.process(own)
    #expect(try reader.process(own)?.parents == [own, getppid()])
}
#endif

#if os(Windows)
private let system = "C:/Windows/System32/"

/// One after the other. Swift hands each program all that it opens just then for the others, and only calls one ended when nobody holds that any more.
@Suite(.serialized) struct ProgramsOnWindows {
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
        // One of the times that Claude notes. Without a cmdlet, as PowerShell can search all its modules for that, and on GitHub's Windows those are many.
        let asked = try runCommand(system + "WindowsPowerShell/v1.0/powershell.exe",
                                   ["-NoProfile", "-Command", "[Diagnostics.Process]::GetProcessById(\(pid)).StartTime.Ticks"], timeout: 30)
        let ticks = String(decoding: asked.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(abs(try #require(startTime(ticks: ticks)).timeIntervalSince(read.startedAt)) < 0.001)
        process.terminate()
        process.waitUntilExit()
        #expect(try claudeProcess(pid: pid) == nil)
    }

    @Test func aQuoteInThePathReachesTheShellAsItIs() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "it's ’quoted’ $HOME; (here) \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let command = resumeCommand("a", in: nativePath(folder))
        let ran = try runCommand(system + "WindowsPowerShell/v1.0/powershell.exe",
                                 ["-NoProfile", "-Command", "$env:PSModulePath = \"$PSHOME\\Modules\"; function claude { [Console]::Out.Write((Split-Path -Leaf $PWD).Length.ToString() + ' ' + ($args -join ' ')) }; \(command)"], timeout: 30)
        #expect(String(decoding: ran.output, as: UTF8.self) == "\(folder.lastPathComponent.utf16.count) --resume a")
    }
}

/// What Claude Code 2.1.358 wrote, and it named 1798693198694 ms as its own start.
@Test func aStartInWindowsOwnTimeIsRead() throws {
    #expect(abs(try #require(startTime(ticks: "134431667984465372")).timeIntervalSince1970 - 1_798_693_198.4465) < 0.001)
}

@Test func aSaveWaitsForAProgramThatReadsTheFile() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)"), store = Store(folder: folder)
    try store.save(Saved())
    let reader = nativePath(folder.appending(path: "state.json")).withCString(encodedAs: UTF16.self) {
        CreateFileW($0, GENERIC_READ, DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil)
    }
    try #require(reader != INVALID_HANDLE_VALUE)
    let number = UInt(bitPattern: reader)
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 0.05)
        CloseHandle(HANDLE(bitPattern: number))
    }
    try store.save(Saved(tucked: true))
    #expect(try store.load() == Saved(tucked: true))
}

@Test func onePathHasOneSpellingOnWindows() throws {
    #expect(plainPath(#"c:\Users\sample/a.md"#) == "C:/Users/sample/a.md")
    #expect(["/c/Users/a.md", "/d", "/garden/a.md", #"D:\a.md"#].map(plainShellPath) == ["C:/Users/a.md", "D:/", "/garden/a.md", "D:/a.md"])
    let start = Date(timeIntervalSince1970: 1_772_442_000)
    func facts(_ id: String, _ prompt: String) -> Facts { Facts(sessionID: id, cwd: "C:/", firstPrompt: prompt, startedAt: start, lastMessageAt: start) }
    let prompts = [#"Read C:\Users\sample\.claude\handoffs\garden\bed.md first."#, "Go on with c:/Users/sample/.claude/handoffs/garden/bed.md", "See /c/Users/sample/.claude/handoffs/garden/bed.md."]
    let built = buildThreads(facts: prompts.enumerated().map { facts("\($0.offset)", $0.element) }, live: [], worktrees: [], saved: Saved(), now: start)
    #expect(built.map(\.sessions.count) == [3])
}
#endif
#endif
