#if os(macOS)
import CoreGraphics
import Foundation
import Testing
import TrackerCore

private let main = CGRect(x: 0, y: 0, width: 1920, height: 1080)
private let laptop = CGRect(x: 76, y: -1117, width: 1728, height: 1117)

/// One entry as macOS lists it, measured from the main display's top left corner.
private func listed(_ frame: CGRect, owner: String = "Orca", layer: Int = 0, onScreen: Bool = true) -> [String: Any] {
    var window: [String: Any] = [
        kCGWindowOwnerName as String: owner,
        kCGWindowLayer as String: layer,
        kCGWindowBounds as String: frame.dictionaryRepresentation,
    ]
    if onScreen { window[kCGWindowIsOnscreen as String] = true }
    return window
}

@Test func topLeftFlipKeepsAWindowInItsPlace() {
    #expect(fromTopLeft(main, mainHeight: 1080) == main)
    let belowMenuBar = CGRect(x: 100, y: 30, width: 800, height: 600)
    #expect(fromTopLeft(belowMenuBar, mainHeight: 1080) == CGRect(x: 100, y: 450, width: 800, height: 600))
    let onLaptop = CGRect(x: 76, y: 1080, width: 1728, height: 1117)
    #expect(fromTopLeft(onLaptop, mainHeight: 1080) == laptop)
}

@Test func picksOrcasBiggestWindowOnScreen() {
    let window = findOrcaWindow(in: [
        listed(CGRect(x: 0, y: -32, width: 1920, height: 32)),
        listed(CGRect(x: 200, y: 100, width: 1000, height: 700)),
        listed(CGRect(x: 0, y: 0, width: 1920, height: 1080), onScreen: false),
    ], mainHeight: 1080)
    #expect(window == OrcaWindow(frame: CGRect(x: 200, y: 280, width: 1000, height: 700), isOnScreen: true))
}

@Test func fallsBackToAnOrcaWindowOnAnotherSpace() {
    let window = findOrcaWindow(in: [
        listed(CGRect(x: 0, y: 0, width: 1920, height: 30), onScreen: false),
        listed(CGRect(x: 0, y: 0, width: 1920, height: 1080), onScreen: false),
    ], mainHeight: 1080)
    #expect(window == OrcaWindow(frame: main, isOnScreen: false))
}

@Test func ignoresOtherAppsAndFloatingWindows() {
    #expect(findOrcaWindow(in: [
        listed(main, owner: "Dia"),
        listed(CGRect(x: 301, y: 914, width: 64, height: 64), layer: 3),
    ], mainHeight: 1080) == nil)
}

@Test func orcasTopCountsOnlyWhileItsTabsAreAtTheTopOfTheScreen() {
    func top(_ frame: CGRect, isOnScreen: Bool = true, on screen: CGRect = main) -> CGFloat? { tabTop(of: OrcaWindow(frame: frame, isOnScreen: isOnScreen), on: screen) }
    #expect(top(main) == 1080)
    #expect(top(CGRect(x: 0, y: 0, width: 1920, height: 1050)) == 1050, "zoomed, under the menu bar")
    #expect(top(CGRect(x: 76, y: -1117, width: 1728, height: 1084), on: laptop) == -33, "full screen, under the notch")
    #expect(top(main, isOnScreen: false) == nil, "on another Space")
    #expect(top(CGRect(x: 200, y: 100, width: 1200, height: 700)) == nil, "a window further down")
    #expect(top(main, on: laptop) == nil)
    #expect(tabTop(of: nil, on: main) == nil)
}

@Test func anOrcaThatMacOSForgetsForAMomentStillRuns() throws {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/cat")
    process.standardInput = Pipe()
    try process.run()
    var orca = OrcaProcess()
    let alive = [nil, process.processIdentifier, nil].map { found in orca.isRunning { found } }
    #expect(alive == [false, true, true])
    process.terminate()
    process.waitUntilExit()
    let isRunning = orca.isRunning { nil }
    #expect(!isRunning)
}

@Test func anOrcaThatRunsIsNotLookedForAgain() throws {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/cat")
    process.standardInput = Pipe()
    try process.run()
    defer { if process.isRunning { process.terminate() } }
    var orca = OrcaProcess()
    var searches = 0
    func find() -> pid_t? {
        searches += 1
        return process.isRunning ? process.processIdentifier : nil
    }
    for _ in 0..<3 {
        let running = orca.isRunning(find: find)
        #expect(running)
    }
    #expect(searches == 1)
    process.terminate()
    process.waitUntilExit()
    let running = orca.isRunning(find: find)
    #expect(!running)
    #expect(searches == 2)
}
#endif
