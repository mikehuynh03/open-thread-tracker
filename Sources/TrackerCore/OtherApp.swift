#if os(macOS)
import Darwin
#endif
import Foundation

/// Where a session runs when that isn't Orca.
public struct OtherApp: Equatable, Sendable {
    /// The app its terminal belongs to, or nil when there is none around it, as in tmux.
    public let app: URL?
    /// The numbers of its process and of those around it, its shell among them. The editor extension finds the terminal by that.
    public let parents: [Int32]
    /// Warp's own link to the pane, or T3 Code's to the thread.
    public let link: URL?
    public let folder: String?
    /// When he last looked at the thread in T3 Code. No other app says that.
    public let seenAt: Date?

    public init(app: URL?, parents: [Int32] = [], link: URL? = nil, folder: String? = nil, seenAt: Date? = nil) {
        self.app = app
        self.parents = parents
        self.link = link
        self.folder = folder
        self.seenAt = seenAt
    }

    /// As in the Dock. Empty without an app. T3 Code can also run without one, and opens its threads in whatever shows them.
    public var name: String { link?.scheme == "t3code" ? "T3 Code" : app.map(appName) ?? "" }
}

/// What the computer does for the sessions that aren't in Orca.
public protocol OtherApps: Sendable {
    /// Shows the session's terminal, or as much of the way there as its app allows.
    func show(_ place: OtherApp, folder: String) async throws
    /// Starts a closed session again in the app it last ran in. False when he has to do it himself: `command` is on his clipboard then.
    /// `outOfSight` and `jumpLost` mean that it was started where he can't see it.
    func resume(_ sessionID: String, command: String, folder: String, in app: URL?) async throws -> Bool
    func browse(_ address: String) async throws
}

/// Warp's link to one of its panes, and nothing else: the text comes from the variables of another program.
func warpLink(_ text: String?) -> URL? {
    guard let text, text.wholeMatch(of: #/warp(?:preview)?://session/[0-9a-f]{32}/#) != nil else { return nil }
    return URL(string: text)
}

#if os(macOS)
private func appName(_ app: URL) -> String { app.deletingPathExtension().lastPathComponent }

/// An editor can itself have been launched from another terminal. A bundled helper still belongs to its enclosing app.
func appAround(_ programs: [String]) -> URL? {
    programs.lazy.compactMap { path in
        path.firstMatch(of: #/^(/.+?\.app)/Contents/#).map { URL(filePath: String($0.1), directoryHint: .isDirectory) }
    }.first
}

/// The processes around this one, from the inside out, and their programs.
func parents(of pid: Int32) -> [(pid: Int32, program: String)] {
    var found: [(pid: Int32, program: String)] = []
    var next = parent(of: pid)
    // 1 is launchd, the parent of every app. The limit is for numbers that change hands while this looks.
    while let pid = next, pid > 1, found.count < 32 {
        found.append((pid, program(of: pid)))
        next = parent(of: pid)
    }
    return found
}

private func parent(of pid: Int32) -> Int32? {
    var info = proc_bsdshortinfo()
    let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
    return Int32(info.pbsi_ppid)
}

private func program(of pid: Int32) -> String {
    var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let length = proc_pidpath(pid, &path, UInt32(path.count))
    return String(decoding: path.prefix(Int(max(length, 0))), as: UTF8.self)
}
#endif
