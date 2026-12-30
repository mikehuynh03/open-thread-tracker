import Foundation
import Testing
@testable import TrackerCore

private final class Checkout {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "tracker-looks-\(UUID())")
    var file: URL { folder.appending(path: "projects.json") }

    deinit { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    func write(_ path: String, _ text: String = "") throws -> URL {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func look(_ name: String = "claude", in path: String = "") -> ProjectLook {
        LavishProjects(file: file).look(of: name, folder: folder.appending(path: path).path)
    }
}

@Test func unchangedIconsReuseTheirCopyAndMissingCopiesAreRebuilt() throws {
    let repo = Checkout()
    let source = try repo.write("app/favicon.ico", "one")
    let folder = repo.folder.appending(path: "pictures")
    var reads = 0
    let icons = ProjectIcons { reads += 1; return try Data(contentsOf: $0) }
    #expect(icons.acceptsFavicon(source))
    let name = try #require(icons.copy(source, to: folder))
    icons.finishPass()
    #expect(icons.copy(source, to: folder) == name)
    #expect(reads == 1)
    try FileManager.default.removeItem(at: folder.appending(path: name))
    #expect(icons.copy(source, to: folder) == name)
    #expect(reads == 2)
    try repo.write("app/favicon.ico", "changed")
    let changed = try #require(icons.copy(source, to: folder))
    #expect(changed != name && reads == 3)
    icons.finishPass()
    let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
    try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: source.path)
    let before = try #require(icons.copy(source, to: folder))
    try Data("another".utf8).write(to: source, options: .atomic)
    try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: source.path)
    let replacement = try #require(icons.copy(source, to: folder))
    #expect(replacement != before)
    icons.finishPass()
    icons.finishPass()
    let count = reads
    #expect(icons.copy(source, to: folder) == replacement && reads == count + 1)
    try FileManager.default.removeItem(at: source)
    #expect(icons.copy(source, to: folder) == nil)
}

@Test func anEntryGivesColourInkTileAndIcon() throws {
    let repo = Checkout()
    let icon = try repo.write("fruit.png")
    try repo.write("projects.json", ##"{"lemon":{"colour":"#123","ink":"#abc","tile":"#789","icon":"\##(icon.path)"},"skills":{"icon":"\##(icon.path)"}}"##)
    let look = repo.look("lemon")
    #expect(look.colour == "#123" && look.ink == "#abc" && look.tile == "#789")
    #expect(look.letter == "L" && look.icon == icon)
    #expect(repo.look("skills").colour == "#8f5f1c" && repo.look("skills").icon == icon)
}

@Test func aProjectWithoutAnEntryGetsLavishsPick() {
    let repo = Checkout()
    for (name, colour) in [("claude", "#6b5bd2"), ("skills", "#8f5f1c"), ("plum-web", "#3f7d3a")] {
        let look = repo.look(name)
        #expect(look.colour == colour && look.ink == "#fff" && look.tile == colour)
        #expect(look.letter == name.prefix(1).uppercased() && look.icon == nil)
    }
}

@Test func aColourAnEntryUsesIsSkipped() throws {
    let repo = Checkout()
    try repo.write("projects.json", ##"{"claude":{"colour":"#6b5bd2"},"sky":{"colour":"#8fb4e8"}}"##)
    #expect(repo.look("case-files").colour == "#1d7f78")
    #expect(repo.look("sky").ink == "#12243d")
}

@Test func aBrokenSettingsFileCountsAsEmpty() throws {
    let repo = Checkout()
    let missing = repo.look()
    #expect(missing.colour == "#6b5bd2")
    for text in ["{", "[]", #"{"claude":{"colour":33}}"#] {
        try repo.write("projects.json", text)
        #expect(repo.look() == missing)
    }
}

@Test func theIconComesFromTheMainCheckout() throws {
    let repo = Checkout()
    let icon = try repo.write("main/app/icon.svg")
    try repo.write("main/.git/worktrees/x/HEAD")
    try repo.write("linked/.git", "gitdir: \(repo.folder.path)/main/.git/worktrees/x\n")
    try repo.write("linked/a/b/file")
    #expect(repo.look(in: "linked/a/b").icon == icon)
    #expect(repo.look(in: "main/app").icon == icon)
    let plain = try repo.write("plain/app/icon.png")
    try repo.write("plain/.git/HEAD")
    #expect(repo.look(in: "plain").icon == plain)
    #expect(repo.look(in: "main/deleted").icon == nil)
}

@Test func iconsAreFoundInLavishsOrder() throws {
    let repo = Checkout()
    try repo.write(".git/HEAD")
    let paths = ["override.png", "app/icon.svg", "app/icon.png", "src/app/icon.svg", "src/app/icon.png", "public/icon.svg", ".lavish/logo.png", "app/favicon.ico", "src/app/favicon.ico"]
    let icons = try paths.map { try repo.write($0) }
    try repo.write("projects.json", #"{"claude":{"icon":"\#(icons[0].path)"}}"#)
    for icon in icons {
        #expect(repo.look().icon == icon)
        try FileManager.default.removeItem(at: icon)
    }
    let outside = try repo.write("other.svg")
    try repo.write("project/.git/HEAD")
    let link = try repo.write("project/app/.keep").deletingLastPathComponent().appending(path: "icon.svg")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    let safe = try repo.write("project/app/icon.png")
    #expect(repo.look(in: "project").icon == safe)
}

@Test func onlyTheTwoStockFaviconsAreSkipped() {
    #expect(isStockFavicon(hash: "2b8ad2d33455a8f736fc3a8ebf8f0bdea8848ad4c0db48a2833bd0f9cd775932"))
    #expect(isStockFavicon(hash: "c28fdd2a4f31e2dc64f653962286da5c82a4cdfc518b242d32812c624e9a19a4"))
    #expect(!isStockFavicon(hash: "c28fdd2a4f31e2dc64f653962286da5c82a4cdfc518b242d32812c624e9a19a5"))
}
