import Foundation
import Synchronization
#if canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

public struct CommandTimeout: Error {
    public init() {}
}

/// Runs a program without a shell, with a bare environment, and gives up after `timeout` seconds.
public func runCommand(_ executable: String, _ arguments: [String], timeout: TimeInterval) throws -> (status: Int32, output: Data) {
    let process = Process()
    let output = Pipe(), errors = Pipe()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.environment = bareEnvironment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = errors

    let finished = DispatchGroup()
    finished.enter()
    process.terminationHandler = { _ in finished.leave() }
    do { try process.run() } catch {
        finished.leave()
        throw error
    }
    // Both pipes are read while the program runs: a full pipe would stop it for good.
    // On threads of their own: callers block, and enough of them leave the shared pool none to read with.
    let read = Received()
    for (pipe, isOutput) in [(output, true), (errors, false)] {
        finished.enter()
        Thread.detachNewThread {
            #if os(macOS)
            let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            #else
            let data = readToEnd(pipe.fileHandleForReading) { read.isGivenUp.withLock { $0 } }
            #endif
            if isOutput { read.data.withLock { $0 = data } }
            finished.leave()
        }
    }

    guard finished.wait(timeout: .now() + timeout) == .success else {
        if process.isRunning {
            #if os(Windows)
            process.terminate()
            #else
            kill(process.processIdentifier, SIGKILL)
            #endif
        }
        // A child of the program can hold the pipes open, and the two reads with them.
        #if os(macOS)
        try? output.fileHandleForReading.close()
        try? errors.fileHandleForReading.close()
        #else
        read.isGivenUp.withLock { $0 = true }
        #endif
        throw CommandTimeout()
    }
    return (process.terminationStatus, read.data.withLock { $0 })
}

private var bareEnvironment: [String: String] {
    #if os(macOS)
    ["HOME": NSHomeDirectory()]
    #else
    // Orca looks here for its own running app. Windows can't start most programs without the first two.
    ProcessInfo.processInfo.environment.filter {
        ["SYSTEMROOT", "PATH", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "TEMP", "HOME", "XDG_CONFIG_HOME", "XDG_RUNTIME_DIR", "DISPLAY", "WAYLAND_DISPLAY"].contains($0.key.uppercased())
    }
    #endif
}

private final class Received: Sendable {
    let data = Mutex(Data())
    let isGivenUp = Mutex(false)
}

#if !os(macOS)
/// Closing a pipe ends a read that waits on it only on macOS. So this waits a tenth of a second at a time, and closes the pipe itself.
private func readToEnd(_ handle: FileHandle, isGivenUp: () -> Bool) -> Data {
    defer { try? handle.close() }
    var all = Data()
    while !isGivenUp() {
        #if os(Windows)
        var ready: DWORD = 0
        guard PeekNamedPipe(handle._handle, nil, 0, nil, &ready, nil) else { break }
        if ready == 0 {
            Sleep(10)
            continue
        }
        guard let chunk = try? handle.read(upToCount: Int(ready)), !chunk.isEmpty else { break }
        #else
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        let count = poll(&descriptor, 1, 100)
        if count == 0 || count < 0 && errno == EINTR { continue }
        guard count > 0, let chunk = try? handle.read(upToCount: 1 << 16), !chunk.isEmpty else { break }
        #endif
        all += chunk
    }
    return all
}
#endif
