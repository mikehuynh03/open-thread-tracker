import CoreGraphics

/// Orca's tabs, with the line under them. They and the menu bar, which macOS drops over them, stay free.
private let tabsHeight: CGFloat = 40

/// The page reaches from under the tabs or the menu bar down to the Dock. `room` is the part of it to show, from its top left with y
/// downwards, or nil for all of it. The other rectangles are in AppKit's coordinates, where y grows upwards.
public func panelFrame(screen: CGRect, visible: CGRect, orcaTop: CGFloat?, room: CGRect?) -> CGRect {
    let top = orcaTop.map { $0 - tabsHeight } ?? visible.maxY
    // The Dock can occupy either side as well as the bottom.
    let page = CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: top - visible.minY)
    guard let room else { return page }
    let width = min(room.width, page.width), height = min(room.height, page.height)
    // Moved back in, not cut off: on a smaller display nothing of it might be left.
    let x = min(max(room.minX, 0), page.width - width), y = min(max(room.minY, 0), page.height - height)
    // AppKit rounds a window's frame, and the page in it would shift by the difference. At an edge the sum can be over by a hair.
    return CGRect(x: page.minX + x, y: page.maxY - y - height, width: width, height: height).integral.intersection(page)
}

/// Index 0 is the main display, which is also the answer when Orca can't be placed.
public func screenIndex(orcaWindow: CGRect?, screens: [CGRect]) -> Int {
    guard let orcaWindow else { return 0 }
    let shared = screens.map { screen in
        let overlap = screen.intersection(orcaWindow)
        return overlap.isNull ? 0 : overlap.width * overlap.height
    }
    guard let most = shared.max(), most > 0 else { return 0 }
    return shared.firstIndex(of: most) ?? 0
}
