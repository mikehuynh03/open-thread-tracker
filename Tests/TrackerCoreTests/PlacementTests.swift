import CoreGraphics
import Testing
import TrackerCore

private let main = CGRect(x: 0, y: 0, width: 1920, height: 1080)
private let mainVisible = CGRect(x: 0, y: 0, width: 1920, height: 1050)
private let laptop = CGRect(x: 76, y: -1117, width: 1728, height: 1117)
private let laptopVisible = CGRect(x: 76, y: -1117, width: 1728, height: 1085)

/// With the Dock at the bottom.
private let mainAboveDock = CGRect(x: 0, y: 72, width: 1920, height: 978)

@Test(arguments: [true, false])
func aSideDockKeepsTheTrackerInsideTheUsableScreen(onLeft: Bool) {
    let visible = CGRect(x: onLeft ? 72 : 0, y: 0, width: 1848, height: 1050)
    let page = panelFrame(screen: main, visible: visible, orcaTop: nil, room: nil)
    #expect(page == visible)
    let room = CGRect(x: onLeft ? 0 : main.width - 102, y: 40, width: 102, height: 240)
    let panel = panelFrame(screen: main, visible: visible, orcaTop: main.maxY, room: room)
    #expect(onLeft ? panel.minX == visible.minX : panel.maxX == visible.maxX)
    #expect(panel.maxY == main.maxY - 40 - room.minY)
}

@Test(arguments: [
    (main, mainVisible, main.maxY, 1040),
    (main, mainVisible, mainVisible.maxY, 1010),
    (main, mainAboveDock, main.maxY, 1040),
    (laptop, laptopVisible, -33, -73),
    (main, mainVisible, nil, 1050),
    (main, mainAboveDock, nil, 1050),
    (laptop, laptopVisible, nil, -32),
    (laptop, laptopVisible, 0, -40),
] as [(CGRect, CGRect, CGFloat?, CGFloat)])
func aRoomHangsAnywhereBetweenTheTabsOrMenuBarAndTheDock(screen: CGRect, visible: CGRect, orcaTop: CGFloat?, top: CGFloat) {
    func frame(_ room: CGRect?) -> CGRect { panelFrame(screen: screen, visible: visible, orcaTop: orcaTop, room: room) }
    let page = CGRect(x: screen.minX, y: visible.minY, width: screen.width, height: top - visible.minY)
    #expect(frame(nil) == page)
    for size in [CGSize(width: 1, height: 1), CGSize(width: 431, height: 102)] {
        // The page counts from its top left, y downwards.
        let right = page.width - size.width, bottom = page.height - size.height
        #expect(frame(CGRect(origin: .zero, size: size)) == CGRect(origin: CGPoint(x: screen.minX, y: top - size.height), size: size))
        #expect(frame(CGRect(origin: CGPoint(x: right, y: 0), size: size)) == CGRect(origin: CGPoint(x: screen.maxX - size.width, y: top - size.height), size: size))
        #expect(frame(CGRect(origin: CGPoint(x: 0, y: bottom), size: size)) == CGRect(origin: CGPoint(x: screen.minX, y: visible.minY), size: size))
        #expect(frame(CGRect(origin: CGPoint(x: right, y: bottom), size: size)) == CGRect(origin: CGPoint(x: screen.maxX - size.width, y: visible.minY), size: size))
        #expect(frame(CGRect(origin: CGPoint(x: 100, y: 200), size: size)) == CGRect(origin: CGPoint(x: screen.minX + 100, y: top - 200 - size.height), size: size))
    }
}

@Test(arguments: [
    (CGRect(x: -44, y: 300, width: 200, height: 100), CGRect(x: 0, y: 650, width: 200, height: 100)),
    (CGRect(x: 1800, y: 300, width: 200, height: 100), CGRect(x: 1720, y: 650, width: 200, height: 100)),
    (CGRect(x: 500, y: -20, width: 200, height: 100), CGRect(x: 500, y: 950, width: 200, height: 100)),
    (CGRect(x: 500, y: 1000, width: 200, height: 100), CGRect(x: 500, y: 0, width: 200, height: 100)),
    // From a bigger display, before the page has heard of this one.
    (CGRect(x: 2300, y: 1300, width: 200, height: 100), CGRect(x: 1720, y: 0, width: 200, height: 100)),
    (CGRect(x: -500, y: 300, width: 3000, height: 100), CGRect(x: 0, y: 650, width: 1920, height: 100)),
    (CGRect(x: 0, y: 0, width: 3000, height: 2000), mainVisible),
])
func aRoomThatLeavesThePageIsMovedBackIn(room: CGRect, frame: CGRect) {
    #expect(panelFrame(screen: main, visible: mainVisible, orcaTop: nil, room: room) == frame)
}

@Test(arguments: [
    (CGRect(x: 14.5, y: 500.5, width: 100, height: 90), CGRect(x: 14, y: 459, width: 101, height: 91)),
    (CGRect(x: 1819.7, y: 0, width: 100.3, height: 90.2), CGRect(x: 1819, y: 959, width: 101, height: 91)),
    (CGRect(x: 0, y: 959.8, width: 100.3, height: 90.2), CGRect(x: 0, y: 0, width: 101, height: 91)),
    (CGRect(x: -3.3, y: -7.7, width: 100.3, height: 90.2), CGRect(x: 0, y: 959, width: 101, height: 91)),
    (CGRect(x: 1900.7, y: 1049.9, width: 100.3, height: 90.2), CGRect(x: 1819, y: 0, width: 101, height: 91)),
    (CGRect(x: 0.4, y: 0.4, width: 1919.9, height: 1049.9), mainVisible),
    (CGRect(x: -0.5, y: -0.5, width: 1921.5, height: 1051.5), mainVisible),
])
func aRoomWithFractionsGetsWholePointsAroundIt(room: CGRect, frame: CGRect) {
    #expect(panelFrame(screen: main, visible: mainVisible, orcaTop: nil, room: room) == frame)
}

@Test(arguments: [(main, mainVisible), (laptop, laptopVisible)])
func noFractionTakesARoomOverTheEdgeOfThePage(screen: CGRect, visible: CGRect) {
    let outside = (1...3000).map { CGFloat($0) / 10 }.filter { size in
        [CGPoint(x: -1, y: -1), CGPoint(x: 5000, y: 5000)].contains { corner in
            let room = CGRect(origin: corner, size: CGSize(width: size, height: size))
            return !visible.contains(panelFrame(screen: screen, visible: visible, orcaTop: nil, room: room))
        }
    }
    #expect(outside.isEmpty)
}

@Test func noOrcaWindowMeansTheMainScreen() {
    #expect(screenIndex(orcaWindow: nil, screens: [main, laptop]) == 0)
}

@Test func windowOnNoKnownScreenMeansTheMainScreen() {
    let gone = CGRect(x: 5000, y: 5000, width: 800, height: 600)
    #expect(screenIndex(orcaWindow: gone, screens: [main, laptop]) == 0)
}

@Test func windowOnTheSecondScreenPicksIt() {
    let window = CGRect(x: 200, y: -900, width: 1000, height: 700)
    #expect(screenIndex(orcaWindow: window, screens: [main, laptop]) == 1)
}

@Test func windowAcrossTwoScreensPicksTheOneHoldingMostOfIt() {
    let mostlyLaptop = CGRect(x: 200, y: -600, width: 1000, height: 800)
    #expect(screenIndex(orcaWindow: mostlyLaptop, screens: [main, laptop]) == 1)
    let mostlyMain = CGRect(x: 200, y: -200, width: 1000, height: 800)
    #expect(screenIndex(orcaWindow: mostlyMain, screens: [main, laptop]) == 0)
}
