#if os(macOS)
import CoreGraphics
import Foundation
import Testing
import TrackerCore

private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)

private func listed(_ number: Int, _ frame: CGRect = screen, pid: Int32 = 7, layer: Int = 0, alpha: Double = 1, onScreen: Bool = false) -> [String: Any] {
    var window: [String: Any] = [
        kCGWindowNumber as String: number,
        kCGWindowOwnerPID as String: Int(pid),
        kCGWindowLayer as String: layer,
        kCGWindowAlpha as String: alpha,
        kCGWindowBounds as String: frame.dictionaryRepresentation,
    ]
    if onScreen { window[kCGWindowIsOnscreen as String] = true }
    return window
}

private func away(_ windows: [[String: Any]], spaces: [Int: [UInt64]], onShow: Set<UInt64> = [], biggest: Bool = false) -> AwayWindow? {
    findAwayWindow(in: windows, of: 7, mainHeight: 1080, orBiggest: biggest, onShow: onShow) { spaces[$0] ?? [] }
}

@Test func findsTheSpaceOfAnAppThatWasNeverVisited() {
    // As macOS lists a full screen Orca, with the bars and helpers it keeps on no Space or out of sight.
    let window = away([
        listed(1, CGRect(x: 0, y: 0, width: 1920, height: 30)),
        listed(2, CGRect(x: 0, y: 580, width: 500, height: 500)),
        listed(3, CGRect(x: 0, y: -32, width: 1920, height: 32), alpha: 0),
        listed(4, CGRect(x: 100, y: 30, width: 800, height: 600)),
        listed(5, layer: 103),
        listed(6, pid: 8, onScreen: true),
    ], spaces: [3: [9], 4: [2422], 5: [9], 6: [5]])
    #expect(window == AwayWindow(number: 4, frame: CGRect(x: 100, y: 450, width: 800, height: 600), space: 2422))
}

@Test func staysWhenTheAppIsInSight() {
    #expect(away([listed(1, onScreen: true), listed(2)], spaces: [1: [5], 2: [2422]]) == nil)
    #expect(away([listed(1, CGRect(x: 0, y: 0, width: 60, height: 20), onScreen: true), listed(2)], spaces: [1: [5], 2: [2422]])?.number == 2, "a small helper isn't the app")
}

@Test func doesNotGuessBetweenTwoSpaces() {
    let small = CGRect(x: 0, y: 0, width: 800, height: 600)
    let windows = [listed(1, small), listed(2)]
    #expect(away(windows, spaces: [1: [5], 2: [7]]) == nil)
    #expect(away(windows, spaces: [1: [7], 2: [7]])?.number == 2, "both on one Space")
    #expect(away(windows, spaces: [1: [5], 2: [7]], biggest: true)?.number == 2, "Orca's sessions are in its main window")
}

@Test func aMinimizedWindowWhereHeIsDoesNotHideTheOneElsewhere() {
    let small = CGRect(x: 0, y: 0, width: 800, height: 600)
    #expect(away([listed(1), listed(2, small)], spaces: [1: [5], 2: [7]], onShow: [5, 3])?.number == 2)
    #expect(away([listed(1), listed(2, small)], spaces: [1: [5], 2: [7]], onShow: [5, 3], biggest: true)?.number == 2)
    #expect(away([listed(1)], spaces: [1: [5]], onShow: [5]) == nil, "there is nowhere to go")
}

@Test func aWindowOnNoSpaceOrOnAllLeadsNowhere() {
    #expect(away([listed(1), listed(2)], spaces: [2: [5, 7]]) == nil)
    #expect(away([], spaces: [:]) == nil)
}

@Test func tellsAnAppOutOfSightFromOneWithoutWindows() {
    #expect(isInSight(7, in: [listed(1, onScreen: true), listed(2)]) == true)
    #expect(isInSight(7, in: [listed(1), listed(2, pid: 8, onScreen: true)]) == false)
    #expect(isInSight(7, in: [listed(1, CGRect(x: 0, y: 0, width: 60, height: 20), onScreen: true)]) == nil, "only a helper")
}
#endif
