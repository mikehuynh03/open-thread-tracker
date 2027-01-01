import Foundation
import Testing
import TrackerCore

private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "tracker-store-\(UUID().uuidString)") }
private func names(in folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

@Test func savedStateComesBackTheSame() throws {
    let store = Store(folder: folder())
    let saved = Saved(seenAt: ["a": Date(timeIntervalSinceReferenceDate: 800_000_000.123)], deletedAt: ["b": .now],
                      statusLine: ["a": "Drawing the café bed"], worktree: ["a": "id::/a/b"], app: ["b": "/Applications/Zed.app"], tabName: ["a": "herb-bed-1"], tucked: true, opensCards: false,
                      place: Place(corner: "bl", x: 20.5, y: 340))
    try store.save(saved)
    #expect(try store.load() == saved)
    try store.save(Saved())
    #expect(try store.load() == Saved())
}

@Test func theFirstLoadIsEmptyAndWritesNothing() throws {
    let folder = folder()
    #expect(try Store(folder: folder).load() == Saved())
    #expect(!FileManager.default.fileExists(atPath: folder.path))
}

#if !os(Windows)
@Test func newTrackerFoldersKeepSessionNotesPrivate() throws {
    let store = folder(), lock = folder()
    try Store(folder: store).save(Saved())
    #expect(isOnlyCopy(holding: lock.appending(path: "running.lock")))
    for directory in [store, lock] {
        let mode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }
}
#endif

@Test func aSavedFileWithoutANewerFieldStillLoads() throws {
    let folder = folder()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(#"{"seenAt":{"a":5},"deletedAt":{},"statusLine":{"a":"Digging"}}"#.utf8).write(to: folder.appending(path: "state.json"))
    let saved = try Store(folder: folder).load()
    #expect(saved == Saved(seenAt: ["a": Date(timeIntervalSinceReferenceDate: 5)], statusLine: ["a": "Digging"]))
    #expect(saved.opensCards)
    #expect(names(in: folder) == ["state.json"])
}

@Test(arguments: ["tr", "tl", "br", "bl"])
func aSavedPlaceComesBackTheSame(corner: String) throws {
    let store = Store(folder: folder()), place = Place(corner: corner, x: 6, y: 512.25)
    #expect(place != nil)
    try store.save(Saved(place: place))
    #expect(try store.load().place == place)
}

@Test(arguments: [
    #"{"corner":"middle","x":1,"y":2}"#, #"{"corner":"TR","x":1,"y":2}"#, #"{"corner":7,"x":1,"y":2}"#, #"{"corner":"tl","x":"1","y":2}"#,
    #"{"corner":"tl","x":1}"#, "{}", "[]", #""tl""#, "null",
])
func aDamagedPlaceIsTheUsualOneAndTheRestStays(place: String) throws {
    let folder = folder()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(#"{"statusLine":{"a":"Digging"},"place":\#(place),"tucked":true}"#.utf8).write(to: folder.appending(path: "state.json"))
    #expect(try Store(folder: folder).load() == Saved(statusLine: ["a": "Digging"], tucked: true))
    #expect(names(in: folder) == ["state.json"])
}

@Test func aPlaceThatCannotBeUsedOrSavedIsNone() {
    #expect(Place(corner: "", x: 1, y: 2) == nil)
    #expect(Place(corner: "tl", x: .nan, y: 2) == nil)
    #expect(Place(corner: "tl", x: 1, y: .infinity) == nil)
}

@Test func contentThatCannotBeDecodedIsPutAsideAndTheAppStartsEmpty() throws {
    let folder = folder()
    let store = Store(folder: folder)
    try store.save(Saved())
    let broken = ["{\"seenAt\":", "not json", #"{"seenAt":7}"#]
    for text in broken {
        try Data(text.utf8).write(to: folder.appending(path: "state.json"))
        #expect(try store.load() == Saved())
    }
    // Each one keeps its own file.
    #expect(names(in: folder) == ["state.broken-2.json", "state.broken-3.json", "state.broken.json"])
    #expect(try ["state.broken.json", "state.broken-2.json", "state.broken-3.json"].map { try String(contentsOf: folder.appending(path: $0), encoding: .utf8) } == broken)
}

/// Windows has no such numbers for a file, so nothing there can be made unreadable this way.
#if os(Windows)
let canForbid = false
#else
let canForbid = true
#endif

/// Three folders that are on every computer, one in the other, and a file.
#if os(Windows)
let top = "C:/", middle = "C:/Windows", deep = "C:/Windows/System32", aFile = "C:/Windows/System32/drivers/etc/hosts"
#else
let top = "/", middle = "/usr", deep = "/usr/bin", aFile = "/etc/hosts"
#endif

@Test(.enabled(if: canForbid)) func aFileThatCannotBeReadIsAnErrorAndStaysWhereItIs() throws {
    let folder = folder()
    let store = Store(folder: folder)
    let file = folder.appending(path: "state.json")
    try store.save(Saved(statusLine: ["a": "Digging"]))
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    #expect(throws: (any Error).self) { try store.load() }
    #expect(names(in: folder) == ["state.json"])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    #expect(try store.load() == Saved(statusLine: ["a": "Digging"]))
}

// Electron has a lock of its own, and the Mac app is the only one that asks this one.
#if !os(Windows)
@Test func onlyOneCopyOfTheAppHoldsTheLock() throws {
    let file = folder().appending(path: "running.lock")
    #expect(isOnlyCopy(holding: file))
    #expect(!isOnlyCopy(holding: file))
    #expect(isOnlyCopy(holding: folder().appending(path: "running.lock")))
    #expect(isOnlyCopy(holding: URL(filePath: "/dev/null/running.lock")), "a lock that can't be made keeps nobody out")
}
#endif
