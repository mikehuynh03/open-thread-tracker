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
let hi = ["-NoProfile", "-Command", "'hi'"], cim = ["-NoProfile", "-Command", "(Get-CimInstance Win32_Process -Filter 'ProcessId=4').Name"]
let null: (Process) -> Void = { $0.standardInput = FileHandle.nullDevice }
look("alone, cmd", "C:/Windows/System32/cmd.exe", ["/d", "/c", "echo hi"], input: null)
look("alone, cim", shell, cim, input: null)
let long = Process(), began = Date()
long.executableURL = URL(filePath: "C:/Windows/System32/ping.exe"); long.arguments = ["-n", "9", "127.0.0.1"]; long.standardOutput = FileHandle.nullDevice
long.terminationHandler = { _ in print("the long one: handler after \(Int(Date().timeIntervalSince(began) * 1000)) ms") }
try long.run()
look("beside a long one, cmd", "C:/Windows/System32/cmd.exe", ["/d", "/c", "echo hi"], input: null)
long.terminate(); long.waitUntilExit()
let again = Process()
again.executableURL = URL(filePath: "C:/Windows/System32/ping.exe"); again.arguments = ["-n", "9", "127.0.0.1"]; again.standardOutput = FileHandle.nullDevice
try again.run()
look("beside a long one, cim", shell, cim, input: null)
again.terminate()
look("after it, ps", shell, hi, input: null)
