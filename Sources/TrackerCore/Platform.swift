import Dispatch
import Foundation
#if canImport(os)
import os
#endif
#if canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

/// What differs between macOS, Linux and Windows, apart from processes.
public enum Platform {
    /// The folder for what the app keeps.
    public static var data: URL {
        #if os(macOS)
        URL.applicationSupportDirectory.appending(path: "open-thread-tracker")
        #elseif os(Windows)
        URL(filePath: ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? NSHomeDirectory() + "/AppData/Local").appending(path: "open-thread-tracker")
        #else
        // The XDG rules say to ignore a relative one.
        URL(filePath: ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory() + "/.local/share")
            .appending(path: "open-thread-tracker")
        #endif
    }
}

func isAbsolute(_ path: String) -> Bool {
    #if os(Windows)
    path.prefixMatch(of: #/[A-Za-z]:[\\/]|\\\\[^\\]/#) != nil
    #else
    path.hasPrefix("/")
    #endif
}

/// The folders of a path, from the outside in.
func folders(in path: String) -> [Substring] {
    #if os(Windows)
    path.split { $0 == "/" || $0 == "\\" }
    #else
    path.split(separator: "/")
    #endif
}

/// Whether two folder names are the same one.
func isSameFolder(_ one: Substring, _ other: Substring) -> Bool {
    #if os(Windows)
    one.lowercased() == other.lowercased()
    #else
    one == other
    #endif
}

/// One spelling of a path that Claude, a program or he wrote, to compare it with others. Windows takes more than one for the same file.
func plainPath(_ path: String) -> String {
    #if os(Windows)
    let path = path.replacing("\\", with: "/")
    return path.dropFirst().hasPrefix(":/") ? path.prefix(1).uppercased() + path.dropFirst() : path
    #else
    path
    #endif
}

/// The same for one from a script. The shell that Claude uses on Windows is Git's, which also writes `/c/Users` for `C:\Users`.
func plainShellPath(_ path: String) -> String {
    #if os(Windows)
    let path = plainPath(path)
    return path.wholeMatch(of: #/\/([A-Za-z])(\/.*)?/#).map { "\($0.1.uppercased()):\($0.2 ?? "/")" } ?? path
    #else
    path
    #endif
}

let homeFolder = plainPath(NSHomeDirectory())

/// Whether there surely is no such file. `fileExists` says no as well to one that he may not see.
func isMissing(_ file: URL) -> Bool {
    #if os(Windows)
    var info = WIN32_FILE_ATTRIBUTE_DATA()
    guard !nativePath(file).withCString(encodedAs: UTF16.self, { GetFileAttributesExW($0, GetFileExInfoStandard, &info) }) else { return false }
    return [DWORD(ERROR_FILE_NOT_FOUND), DWORD(ERROR_PATH_NOT_FOUND)].contains(GetLastError())
    #else
    var info = stat()
    return stat(file.path, &info) != 0 && errno == ENOENT
    #endif
}

/// The path as programs here write it.
public func nativePath(_ url: URL) -> String {
    #if os(Windows)
    url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } }?.replacing("/", with: "\\") ?? url.path
    #else
    url.path
    #endif
}

extension Facts {
    var resumeProgram: String? {
        switch agent?.id {
        case nil: "claude --resume"
        case "codex" where UUID(uuidString: ownID) != nil: "codex resume"
        #if !os(Windows)
        case "gemini" where GeminiSessions.isValidID(ownID): "gemini --resume"
        case "opencode" where OpenCodeSessions.isValidID(ownID): "opencode --session"
        #endif
        default: nil
        }
    }
}

func resumeCommand(for facts: Facts) throws(ActionError) -> String {
    guard let program = facts.resumeProgram else { throw .unreadable }
    return resumeCommand(facts.ownID, in: facts.cwd, command: program)
}

func resumeCommand(_ sessionID: String, in folder: String, command: String = "claude --resume") -> String {
    #if os(Windows)
    // Windows PowerShell has no `&&`. Without the check a missing folder would start Claude in another one.
    return "cd -LiteralPath \(quoted(folder)); if ($?) { \(command) \(quoted(sessionID)) }"
    #else
    return "cd \(quoted(folder)) && \(command) \(quoted(sessionID))"
    #endif
}

/// One word for the shell, whatever is in it.
private func quoted(_ text: String) -> String {
    #if os(Windows)
    // PowerShell takes the curly ones for quotes as well.
    let doubled = text.replacing(#/['‘’‚‛]/#) { $0.0 + $0.0 }
    return "'\(doubled)'"
    #else
    "'\(text.replacingOccurrences(of: "'", with: "'\\''", options: .literal))'"
    #endif
}

/// No words of a session go in here.
struct Log: Sendable {
    #if canImport(os)
    /// Read it with `log show --predicate 'subsystem == "io.github.mikehuynh03.open-thread-tracker"'`.
    private let logger: Logger
    init(category: String) { logger = Logger(subsystem: "io.github.mikehuynh03.open-thread-tracker", category: category) }
    func error(_ text: String) { logger.error("\(text, privacy: .public)") }
    #else
    init(category: String) {}
    /// The desktop app writes it to `tracker.log`.
    func error(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
    #endif
}

#if !canImport(ObjectiveC)
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }

/// Only macOS has one that an actor can run on.
final class DispatchSerialQueue: SerialExecutor {
    private let queue: DispatchQueue

    init(label: String) { queue = DispatchQueue(label: label) }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedSerialExecutor()) }
    }
}
#endif
