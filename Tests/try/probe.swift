// Temporary: which part of a program's end comes late on Windows.
import Foundation
import WinSDK
setvbuf(stdout, nil, _IONBF, 0)
let shell = "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
func look(_ name: String, _ program: String, _ arguments: [String], input: (Process) -> Void) {
    let p = Process(), out = Pipe(), err = Pipe(), start = Date()
    p.executableURL = URL(filePath: program); p.arguments = arguments; p.standardOutput = out; p.standardError = err
    input(p)
    func say(_ what: String) { print("\(name): \(what) after \(Int(Date().timeIntervalSince(start) * 1000)) ms") }
    let all = DispatchGroup(); all.enter()
    p.terminationHandler = { _ in say("handler, status \(p.terminationStatus)"); all.leave() }
    do { try p.run() } catch { print("\(name): \(error)"); return }
    let pid = DWORD(p.processIdentifier)
    all.enter(); Thread.detachNewThread {
        if let h = OpenProcess(DWORD(SYNCHRONIZE), false, pid) { WaitForSingleObject(h, 12000); CloseHandle(h) }
        say("process over"); all.leave()
    }
    for (pipe, which) in [(out, "output"), (err, "errors")] { all.enter(); Thread.detachNewThread {
        let d = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        say("\(which) ends, \(String(decoding: d.prefix(200), as: UTF8.self).debugDescription)"); all.leave()
    } }
    if all.wait(timeout: .now() + 12) != .success { say("GIVEN UP"); if p.isRunning { p.terminate() }; Thread.sleep(forTimeInterval: 0.5) }
}
let hi = ["-NoProfile", "-Command", "'hi'"]
look("cmd, null", "C:/Windows/System32/cmd.exe", ["/d", "/c", "echo hi"]) { $0.standardInput = FileHandle.nullDevice }
look("ps, null", shell, hi) { $0.standardInput = FileHandle.nullDevice }
look("ps, inherited", shell, hi) { _ in }
look("ps, closed pipe", shell, hi) { let i = Pipe(); $0.standardInput = i; try? i.fileHandleForWriting.close() }
look("ps, NUL opened", shell, hi) { $0.standardInput = FileHandle(forReadingAtPath: "NUL") }
look("ps, null, bare", shell, hi) { p in p.standardInput = FileHandle.nullDevice; p.environment = ProcessInfo.processInfo.environment.filter { ["SYSTEMROOT", "PATH", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "TEMP"].contains($0.key.uppercased()) } }
look("ps, null, noninteractive", shell, ["-NonInteractive", "-InputFormat", "None"] + hi) { $0.standardInput = FileHandle.nullDevice }
