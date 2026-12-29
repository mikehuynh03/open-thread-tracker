import Foundation
import Synchronization

public struct CommandTimeout: Error {
    public init() {}
}

/// Runs a program without a shell, with a bare environment, and gives up after `timeout` seconds.
public func runCommand(_ executable: String, _ arguments: [String], timeout: TimeInterval) throws -> (status: Int32, output: Data) {
    let process = Process()
    let output = Pipe(), errors = Pipe()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.environment = ["HOME": NSHomeDirectory()]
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
            let data = try? pipe.fileHandleForReading.readToEnd()
            if isOutput { read.data.withLock { $0 = data ?? Data() } }
            finished.leave()
        }
    }

    guard finished.wait(timeout: .now() + timeout) == .success else {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        // A child of the program can hold the pipes open, and the two reads with them.
        try? output.fileHandleForReading.close()
        try? errors.fileHandleForReading.close()
        throw CommandTimeout()
    }
    return (process.terminationStatus, read.data.withLock { $0 })
}

private final class Received: Sendable {
    let data = Mutex(Data())
}
