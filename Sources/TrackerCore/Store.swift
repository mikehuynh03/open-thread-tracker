import Foundation
import Synchronization
#if canImport(Glibc)
import Glibc
#endif

/// Where he put the shape: the corner of the page it is closest to, and how far from it. Nil is the place at the top right.
public struct Place: Codable, Equatable, Sendable {
    public var corner: String
    public var x, y: Double

    /// Nil for a corner there isn't, and for numbers that no file can hold.
    public init?(corner: String, x: Double, y: Double) {
        guard ["tr", "tl", "br", "bl"].contains(corner), x.isFinite, y.isFinite else { return nil }
        self.corner = corner
        self.x = x
        self.y = y
    }
}

/// What the app remembers itself, all by session id.
public struct Saved: Codable, Equatable, Sendable {
    public var seenAt: [String: Date]
    public var deletedAt: [String: Date]
    /// Claude's last one-line status, which Orca forgets when the tab closes. Empty when Claude took it back.
    public var statusLine: [String: String]
    /// The exact Orca worktree id the session last ran in, to reopen it there.
    public var worktree: [String: String]
    /// The path of the app the session last ran in, when that wasn't Orca.
    public var app: [String: String]
    /// The last name of the session's tab, which Orca forgets too. Some sessions have their thread's name only there.
    public var tabName: [String: String]
    /// The row is tucked away.
    public var tucked: Bool
    /// A card opens by itself when a session asks something new.
    public var opensCards: Bool
    /// Where he put the shape.
    public var place: Place?

    public init(seenAt: [String: Date] = [:], deletedAt: [String: Date] = [:], statusLine: [String: String] = [:], worktree: [String: String] = [:],
                app: [String: String] = [:], tabName: [String: String] = [:], tucked: Bool = false, opensCards: Bool = true, place: Place? = nil) {
        self.seenAt = seenAt
        self.deletedAt = deletedAt
        self.statusLine = statusLine
        self.worktree = worktree
        self.app = app
        self.tabName = tabName
        self.tucked = tucked
        self.opensCards = opensCards
        self.place = place
    }

    mutating func keep(only ids: Set<String>) {
        seenAt = seenAt.filter { ids.contains($0.key) }
        deletedAt = deletedAt.filter { ids.contains($0.key) }
        statusLine = statusLine.filter { ids.contains($0.key) }
        worktree = worktree.filter { ids.contains($0.key) }
        app = app.filter { ids.contains($0.key) }
        tabName = tabName.filter { ids.contains($0.key) }
    }

    // Written out, because the generated one refuses a file saved before a field existed.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        seenAt = try values.decodeIfPresent([String: Date].self, forKey: .seenAt) ?? [:]
        deletedAt = try values.decodeIfPresent([String: Date].self, forKey: .deletedAt) ?? [:]
        statusLine = try values.decodeIfPresent([String: String].self, forKey: .statusLine) ?? [:]
        worktree = try values.decodeIfPresent([String: String].self, forKey: .worktree) ?? [:]
        app = try values.decodeIfPresent([String: String].self, forKey: .app) ?? [:]
        tabName = try values.decodeIfPresent([String: String].self, forKey: .tabName) ?? [:]
        tucked = try values.decodeIfPresent(Bool.self, forKey: .tucked) ?? false
        opensCards = try values.decodeIfPresent(Bool.self, forKey: .opensCards) ?? true
        // A damaged one is no reason to lose the rest.
        place = (try? values.decodeIfPresent(Place.self, forKey: .place)).flatMap { Place(corner: $0.corner, x: $0.x, y: $0.y) }
    }
}

/// Whoever reads the file finds either all of the old one or all of the new one.
func replace(_ file: URL, with data: Data) throws {
    #if os(Windows)
    // While another program reads the file, as one that looks for viruses does with each new one, Windows lets nothing take its place.
    for _ in 0..<20 {
        if (try? data.write(to: file, options: .atomic)) != nil { return }
        Thread.sleep(forTimeInterval: 0.01)
    }
    #endif
    try data.write(to: file, options: .atomic)
}

public struct Store: Sendable {
    private let folder: URL
    private var file: URL { folder.appending(path: "state.json") }

    public init(folder: URL) {
        self.folder = folder
    }

    /// Empty on the first start, and after content that can't be decoded, which is put aside as `state.broken.json`.
    /// Any other failure is thrown. Don't save after one: the file may still be good.
    public func load() throws -> Saved {
        let files = FileManager.default
        guard files.fileExists(atPath: file.path) else { return Saved() }
        let data = try Data(contentsOf: file)
        do {
            return try JSONDecoder().decode(Saved.self, from: data)
        } catch {
            var aside = folder.appending(path: "state.broken.json")
            var count = 1
            while files.fileExists(atPath: aside.path) {
                count += 1
                aside = folder.appending(path: "state.broken-\(count).json")
            }
            try files.moveItem(at: file, to: aside)
            return Saved()
        }
    }

    public func save(_ saved: Saved) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try replace(file, with: JSONEncoder().encode(saved))
    }
}

/// The one place where what the app remembers is read and changed. It loads at the first use.
public final class Memory: Sendable {
    private let store: Store
    private let held = Mutex<(saved: Saved?, onDisk: Saved?)>((nil, nil))

    public init(_ store: Store) {
        self.store = store
    }

    /// Returns what is remembered after `edit`. Throws, and changes nothing, as long as the file can't be loaded.
    /// A save that fails is tried again at the next call.
    @discardableResult
    public func change(_ edit: (inout Saved) -> Void = { _ in }) throws -> Saved {
        try held.withLock { held in
            if held.saved == nil {
                held.onDisk = try store.load()
                held.saved = held.onDisk
            }
            var saved = held.saved!
            edit(&saved)
            held.saved = saved
            if saved != held.onDisk, (try? store.save(saved)) != nil { held.onDisk = saved }
            return saved
        }
    }
}

#if !os(Windows)
/// False when another copy of the app holds `file`. macOS frees it when that copy ends, however it ends.
public func isOnlyCopy(holding file: URL) -> Bool {
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    // Never closed. A command that outlives the app must not keep it, though.
    let lock = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard lock >= 0 else { return true }
    if flock(lock, LOCK_EX | LOCK_NB) == 0 { return true }
    let busy = errno == EWOULDBLOCK
    close(lock)
    return !busy
}
#endif
