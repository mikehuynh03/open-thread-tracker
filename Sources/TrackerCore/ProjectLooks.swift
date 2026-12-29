import CryptoKit
import Foundation

public struct ProjectLook: Equatable, Sendable {
    public let colour, ink, tile, letter: String
    public let icon: URL?
}

public struct LavishProjects {
    private struct Entry: Decodable {
        let colour, ink, tile, icon: String?
    }
    private let entries: [String: Entry]
    private static let palette = [
        ("#6b5bd2", "#fff"), ("#1d7f78", "#fff"), ("#8f5f1c", "#fff"), ("#3f7d3a", "#fff"),
        ("#a04a72", "#fff"), ("#4a5160", "#fff"), ("#8fb4e8", "#12243d"), ("#d8c48a", "#2b2410")
    ]

    public init(file: URL) {
        entries = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))) ?? [:]
    }

    public func look(of name: String, folder: String) -> ProjectLook {
        let entry = entries[name]
        let colour = entry?.colour ?? pick(for: name)
        let ink = entry?.ink ?? Self.palette.first { $0.0 == colour }?.1 ?? "#fff"
        return ProjectLook(colour: colour, ink: ink, tile: entry?.tile ?? colour, letter: name.prefix(1).uppercased(),
                           icon: icon(entry?.icon, folder: folder))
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
    guard folder.hasPrefix("/"), (try? cwd.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
    var root = cwd
    while root.path != "/" {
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

private func icon(_ path: String?, folder: String) -> URL? {
    func regular(_ url: URL) -> Bool {
        ["svg", "png", "ico"].contains(url.pathExtension.lowercased()) && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
    if let path, path.hasPrefix("/") {
        let file = URL(filePath: path)
        if regular(file) { return file }
    }
    guard let root = checkout(folder) else { return nil }
    for path in ["app/icon.svg", "app/icon.png", "src/app/icon.svg", "src/app/icon.png", "public/icon.svg", ".lavish/logo.png", "app/favicon.ico", "src/app/favicon.ico"] {
        let file = root.appending(path: path).resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"), regular(file) else { continue }
        if path.hasSuffix(".ico") {
            guard let data = try? Data(contentsOf: file) else { continue }
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if isStockFavicon(hash: hash) { continue }
        }
        return file
    }
    return nil
}

func isStockFavicon(hash: String) -> Bool {
    hash == "2b8ad2d33455a8f736fc3a8ebf8f0bdea8848ad4c0db48a2833bd0f9cd775932" ||
        hash == "c28fdd2a4f31e2dc64f653962286da5c82a4cdfc518b242d32812c624e9a19a4"
}
