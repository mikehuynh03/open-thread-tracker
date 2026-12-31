#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
#if canImport(Glibc)
import Glibc
#endif

public struct ProjectLook: Equatable, Sendable {
    public let colour, ink, tile, letter: String
    public let icon: URL?
}

/// Keep only the hashes between passes. A favicon can be checked for a stock image
/// and copied in the same pass without reading its bytes twice.
final class ProjectIcons {
    private struct Icon {
        let stamp: Stamp
        let hash: String
        var data: Data?

        func name(for file: URL) -> String { "\(hash.prefix(32)).\(file.pathExtension.lowercased())" }
    }
    private struct Stamp: Equatable {
        #if os(Windows)
        // There is no time of the last change to anything here, only that of the last write.
        let file: Refresher.Stamp
        init?(_ file: URL) {
            guard let stamp = Refresher.Stamp(file) else { return nil }
            self.file = stamp
        }
        #else
        let inode: UInt64
        let seconds, nanoseconds: Int
        init?(_ file: URL) {
            var info = stat()
            guard stat(file.path, &info) == 0 else { return nil }
            #if os(macOS)
            let changed = info.st_ctimespec
            #else
            let changed = info.st_ctim
            #endif
            (inode, seconds, nanoseconds) = (UInt64(info.st_ino), changed.tv_sec, changed.tv_nsec)
        }
        #endif
    }
    private var known: [URL: Icon] = [:]
    private var used: Set<URL> = []
    private let read: (URL) throws -> Data

    init(read: @escaping (URL) throws -> Data = { try Data(contentsOf: $0) }) { self.read = read }

    private func load(_ file: URL, copyingTo folder: URL? = nil) -> Icon? {
        // An editor can replace a file while preserving its size and modification date.
        guard let stamp = Stamp(file) else { return nil }
        used.insert(file)
        if let icon = known[file], icon.stamp == stamp {
            if let folder, icon.data == nil {
                let copy = folder.appending(path: icon.name(for: file))
                if FileManager.default.fileExists(atPath: copy.path) { return icon }
            } else { return icon }
        }
        guard let data = try? read(file) else { return nil }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let icon = Icon(stamp: stamp, hash: hash, data: data)
        known[file] = icon
        return icon
    }

    func acceptsFavicon(_ file: URL) -> Bool {
        guard let icon = load(file) else { return false }
        return !isStockFavicon(hash: icon.hash)
    }

    func copy(_ file: URL, to folder: URL) -> String? {
        guard let icon = load(file, copyingTo: folder) else { return nil }
        let name = icon.name(for: file)
        guard let data = icon.data, !FileManager.default.fileExists(atPath: folder.appending(path: name).path) else { return name }
        return Self.save(data, as: name, in: folder)
    }

    static func save(_ data: Data, as name: String, in folder: URL) -> String? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: name), options: .atomic)
            return name
        } catch { return nil }
    }

    func finishPass() {
        known = known.filter { used.contains($0.key) }
        for key in known.keys { known[key]?.data = nil }
        used.removeAll()
    }
}

public struct LavishProjects {
    private let icons: ProjectIcons
    private struct Entry: Decodable {
        let colour, ink, tile, icon: String?
    }
    private let entries: [String: Entry]
    private static let palette = [
        ("#6b5bd2", "#fff"), ("#1d7f78", "#fff"), ("#8f5f1c", "#fff"), ("#3f7d3a", "#fff"),
        ("#a04a72", "#fff"), ("#4a5160", "#fff"), ("#8fb4e8", "#12243d"), ("#d8c48a", "#2b2410")
    ]

    public init(file: URL) { self.init(file: file, icons: ProjectIcons()) }

    init(file: URL, icons: ProjectIcons) {
        self.icons = icons
        entries = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))) ?? [:]
    }

    public func look(of name: String, folder: String) -> ProjectLook {
        let entry = entries[name]
        let colour = entry?.colour ?? pick(for: name)
        let ink = entry?.ink ?? Self.palette.first { $0.0 == colour }?.1 ?? "#fff"
        return ProjectLook(colour: colour, ink: ink, tile: entry?.tile ?? colour, letter: name.prefix(1).uppercased(),
                           icon: icon(entry?.icon, folder: folder, icons: icons))
    }

    public func projects(for threads: [SessionThread], copyIcon: (URL) -> String? = { _ in nil }) -> [PageState.Project] {
        let first = Dictionary(threads.map { ($0.project, $0.sessions.last!.facts.cwd) }) { first, _ in first }
        return first.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { name, folder in
            let look = look(of: name, folder: folder)
            return PageState.Project(name: name, colour: look.colour, ink: look.ink, tile: look.tile, letter: look.letter,
                                     icon: look.icon.flatMap(copyIcon).map { "tracker://p/\($0)" })
        }
    }

    private func pick(for name: String) -> String {
        let palette = Self.palette
        let start = Int(Array(SHA256.hash(data: Data(name.utf8)))[0]) % palette.count
        let used = Set(entries.values.compactMap(\.colour))
        for offset in palette.indices {
            let colour = palette[(start + offset) % palette.count].0
            if !used.contains(colour) { return colour }
        }
        return palette[start].0
    }
}

/// The main folder of the repo that `folder` is in, or the folder itself outside of one. Nil when it is gone.
func checkout(_ folder: String) -> URL? {
    let cwd = URL(filePath: folder, directoryHint: .isDirectory).resolvingSymlinksInPath()
    guard isAbsolute(folder), (try? cwd.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
    var root = cwd
    while root.pathComponents.count > 1 {
        let git = root.appending(path: ".git")
        var directory: ObjCBool = false
        if FileManager.default.fileExists(atPath: git.path, isDirectory: &directory) {
            guard !directory.boolValue, let text = try? String(contentsOf: git, encoding: .utf8), text.hasPrefix("gitdir: ") else { return root }
            let path = text.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
            let worktrees = URL(filePath: path, relativeTo: root).deletingLastPathComponent()
            let main = worktrees.deletingLastPathComponent()
            guard worktrees.lastPathComponent == "worktrees", main.lastPathComponent == ".git" else { return root }
            return main.deletingLastPathComponent().resolvingSymlinksInPath()
        }
        root.deleteLastPathComponent()
    }
    return cwd
}

private func icon(_ path: String?, folder: String, icons: ProjectIcons) -> URL? {
    func regular(_ url: URL) -> Bool {
        ["svg", "png", "ico"].contains(url.pathExtension.lowercased()) && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
    if let path, isAbsolute(path) {
        let file = URL(filePath: path)
        if regular(file) { return file }
    }
    guard let root = checkout(folder) else { return nil }
    for path in ["app/icon.svg", "app/icon.png", "src/app/icon.svg", "src/app/icon.png", "public/icon.svg", ".lavish/logo.png", "app/favicon.ico", "src/app/favicon.ico"] {
        let file = root.appending(path: path).resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"), regular(file) else { continue }
        if path.hasSuffix(".ico"), !icons.acceptsFavicon(file) { continue }
        return file
    }
    return nil
}

func isStockFavicon(hash: String) -> Bool {
    hash == "2b8ad2d33455a8f736fc3a8ebf8f0bdea8848ad4c0db48a2833bd0f9cd775932" ||
        hash == "c28fdd2a4f31e2dc64f653962286da5c82a4cdfc518b242d32812c624e9a19a4"
}
