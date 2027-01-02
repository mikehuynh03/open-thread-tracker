import Foundation
import Synchronization
import Testing
import TrackerCore
#if os(macOS)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#endif

private let start = Date(timeIntervalSince1970: 1_772_442_000)

private final class FakeOrca: ReadOnlyOrca {
    struct Desk { var works = true, isFront = true, line: String? = "Digging", calls = 0, now = start.addingTimeInterval(600), asleep = 0.0, trees: [OrcaWorktree]? }
    let desk = Mutex(Desk())
    /// Orca hangs in it while a test holds it with `isHanging`.
    private let gate = NSLock()
    func hang(_ on: Bool) { on ? gate.lock() : gate.unlock() }

    let isAsked = Mutex(false)

    func worktrees() throws -> [OrcaWorktree] {
        isAsked.withLock { $0 = true }
        gate.withLock {}
        return try desk.withLock { desk in
            desk.calls += 1
            guard desk.works else { throw OrcaError.unreadable }
            return desk.trees ?? [OrcaWorktree(id: "w", path: "/g", project: "garden", isActive: true, statusLines: desk.line.map { ["t:1": $0] } ?? [:])]
        }
    }
    func terminals() throws -> OrcaTerminals {
        let front = desk.withLock { $0.isFront }
        return OrcaTerminals(panes: [OrcaPane(handle: "term_1", paneKey: "t:1", worktreeID: "w", worktreePath: "/g"),
                                     OrcaPane(handle: "term_2", paneKey: "t:2", worktreeID: "w", worktreePath: "/g")],
                             tabs: [OrcaTab(worktreeID: "w", id: "t", title: nil, activeLeafID: "1", isActive: front)])
    }
}

/// Claude's folder and the app's own, both temporary.
private struct Garden {
    let orca = FakeOrca()
    let folder: URL
    let memory: Memory
    let refresher: Refresher
    let t3: T3Desk

    /// A `folder` another has used is the app after a restart.
    init(saved: Saved? = nil, folder used: URL? = nil, icon: @escaping @Sendable (OtherApp) -> Data? = { _ in nil }) throws {
        t3 = try T3Desk()
        folder = used ?? FileManager.default.temporaryDirectory.appending(path: "tracker-refresh-\(UUID().uuidString)")
        for name in ["claude/sessions", "claude/projects/-g", "lavish"] {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        let store = Store(folder: folder.appending(path: "data"))
        if let saved { try store.save(saved) }
        memory = Memory(store)
        refresher = Refresher(orca: orca, claude: folder.appending(path: "claude"), memory: memory, pictures: folder.appending(path: "data/pictures"),
                              lavish: folder.appending(path: "lavish"), t3: T3Threads(home: t3.home), icon: icon,
                              process: { pid in ClaudeProcess(environment: ["ORCA_PANE_KEY": "t:\(pid)", "TERM_PROGRAM": pid < 9 ? "Orca" : "zed"], tty: "tty\(pid)", isForeground: true, startedAt: start,
                                                               app: URL(filePath: pid < 9 ? "/Applications/Orca.app" : zed)) },
                              clock: { [orca] in orca.desk.withLock { $0.now } },
                              uptime: { [orca] in orca.desk.withLock { $0.now.timeIntervalSince(start) - $0.asleep } })
    }

    func set(_ change: (inout FakeOrca.Desk) -> Void) { orca.desk.withLock { change(&$0) } }
    func open(_ pid: Int, _ id: String, status: String = "idle", entrypoint: String = "cli") throws {
        try Data(#"{"pid":\#(pid),"sessionId":"\#(id)","status":"\#(status)","kind":"interactive","entrypoint":"\#(entrypoint)"}"#.utf8)
            .write(to: folder.appending(path: "claude/sessions/\(pid).json"))
    }
    func transcript(_ id: String) -> URL { folder.appending(path: "claude/projects/-g/\(id).jsonl") }
    func write(_ id: String, cwd: String = "/g", entrypoint: String = "cli", _ lines: (second: Double, isHis: Bool, text: String)...) throws {
        let text = lines.map { line in
            let time = start.addingTimeInterval(line.second).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            return #"{"type":"\#(line.isHis ? "user" : "assistant")","uuid":"\#(id)-\#(Int(line.second))","timestamp":"\#(time)","entrypoint":"\#(entrypoint)","cwd":"\#(cwd)",\#(line.isHis ? #""origin":{"kind":"human"},"# : "")"message":{"content":[{"type":"text","text":"\#(line.text)"}]}}"# + "\n"
        }.joined()
        let old = (try? Data(contentsOf: transcript(id))) ?? Data()
        try (old + Data(text.utf8)).write(to: transcript(id))
    }
    func addPicture(to id: String, width: Int) throws {
        #if os(macOS)
        let context = CGContext(data: nil, width: width, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let png = NSMutableData(), file = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(file, context.makeImage()!, nil)
        CGImageDestinationFinalize(file)
        #else
        // Only its head is read here.
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, UInt8(width >> 8), UInt8(width & 255), 0, 0, 1, 44, 8, 2, 0, 0, 0, 0])
        #endif
        let line = #"{"type":"user","timestamp":"2026-03-02T09:00:06.000Z","entrypoint":"cli","cwd":"/g","message":{"content":[{"type":"image","source":{"type":"base64","data":"\#((png as Data).base64EncodedString())"}}]}}"# + "\n"
        try (Data(contentsOf: transcript(id)) + Data(line.utf8)).write(to: transcript(id))
    }
    func pass(orcaIsRunning: Bool = true, orcaIsFront: Bool = false, after seconds: Double = 3) async -> PageState? {
        set { $0.now += seconds }
        return await refresher.pass(orcaIsRunning: orcaIsRunning, orcaIsFront: orcaIsFront)
    }
    var onDisk: Saved { get throws { try Store(folder: folder.appending(path: "data")).load() } }
}

private let asks = "Done.\\n\\nFor you: Plant it? (Plant it / Wait)"

@Test func aQuestionShowsOnThePassAfterItIsWritten() async throws {
    let garden = try Garden()
    try garden.open(1, "a", status: "busy")
    try garden.write("a", (0, true, "Dig"))
    #expect(await garden.pass()?.threads.map(\.state) == ["running"])
    try garden.write("a", (5, false, asks))
    try garden.open(1, "a")
    let state = try #require(await garden.pass())
    #expect(state.threads.count(where: { $0.state == "needsYou" }) == 1)
    #expect(state.threads.first?.sessions.first?.ask?.question == "Plant it?")
    #expect(state.problem == nil)
}

@Test func newsComesOnceAndNotAfterAGreyRow() async throws {
    let garden = try Garden()
    try garden.open(1, "a", status: "busy")
    try garden.write("a", (0, true, "Dig"))
    _ = await garden.pass()
    try garden.write("a", (5, false, asks))
    try garden.open(1, "a")
    _ = await garden.pass()
    // Kept until it is taken, also over a pass that finds nothing changed.
    _ = await garden.pass()
    #expect(garden.refresher.takeNews() == ["a"])
    #expect(garden.refresher.takeNews() == [])

    try garden.open(1, "a", status: "busy")
    _ = await garden.pass()
    garden.set { $0.works = false }
    try garden.write("a", (10, false, "For you: Water it? (Water / Wait)"))
    try garden.open(1, "a")
    #expect(await garden.pass(after: 9)?.problem == "Can't read Orca")
    garden.set { $0.works = true }
    #expect(await garden.pass()?.threads.first?.state == "needsYou")
    #expect(garden.refresher.takeNews() == [])
    // The row is good again, and so is the next question.
    try garden.open(1, "a", status: "busy")
    _ = await garden.pass()
    try garden.write("a", (15, false, "For you: Cut it? (Cut / Wait)"))
    try garden.open(1, "a")
    _ = await garden.pass()
    #expect(garden.refresher.takeNews() == ["a"])
}

/// With and without a Claude of T3's running, as the two are read in different places.
@Test(arguments: [true, false]) func aThreadInT3IsInSightOnceHeHasLookedAtIt(hasProcess: Bool) async throws {
    let garden = try Garden()
    try garden.t3.add("a", used: start)
    try garden.write("a", entrypoint: "t3-code", (0, true, "Dig"), (5, false, asks))
    if hasProcess { try garden.open(9, "a", entrypoint: "t3-code") }
    let front = FrontApp(app: nil, isT3: true)
    _ = await garden.pass()
    #expect(garden.refresher.inSight(front: front) == [])
    let looked = start.addingTimeInterval(6).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    try garden.t3.add("a", used: start, #"{"lastVisitedAt":"\#(looked)"}"#)
    _ = await garden.pass()
    #expect(garden.refresher.inSight(front: front) == ["a"])
}

@Test func aThreadInT3KeepsItsQuestionAfterT3EndedItsClaude() async throws {
    let garden = try Garden()
    try garden.t3.add("a", used: start)
    try garden.write("a", entrypoint: "t3-code", (0, true, "Dig"), (5, false, asks))
    try garden.open(9, "a", entrypoint: "t3-code")
    for hasProcess in [true, false] {
        if !hasProcess { try FileManager.default.removeItem(at: garden.folder.appending(path: "claude/sessions/9.json")) }
        let state = try #require(await garden.pass(orcaIsRunning: false))
        #expect(state.problem == nil)
        #expect(state.threads.map(\.state) == ["needsYou"] && state.threads.first?.project == "g")
        #expect(state.threads.first?.sessions.first?.app == "T3 Code")
        #expect(state.threads.first?.sessions.first?.ask?.question == "Plant it?")
    }
    try garden.t3.add("a", used: start, #"{"settledOverride":"settled"}"#)
    let session = await garden.pass(orcaIsRunning: false)?.threads.first?.sessions.first
    #expect(session?.open == false && session?.canReopen == true)
    // T3 no longer has it.
    try garden.t3.add("a", used: start, deleted: true)
    #expect(await garden.pass(orcaIsRunning: false)?.threads.isEmpty == true)
}

@Test func aThreadSettledInT3StaysInFindWhileItsClaudeWindsDown() async throws {
    let garden = try Garden()
    try garden.t3.add("a", used: start)
    try garden.write("a", entrypoint: "t3-code", (0, true, "Dig"))
    try garden.open(1, "a", entrypoint: "t3-code")
    #expect(await garden.pass()?.threads.first?.sessions.first?.app == "T3 Code")
    try garden.t3.add("a", used: start, #"{"settledOverride":"settled"}"#)
    let session = await garden.pass()?.threads.first?.sessions.first
    #expect(session?.open == false && session?.canReopen == true)
    try garden.open(2, "a")
    #expect(await garden.pass()?.threads.isEmpty == true)
}

@Test func aSessionResumedOutsideT3IsThereBeforeHeTypesAgain() async throws {
    let garden = try Garden()
    try garden.write("a", entrypoint: "t3-code", (0, true, "Dig"))
    try garden.t3.add("a", used: start, deleted: true)
    #expect(await garden.pass()?.threads.isEmpty == true)
    try garden.open(9, "a")
    #expect(await garden.pass()?.threads.first?.sessions.first?.app == "Zed")
}

@Test func aTurnInT3BetweenPassesShowsItsReplyAtOnce() async throws {
    let garden = try Garden()
    try garden.write("a", entrypoint: "t3-code", (0, true, "Dig"))
    try garden.t3.add("a", used: start)
    #expect(await garden.pass()?.threads.first?.state == "stopped")
    try garden.write("a", entrypoint: "t3-code", (605, false, asks))
    try garden.t3.add("a", used: start.addingTimeInterval(605))
    #expect(await garden.pass(after: 15)?.threads.first?.state == "needsYou")
}

@Test func aThreadSettledBetweenPassesShowsItsLastWordsInFind() async throws {
    let garden = try Garden()
    try garden.write("a", entrypoint: "t3-code", (0, true, "Dig"))
    try garden.t3.add("a", used: start)
    #expect(await garden.lastWords() == ["Dig"])
    try garden.write("a", entrypoint: "t3-code", (605, true, "Water"))
    try garden.t3.add("a", used: start.addingTimeInterval(605), #"{"settledOverride":"settled"}"#)
    #expect(await garden.lastWords(after: 15) == ["Water"])
}

@Test func aClosedThreadInT3NeedsNoFolderEvenAfterATerminalTurn() async throws {
    let garden = try Garden()
    try garden.write("a", cwd: "/no/such/folder", (0, true, "Dig"))
    #expect(await garden.pass()?.threads.first?.sessions.first?.canReopen == false)
    try garden.t3.add("a", used: start, archived: true)
    #expect(await garden.pass()?.threads.first?.sessions.first?.canReopen == true)
}

@Test func aPageComesAndGoesWithLavish() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    let row = ##"{"type":"assistant","timestamp":"2026-03-02T09:01:00.000Z","entrypoint":"cli","cwd":"/g","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"lx.sh /garden/beds.html"}}]}}"## + "\n"
    try (Data(contentsOf: garden.transcript("a")) + Data(row.utf8)).write(to: garden.transcript("a"))
    func lavish(_ status: String, _ second: Double) throws {
        let file = garden.folder.appending(path: "lavish/state.json")
        try Data(#"{"sessions":{"1":{"file":"/garden/beds.html","status":"\#(status)"}}}"#.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: start.addingTimeInterval(second)], ofItemAtPath: file.path)
    }
    #expect(await garden.pass()?.threads.first?.sessions.first?.page == nil)
    #expect(garden.refresher.page(of: "a") == nil)
    try lavish("open", 0)
    #expect(await garden.pass()?.threads.first?.sessions.first?.page == "beds")
    #expect(garden.refresher.page(of: "a") == "/garden/beds.html" && garden.refresher.page(of: "b") == nil)
    try lavish("ended", 1)
    #expect(await garden.pass()?.threads.first?.sessions.first?.page == nil)
}

@Test func whatOrcaForgetsIsSavedWhileTheTabIsOpen() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    _ = await garden.pass()
    #expect(try garden.onDisk == Saved(statusLine: ["a": "Digging"], worktree: ["a": "w"]))
    try FileManager.default.removeItem(at: garden.folder.appending(path: "claude/sessions/1.json"))
    #expect(await garden.pass()?.threads.first?.sessions.first?.line == "Digging")
}

@Test func aLineThatClaudeTookBackIsNotKept() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    _ = await garden.pass()
    garden.set { $0.line = nil }
    #expect(await garden.pass()?.threads.first?.sessions.first?.line == "Digging", "Orca knows nothing, so the last line stays")
    garden.set { $0.line = "" }
    #expect(try #require(await garden.pass()?.threads.first?.sessions.first).line == nil)
}

@Test func aSessionIsSeenOnlyInFrontWithOrcaInFront() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    #expect(await garden.pass()?.threads.first?.state == "stopped")
    garden.set { $0.isFront = false }
    #expect(await garden.pass(orcaIsFront: true)?.threads.first?.state == "stopped")
    garden.set { $0.isFront = true }
    // The same pass that sees it already counts it as seen.
    #expect(await garden.pass(orcaIsFront: true)?.threads.first?.state == "resting")
    let seen = try #require(try garden.onDisk.seenAt["a"])
    #expect(await garden.pass()?.threads.first?.state == "resting")
    _ = await garden.pass(orcaIsFront: true)
    #expect(try garden.onDisk.seenAt["a"] == seen, "nothing new to see, so nothing to save")
    try garden.write("a", (700, false, "More"))
    #expect(await garden.pass()?.threads.first?.state == "stopped")
}

@Test func aMessageHeJustTypedInFrontNeverFlashes() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    // Written a moment after the pass looked at its clock.
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"), (604, true, "And now?"))
    #expect(await garden.pass(orcaIsFront: true)?.threads.first?.state == "resting")
}

@Test func whatHeSawIsKeptOverARestart() async throws {
    let garden = try Garden(saved: Saved(seenAt: ["a": start.addingTimeInterval(60)]))
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    #expect(await garden.pass()?.threads.first?.state == "resting")
}

// MARK: Failed and slow passes

@Test func badPassesKeepTheLastGoodStateAndEightSecondsTurnItGrey() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    let good = try #require(await garden.pass())
    garden.set { $0.works = false }
    #expect(await garden.pass() == good)
    #expect(await garden.pass(after: 4.9) == good)
    let grey = try #require(await garden.pass(after: 0.1))
    #expect(grey.problem == "Can't read Orca")
    garden.set { $0.works = true }
    #expect(await garden.pass() == good)
}

@Test func aFailedPassIsTriedAgainAfterASecond() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    _ = await garden.pass()
    #expect(garden.refresher.pause(isTucked: false) == 3)
    #expect(garden.refresher.pause(isTucked: true) == 4.5)
    garden.set { $0.works = false }
    _ = await garden.pass()
    #expect(garden.refresher.pause(isTucked: false) == 1)
    #expect(garden.refresher.pause(isTucked: true) == 1)
    _ = await garden.pass(orcaIsRunning: false)
    #expect(garden.refresher.pause(isTucked: false) == 3, "nothing to wait for")
    garden.set { $0.works = true }
    _ = await garden.pass()
    #expect(garden.refresher.pause(isTucked: false) == 3)
}

@Test func aSlowPassAfterTheLongestPauseIsNotGreyYet() async throws {
    let garden = try Garden()
    let refresher = garden.refresher
    let good = try #require(await garden.pass())
    garden.orca.hang(true)
    garden.orca.isAsked.withLock { $0 = false }
    garden.set { $0.now += refresher.pause(isTucked: true) }
    let slow = Task { await refresher.pass(orcaIsRunning: true, orcaIsFront: false) }
    while !garden.orca.isAsked.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
    // As long as one orca command may take.
    garden.set { $0.now += 4.9 }
    #expect(refresher.current(orcaIsRunning: true) == good)
    garden.set { $0.now += 0.1 }
    #expect(refresher.current(orcaIsRunning: true)?.problem == "Can't read Orca")
    garden.orca.hang(false)
    #expect(await slow.value == good)
}

@Test func aNightAsleepDoesNotTurnItGrey() async throws {
    let garden = try Garden()
    let good = try #require(await garden.pass())
    garden.set { ($0.now, $0.asleep) = ($0.now + 8 * 3600, 8 * 3600) }
    #expect(garden.refresher.current(orcaIsRunning: true)?.problem == nil)
    #expect(await garden.pass() == good)
}

@Test func aSessionFileThatCannotBeToldHoldsUpOnlyItself() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    try garden.write("b", (0, true, "Rake"), (5, false, "Raked"))
    let good = try #require(await garden.pass())
    #expect(good.threads.count == 2)
    // Its Claude lives on, so it may be Claude writing the file right now.
    try Data("{".utf8).write(to: garden.folder.appending(path: "claude/sessions/1.json"))
    #expect(await garden.pass() == good)
    #expect(await garden.pass(after: garden.refresher.pause(isTucked: false)) == good)
    for _ in 0..<2 {
        let state = try #require(await garden.pass(after: garden.refresher.pause(isTucked: false)))
        #expect(state.problem == nil)
        #expect(state.threads.flatMap(\.sessions).map(\.id) == ["b"], "neither as it was nor as a closed one")
    }
    try garden.open(1, "a")
    #expect(await garden.pass() == good)
    try Data("{".utf8).write(to: garden.folder.appending(path: "claude/sessions/1.json"))
    #expect(await garden.pass() == good, "counted from the start again")
}

@Test func aSessionFileOfNobodyKnowsWhomTurnsTheStringGrey() async throws {
    // Never read before, so which session it is can't be said. It must not look closed.
    let garden = try Garden()
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    try Data("{".utf8).write(to: garden.folder.appending(path: "claude/sessions/1.json"))
    for _ in 0..<12 { _ = await garden.pass(after: garden.refresher.pause(isTucked: false)) }
    #expect(await garden.pass()?.problem == "Can't read Orca")
}

// MARK: Sessions and their folders

@Test func withoutOrcaTheRowWorksForEveryOtherApp() async throws {
    let garden = try Garden()
    try garden.open(9, "a")
    try garden.write("a", cwd: deep, (0, true, "Dig"), (5, false, asks))
    let session = try #require(await garden.pass(orcaIsRunning: false)?.threads.first?.sessions.first)
    #expect(session.state == "needsYou")
    #expect(session.app == "Zed")
    #expect(session.ask?.question == "Plant it?")
    #expect(garden.orca.desk.withLock { $0.calls } == 0)
    #expect(try garden.onDisk.app == ["a": zed])
    try FileManager.default.removeItem(at: garden.folder.appending(path: "claude/sessions/9.json"))
    let closed = try #require(await garden.pass(orcaIsRunning: false)?.threads.first?.sessions.first)
    #expect((closed.open, closed.canReopen, closed.app) == (false, true, nil))
    // The app it was in is remembered, until it runs in Orca.
    #expect(try garden.onDisk.app == ["a": zed])
    try garden.open(1, "a")
    #expect(await garden.pass()?.threads.first?.sessions.first?.app == nil)
    #expect(try garden.onDisk.app == [:])
}

@Test func anOrcaThatDoesNotAnswerChangesNothingWhenNoSessionIsInIt() async throws {
    let garden = try Garden()
    try garden.open(9, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    garden.set { $0.works = false }
    for _ in 0..<5 { #expect(await garden.pass()?.problem == nil) }
}

@Test func withoutClaudesFolderItSaysSo() async throws {
    let garden = try Garden()
    try FileManager.default.removeItem(at: garden.folder.appending(path: "claude"))
    for _ in 0..<6 { _ = await garden.pass(orcaIsRunning: false) }
    #expect(await garden.pass(orcaIsRunning: false)?.problem == "Can't read Claude")
}

@Test func aFreshClaudeFolderNeedsNoSessionsOrProjects() async throws {
    let garden = try Garden()
    let claude = garden.folder.appending(path: "claude")
    for name in ["sessions", "projects"] { try FileManager.default.removeItem(at: claude.appending(path: name)) }
    let empty = try #require(await garden.pass(orcaIsRunning: false))
    #expect(empty.problem == nil && empty.threads.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: claude.path).isEmpty)
    try FileManager.default.createDirectory(at: claude.appending(path: "projects/-g"), withIntermediateDirectories: true)
    try garden.write("b", (0, true, "Rake"))
    #expect(await garden.pass(orcaIsRunning: false)?.threads.first?.project == "g")
}

@Test func theLastProjectGoingAwayClearsTheRow() async throws {
    let garden = try Garden()
    try garden.write("a", (0, true, "Dig"))
    #expect(await garden.pass()?.threads.count == 1)
    try FileManager.default.removeItem(at: garden.transcript("a").deletingLastPathComponent())
    #expect(await garden.pass(after: 31)?.threads.isEmpty == true)
}

@Test func anEditorWithNoLiveFolderUsesItsTranscript() async throws {
    let garden = try Garden()
    try garden.open(9, "a")
    try garden.write("a", cwd: "/garden", (0, true, "Dig"))
    #expect(await garden.pass(orcaIsRunning: false)?.threads.first?.project == "garden")
}

@Test func anEditorNeverInheritsOldOrcaLabels() async throws {
    let garden = try Garden(saved: Saved(statusLine: ["a": "Old"], worktree: ["a": "w"], tabName: ["a": "Old tab"]))
    try garden.open(9, "a")
    try garden.write("a", (0, true, "Dig"))
    let row = try #require(await garden.pass(orcaIsRunning: false)?.threads.first?.sessions.first)
    #expect(row.title == "Dig" && row.line == nil)
    #expect(try garden.onDisk == Saved(app: ["a": zed]))
}

@Test func twoTranscriptsOfOneSessionUseTheLatestOnly() async throws {
    let garden = try Garden()
    try garden.write("a", cwd: "/garden", (0, true, "Dig"))
    let other = garden.folder.appending(path: "claude/projects/-h")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: garden.transcript("a"), to: other.appending(path: "a.jsonl"))
    try garden.write("a", cwd: "/pond", (5, true, "Rake"))
    let state = try #require(await garden.pass(orcaIsRunning: false))
    #expect(state.threads.flatMap(\.sessions).map(\.id) == ["a"])
    #expect(state.threads.first?.project == "pond")
}

@Test func aSessionInTwoAppsCannotBeShownAsJustOneOrAsClosed() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.open(9, "a")
    try garden.write("a", (0, true, "Dig"))
    #expect(await garden.pass()?.threads.isEmpty == true)
    let saved = try garden.onDisk
    #expect(saved.app.isEmpty && saved.worktree.isEmpty)
}

@Test func aLiveSessionDoesNotAgeOut() async throws {
    let garden = try Garden()
    try garden.open(9, "a")
    try garden.write("a", (0, true, "Dig"))
    try FileManager.default.setAttributes([.modificationDate: start], ofItemAtPath: garden.transcript("a").path)
    #expect(await garden.pass(orcaIsRunning: false, after: 61 * 86400)?.threads.count == 1)
}

private extension PageState {
    func session(_ id: String) -> PageState.Session? { threads.flatMap(\.sessions).first { $0.id == id } }
}

@Test func quittingOrcaKeepsT3AndOtherEditorsAvailableWhileAnOrcaProcessLingers() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    try garden.t3.add("b", used: start)
    try garden.write("b", entrypoint: "t3-code", (0, true, "Rake"), (5, false, asks))
    try garden.open(9, "c")
    try garden.write("c", (0, true, "Water"), (5, false, asks))
    let both = try #require(await garden.pass())
    #expect(both.session("a")?.open == true && both.session("b")?.open == true)
    let calls = garden.orca.desk.withLock { $0.calls }
    let immediate = try #require(garden.refresher.current(orcaIsRunning: false))
    let refreshed = try #require(await garden.pass(orcaIsRunning: false, after: 10))
    for state in [immediate, refreshed] {
        #expect(state.problem == nil && state.session("a") == nil)
        #expect(state.session("b")?.app == "T3 Code" && state.session("b")?.open == true)
        #expect(state.session("c")?.app == "Zed" && state.session("c")?.open == true)
    }
    #expect(garden.orca.desk.withLock { $0.calls } == calls)
    #expect(await garden.pass()?.session("a")?.open == true)
}

@Test func beforeTheFirstGoodPassThereIsNothingToShow() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    garden.set { $0.works = false }
    #expect(await garden.pass() == nil)
    #expect(await garden.pass(after: 15)?.problem == "Can't read Orca")
}

@Test(.enabled(if: canForbid)) func aFileThatFailedToLoadIsNeverSavedOver() async throws {
    let garden = try Garden(saved: Saved(statusLine: ["old": "Kept"]))
    let file = garden.folder.appending(path: "data/state.json")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    try garden.write("old", (0, true, "Rake"), (5, false, "Raked"))
    #expect(await garden.pass() == nil)
    _ = try? garden.memory.change { $0.tucked = true }
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    #expect(try garden.onDisk == Saved(statusLine: ["old": "Kept"]))
    #expect(await garden.pass()?.threads.count(where: { $0.state == "needsYou" }) == 1)
    #expect(try garden.onDisk.statusLine == ["old": "Kept", "a": "Digging"])
}

/// Everything that can be remembered about each of these.
private func remembered(_ ids: String...) -> Saved {
    let dates = Dictionary(uniqueKeysWithValues: ids.map { ($0, start.addingTimeInterval(60)) }), words = Dictionary(uniqueKeysWithValues: ids.map { ($0, "w") })
    return Saved(seenAt: dates, deletedAt: dates, statusLine: words, worktree: words, app: words, tabName: words, tucked: true)
}

@Test func whatIsRememberedGoesWithTheTranscript() async throws {
    var saved = remembered("open", "closed", "old", "gone")
    saved.app["open"] = nil
    let garden = try Garden(saved: saved)
    garden.set { ($0.now, $0.line) = (.now, "w") }
    try garden.open(1, "open")
    try garden.write("closed", (0, true, "Dig"), (5, false, "Dug"))
    try garden.write("old", (0, true, "Dig"), (5, false, "Dug"))
    func age(_ days: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-days * 24 * 3600)], ofItemAtPath: garden.transcript("old").path)
    }
    try age(59)
    _ = await garden.pass()
    saved = remembered("open", "closed", "old")
    saved.app["open"] = nil
    #expect(try garden.onDisk == saved, "an open one has no transcript before his first message")
    try age(61)
    _ = await garden.pass(after: 30)
    saved = remembered("open", "closed")
    saved.app["open"] = nil
    #expect(try garden.onDisk == saved)
}

@Test(.enabled(if: canForbid)) func nothingIsForgottenWhenAnythingCouldNotBeRead() async throws {
    let all = remembered("a", "b", "gone")
    let garden = try Garden(saved: all)
    garden.set { $0.now = .now }
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    let other = garden.folder.appending(path: "claude/projects/-h")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: garden.transcript("a"), to: other.appending(path: "b.jsonl"))
    func lock(_ url: URL, _ on: Bool) throws { try FileManager.default.setAttributes([.posixPermissions: on ? 0 : 0o700], ofItemAtPath: url.path) }

    garden.set { $0.works = false }
    try garden.open(1, "other")
    _ = await garden.pass()
    #expect(try garden.onDisk == all, "a failed pass")
    try FileManager.default.removeItem(at: garden.folder.appending(path: "claude/sessions/1.json"))
    garden.set { $0.works = true }
    for url in [garden.transcript("a"), other] {
        try lock(url, true)
        #expect(await garden.pass()?.problem == nil)
        #expect(try garden.onDisk == all, "\(url.lastPathComponent)")
        try lock(url, false)
    }
    // Finder puts files between the folders. They hold up nothing.
    try Data().write(to: garden.folder.appending(path: "claude/projects/.DS_Store"))
    _ = await garden.pass()
    #expect(try garden.onDisk == remembered("a", "b"))
}

@Test(.enabled(if: canForbid)) func anOpenSessionThatCannotBeReadIsNotShownAsItWas() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    try garden.write("b", (0, true, "Rake"), (5, false, "Raked"))
    _ = await garden.pass()
    for id in ["a", "b"] {
        try garden.write(id, (9, true, "Yes"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: garden.transcript(id).path)
    }
    #expect(await garden.pass(after: 20)?.problem != nil)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: garden.transcript("a").path)
    // The closed one that still can't be read doesn't hold up the rest.
    #expect(await garden.pass()?.problem == nil)
}

@Test func aDeletedTranscriptLeavesTheString() async throws {
    let garden = try Garden()
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    #expect(await garden.pass()?.threads.count == 1)
    try FileManager.default.removeItem(at: garden.transcript("a"))
    #expect(await garden.pass()?.threads.count == 0)
}

@Test func projectsAppearOnceInOrderUsingTheFirstThreadsNewestFolder() async throws {
    let garden = try Garden()
    let folder = garden.folder.appending(path: "beds/garden")
    try FileManager.default.createDirectory(at: folder.appending(path: ".git"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: folder.appending(path: "app"), withIntermediateDirectories: true)
    try Data("<svg/>".utf8).write(to: folder.appending(path: "app/icon.svg"))
    try garden.write("a", (0, true, "You are session beds-1."))
    try garden.write("b", cwd: folder.path, (60, true, "You are session beds-2."))
    try garden.write("c", (30, true, "Water"))
    try garden.write("d", cwd: "/allotment", (15, true, "Dig"))
    let state = try #require(await garden.pass())
    #expect(state.projects.map(\.name) == ["allotment", "garden"])
    #expect(state.projects.last?.icon != nil)
}

@Test func anIconIsServedFromThePicturesFolder() async throws {
    let garden = try Garden()
    try garden.write("a", (0, true, "Dig"))
    let icon = garden.folder.appending(path: "garden.svg")
    try Data(#"{"garden":{"icon":"\#(icon.path)"}}"#.utf8).write(to: garden.folder.appending(path: "lavish/projects.json"))
    for (text, name) in [("<svg/>", "d4dc56669143034f31aa309635d4113d.svg"), ("<svg>2</svg>", "9d04b70defc593523062f80f06c495ac.svg")] {
        try Data(text.utf8).write(to: icon)
        for _ in 0..<2 {
            let state = try #require(await garden.pass())
            #expect(state.projects.map(\.name) == ["garden"])
            #expect(state.projects.first?.icon == "tracker://p/\(name)")
            #expect(try Data(contentsOf: garden.folder.appending(path: "data/pictures/\(name)")) == Data(text.utf8))
        }
    }
}

@Test func theRingIsOnTheWorkspaceThatBecameActiveLast() async throws {
    let garden = try Garden()
    for (active, expected) in [("ab", "A"), ("a", "A"), ("ab", "B"), ("ab", "B"), ("a", "A"), ("", nil)] {
        garden.set { $0.trees = ["a", "b"].map { OrcaWorktree(id: $0, path: "/\($0)", project: $0.uppercased(), isActive: active.contains($0), statusLines: [:]) } }
        let state = try #require(await garden.pass())
        #expect(state.here == expected)
    }
}

@Test func picturesNothingUsesAreCleanedOut() async throws {
    let garden = try Garden()
    let pictures = garden.folder.appending(path: "data/pictures")
    try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
    try Data().write(to: pictures.appending(path: "old.jpg"))
    _ = await garden.pass()
    #expect(try FileManager.default.contentsOfDirectory(atPath: pictures.path) == [])
}

@Test func aSessionThatComesBackHasItsPictureAgain() async throws {
    let garden = try Garden()
    func hasPicture(_ state: PageState?) throws -> Bool {
        let url = try #require(state?.threads.flatMap(\.sessions).first { $0.id == "a" }?.picture.flatMap(URL.init))
        let file = try #require(servedFile(for: url, web: garden.folder, pictures: garden.folder.appending(path: "data/pictures")))
        return FileManager.default.fileExists(atPath: file.path)
    }

    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    try garden.addPicture(to: "a", width: 400)
    #expect(try hasPicture(await garden.pass()))
    try garden.memory.change { $0.deletedAt["a"] = start.addingTimeInterval(700) }
    #expect(await garden.pass()?.threads.isEmpty == true)
    // A copy is kept for one state longer, so it goes only when another picture comes.
    try garden.write("b", (0, true, "Rake"), (5, false, "Raked"))
    try garden.addPicture(to: "b", width: 500)
    _ = await garden.pass()
    try garden.memory.change { $0.deletedAt = [:] }
    #expect(try hasPicture(await garden.pass()))
}

@Test(.enabled(if: canForbid)) func whatWasReadInAFailedPassShowsInTheNextGoodOne() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.open(2, "b")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    try garden.write("b", (0, true, "Rake"), (5, false, "Raked"))
    _ = await garden.pass()
    // "a" is unreadable in the pass that also reads the new words of "b".
    let old = try Data(contentsOf: garden.transcript("a"))
    try garden.write("a", (9, false, asks))
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: garden.transcript("a").path)
    try garden.write("b", (9, true, "And the leaves"))
    _ = await garden.pass()
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: garden.transcript("a").path)
    try old.write(to: garden.transcript("a"))
    #expect(await garden.lastWords() == ["And the leaves", "Dig"])
}

@Test func aPassThatHangsTurnsTheStringGreyToo() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    let good = try #require(await garden.pass())
    let refresher = garden.refresher
    garden.orca.hang(true)
    let hanging = Task { await refresher.pass(orcaIsRunning: true, orcaIsFront: false) }
    garden.set { $0.now += 7.9 }
    #expect(refresher.current(orcaIsRunning: true) == good)
    garden.set { $0.now += 0.1 }
    #expect(refresher.current(orcaIsRunning: true)?.problem == "Can't read Orca")
    garden.orca.hang(false)
    #expect(await hanging.value == good)
    #expect(refresher.current(orcaIsRunning: true) == good)
}

@Test func anActionCanAskForTheThreadAsItWasShown() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    #expect(garden.refresher.thread(of: "a") == nil)
    _ = await garden.pass()
    _ = await garden.pass()
    #expect(garden.refresher.thread(of: "a")?.sessions.map(\.live?.orca?.paneKey) == ["t:1"])
    #expect(garden.refresher.thread(of: "b") == nil)
}

// MARK: Looking only where something may have changed

private extension Garden {
    /// The last he wrote in every session on the string.
    func lastWords(after seconds: Double = 3) async -> [String]? {
        await pass(after: seconds)?.threads.flatMap { refresher.thread(of: $0.sessions[0].id)?.sessions ?? [] }.compactMap(\.facts.lastHumanText).sorted()
    }
    /// A closed session, and passes until nobody expects it to write any more.
    func settle() async throws {
        set { $0.line = nil }
        try write("a", (0, true, "Dig"), (5, false, "Dug"))
        for _ in 0..<5 { _ = await pass() }
    }
}

@Test func aSessionThatIsClosedIsLookedAtEveryHalfMinute() async throws {
    let garden = try Garden()
    try await garden.settle()
    try garden.write("a", (9, true, "Dig on"))
    #expect(await garden.lastWords() == ["Dig"])
    #expect(await garden.lastWords(after: 20) == ["Dig on"])
}

@Test func afterAFailedPassEverythingIsLookedAt() async throws {
    let garden = try Garden()
    try await garden.settle()
    try garden.write("a", (9, true, "Dig on"))
    garden.set { $0.works = false }
    try garden.open(1, "other")
    _ = await garden.pass()
    garden.set { $0.works = true }
    #expect(await garden.lastWords(after: 1) == ["Dig on"])
}

@Test func aNewSessionShowsInTheNextPass() async throws {
    let garden = try Garden()
    try await garden.settle()
    try garden.write("b", (9, true, "Rake"))
    #expect(await garden.lastWords() == ["Dig", "Rake"])
    // The first one in a project of its own.
    let other = garden.folder.appending(path: "claude/projects/-h")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    #expect(await garden.lastWords() == ["Dig", "Rake"])
    try FileManager.default.copyItem(at: garden.transcript("b"), to: other.appending(path: "c.jsonl"))
    #expect(await garden.lastWords() == ["Dig", "Rake", "Rake"])
    try FileManager.default.removeItem(at: other)
    #expect(await garden.lastWords() == ["Dig", "Rake"])
}

@Test func anOldSessionHeGoesOnWithShowsInTheNextPass() async throws {
    let garden = try Garden()
    garden.set { $0.now = .now }
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-90 * 24 * 3600)], ofItemAtPath: garden.transcript("a").path)
    #expect(await garden.pass()?.threads.isEmpty == true)
    try garden.open(1, "a")
    try garden.write("a", (Date.now.timeIntervalSince(start), true, "Dig on"))
    #expect(await garden.pass()?.threads.flatMap(\.sessions).map(\.id) == ["a"])
}

@Test func theLastWordsOfASessionThatEndsAreRead() async throws {
    let garden = try Garden()
    garden.set { $0.line = nil }
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    _ = await garden.pass()
    try FileManager.default.removeItem(at: garden.folder.appending(path: "claude/sessions/1.json"))
    _ = await garden.pass()
    // Written after its own file was gone.
    try garden.write("a", (9, true, "Dig on"))
    #expect(await garden.lastWords() == ["Dig on"])
}

@Test func anActionCanAskWhereTheTranscriptIs() async throws {
    let garden = try Garden()
    try garden.write("a", (0, true, "Dig"))
    #expect(garden.refresher.transcripts(of: "a") == [])
    _ = await garden.pass()
    #expect(garden.refresher.transcripts(of: "a").map(\.lastPathComponent) == ["a.jsonl"])
    #expect(garden.refresher.transcripts(of: "b") == [])
}

// MARK: After /clear

@Test func aClearedSessionLeavesInTheNextPass() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    #expect(await garden.pass()?.threads.count(where: { $0.state == "needsYou" }) == 1)
    func add(_ text: String) throws { try (((try? Data(contentsOf: garden.transcript("new"))) ?? Data()) + Data((text + "\n").utf8)).write(to: garden.transcript("new")) }
    try garden.open(1, "new")
    try add(#"{"type":"derived-from","v":1,"sessionId":"new","sessions":[{"type":"claude_code_session","id":"a","via":"clear"}]}"#)
    _ = await garden.pass()
    let time = start.addingTimeInterval(604).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    try add(#"{"type":"user","timestamp":"\#(time)","entrypoint":"cli","cwd":"/g","message":{"content":"<command-name>/clear</command-name><command-args></command-args>"}}"#)
    let state = try #require(await garden.pass())
    #expect(state.threads.isEmpty, "the new one shows once he writes in it")
    try garden.write("new", (620, true, "Rake"))
    #expect(await garden.pass()?.threads.flatMap(\.sessions).map(\.id) == ["new"])
    try garden.open(2, "a")
    try garden.write("a", (640, true, "Dig on"))
    #expect(await garden.pass()?.threads.flatMap(\.sessions).map(\.id).sorted() == ["a", "new"])
}

// MARK: App icons

/// Has an icon for Zed and none for any other app.
private final class Icons: Sendable {
    let asked = Mutex(0)
    func of(_ place: OtherApp) -> Data? {
        asked.withLock { $0 += 1 }
        return place.name == "Zed" ? Data("an icon".utf8) : nil
    }
}

private func iconFile(_ state: PageState?, of id: String, in garden: Garden) throws -> URL {
    let url = try #require(state?.threads.flatMap(\.sessions).first { $0.id == id }?.appIcon.flatMap(URL.init))
    return try #require(servedFile(for: url, web: garden.folder, pictures: garden.folder.appending(path: "data/pictures")))
}

@Test func anAppsIconIsMadeOnceAndStays() async throws {
    let icons = Icons(), garden = try Garden(icon: icons.of)
    try garden.open(9, "a")
    try garden.open(10, "b")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    try garden.write("b", (0, true, "Rake"), (5, false, "Raked"))
    _ = await garden.pass()
    try garden.write("a", (9, true, "Deeper"))
    _ = await garden.pass()
    try garden.open(10, "b", status: "busy")
    let state = await garden.pass()
    #expect(icons.asked.withLock { $0 } == 1)
    let file = try iconFile(state, of: "a", in: garden)
    #expect(try iconFile(state, of: "b", in: garden) == file)
    #expect(try Data(contentsOf: file) == Data("an icon".utf8))
    #expect(file.lastPathComponent.wholeMatch(of: #/[A-Za-z0-9-]+\.png/#) != nil)
}

@Test func anOpenSessionInOrcaHasOrcasIcon() async throws {
    let asked = Mutex<[String]>([])
    let garden = try Garden(icon: { place in asked.withLock { $0.append(place.name) }; return Data("orca".utf8) })
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    try garden.write("shut", (0, true, "Rake"), (5, false, "Raked"))
    let state = await garden.pass()
    #expect(try Data(contentsOf: iconFile(state, of: "a", in: garden)) == Data("orca".utf8))
    #expect(state?.threads.flatMap(\.sessions).first { $0.id == "shut" }?.appIcon == nil)
    #expect(asked.withLock { $0 } == ["Orca"])
}

@Test func aMissingIconIsTriedOnlyOncePerChangedPass() async throws {
    let calls = Mutex(0)
    let garden = try Garden(icon: { _ in calls.withLock { $0 += 1 }; return nil })
    try garden.open(9, "a")
    try garden.open(10, "b")
    try garden.write("a", (0, true, "Dig"))
    try garden.write("b", (0, true, "Rake"))
    _ = await garden.pass()
    #expect(calls.withLock { $0 } == 1)
    try garden.open(10, "b", status: "busy")
    _ = await garden.pass()
    #expect(calls.withLock { $0 } == 2)
}

@Test func anAppsIconOutlivesTheCleanUpAndARestart() async throws {
    let icons = Icons(), garden = try Garden(icon: icons.of)
    try garden.open(1, "a")
    try garden.open(9, "b")
    try garden.write("a", (0, true, "Dig"), (5, false, "Dug"))
    try garden.write("b", (0, true, "Rake"), (5, false, "Raked"))
    try garden.addPicture(to: "a", width: 400)
    let file = try iconFile(await garden.pass(), of: "b", in: garden)
    let stray = file.deletingLastPathComponent().appending(path: "old.jpg")
    try Data().write(to: stray)
    try garden.memory.change { $0.deletedAt["a"] = start.addingTimeInterval(700) }
    #expect(await garden.pass()?.threads.flatMap(\.sessions).map(\.id) == ["b"])
    // The clean-up ran.
    #expect(!FileManager.default.fileExists(atPath: stray.path))
    #expect(FileManager.default.fileExists(atPath: file.path))

    let restarted = try Garden(folder: garden.folder, icon: icons.of)
    let again = try iconFile(await restarted.pass(), of: "b", in: restarted)
    #expect(again.lastPathComponent == file.lastPathComponent)
    #expect(FileManager.default.fileExists(atPath: again.path))
}

@Test func withoutAnIconTheAppsNameStillShows() async throws {
    let icons = Icons(), garden = try Garden(icon: icons.of)
    try garden.t3.add("a", used: start)
    try garden.write("a", entrypoint: "t3-code", (0, true, "Dig"))
    for _ in 1...2 {
        let state = try #require(await garden.pass())
        let session = try #require(state.threads.first?.sessions.first)
        #expect(state.problem == nil && session.app == "T3 Code" && session.appIcon == nil)
    }
    // Nothing had changed for the second pass, so macOS wasn't asked again.
    #expect(icons.asked.withLock { $0 } == 1)
}

// MARK: While a delete waits

private func deleting(_ ids: String...) -> UndoToken {
    UndoToken(ids: ids, at: start.addingTimeInterval(600), end: Task { [:] })
}

@Test func aSessionThatWaitsToBeDeletedStaysOffTheString() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "You are session pond-2."), (5, false, asks))
    try garden.write("b", (-60, true, "You are session pond-1."), (-50, false, "Dug"))
    try garden.write("c", (0, true, "Rake"), (5, false, "Raked"))
    let before = try #require(await garden.pass())
    #expect(before.threads.count(where: { $0.state == "needsYou" }) == 1)
    garden.refresher.hide(deleting("a"))
    // At once, and in every pass. Nobody had to read anything for it.
    for state in [garden.refresher.current(orcaIsRunning: true), await garden.pass()] {
        #expect(state?.threads.map(\.state) == ["resting", "resting"])
        #expect(state?.threads.flatMap(\.sessions).map(\.id).sorted() == ["b", "c"])
    }
    #expect(garden.refresher.current(orcaIsRunning: false)?.threads.flatMap(\.sessions).contains { $0.id == "a" } == false)
    // Also when he writes there. At the end of the wait that brings it back.
    try garden.write("a", (700, true, "Wait"))
    #expect(await garden.pass()?.threads.flatMap(\.sessions).contains { $0.id == "a" } == false)
    garden.refresher.bringBack(["a"])
    #expect(garden.refresher.current(orcaIsRunning: true)?.threads.flatMap(\.sessions).contains { $0.id == "a" } == true)
}

@Test func aDeletedSessionNeverFlashesBackBeforeThePassThatKnows() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    _ = await garden.pass()
    garden.refresher.hide(deleting("a"))
    let hidden = try #require(garden.refresher.current(orcaIsRunning: true))
    #expect(hidden.threads.isEmpty)
    #expect(hidden.projects.isEmpty)
    try garden.memory.change { $0.deletedAt["a"] = start.addingTimeInterval(600) }
    #expect(garden.refresher.current(orcaIsRunning: true)?.threads.isEmpty == true)
    garden.set { $0.works = false }
    #expect(await garden.pass()?.threads.isEmpty == true)
    garden.set { $0.works = true }
    #expect(await garden.pass()?.threads.isEmpty == true)
    // From here on the rule for deleted ones holds: it comes back once he writes in it.
    try garden.write("a", (700, true, "Wait"))
    #expect(await garden.pass()?.threads.count == 1)
}

@Test func anUndoAfterTheEndShowsInTheNextPass() async throws {
    let garden = try Garden()
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    _ = await garden.pass()
    garden.refresher.hide(deleting("a"))
    try garden.memory.change { $0.deletedAt["a"] = start.addingTimeInterval(600) }
    _ = await garden.pass()
    try garden.memory.change { $0.deletedAt = [:] }
    #expect(await garden.pass()?.threads.count == 1)
}

// MARK: After an answer

@Test func anAnsweredSessionShowsAsRunningUntilItMovesOn() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    #expect(await garden.pass()?.threads.count(where: { $0.state == "needsYou" }) == 1)
    let answeredAt = garden.orca.desk.withLock { $0.now }
    garden.refresher.answered("a", askID: "a-5")
    let state = try #require(await garden.pass())
    #expect(state.threads.count(where: { $0.state == "needsYou" }) == 0)
    let session = try #require(state.threads.first?.sessions.first)
    #expect(session.state == "running")
    #expect(session.ask == nil)
    #expect(session.since == answeredAt.timeIntervalSince1970)
    // A new reply is shown at once, also one that came so fast that Claude was never seen busy.
    try garden.write("a", (620, true, "Plant it"), (621, false, asks))
    #expect(await garden.pass()?.threads.count(where: { $0.state == "needsYou" }) == 1)
}

@Test func anAnswerThatNothingCameOfDoesNotHideTheQuestionForGood() async throws {
    let garden = try Garden()
    try garden.open(1, "a")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    garden.refresher.answered("a", askID: "a-5")
    #expect(await garden.pass(after: 14)?.threads.count(where: { $0.state == "needsYou" }) == 0)
    #expect(await garden.pass(after: 2)?.threads.count(where: { $0.state == "needsYou" }) == 1)
}

@Test func aMenuAfterAnAnswerShowsAtOnce() async throws {
    let garden = try Garden()
    try garden.open(1, "a", status: "waiting")
    try garden.write("a", (0, true, "Dig"), (5, false, asks))
    garden.refresher.answered("a", askID: "a-5")
    #expect(await garden.pass()?.threads.first?.sessions.first?.atMenu == true)
}
