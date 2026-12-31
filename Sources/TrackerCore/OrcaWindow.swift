#if os(macOS)
import CoreGraphics
import Foundation

public struct OrcaWindow: Equatable {
    /// In AppKit's coordinates, where y grows upwards.
    public let frame: CGRect
    public let isOnScreen: Bool

    public init(frame: CGRect, isOnScreen: Bool) {
        self.frame = frame
        self.isOnScreen = isOnScreen
    }
}

/// macOS lists windows from the main display's top left corner; AppKit counts from its bottom left.
public func fromTopLeft(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
    CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
}

/// Orca's biggest window, from what `CGWindowListCopyWindowInfo` returns. One on screen beats one on another Space.
public func findOrcaWindow(in windows: [[String: Any]], mainHeight: CGFloat) -> OrcaWindow? {
    let orca = windows.compactMap { window -> OrcaWindow? in
        guard window[kCGWindowOwnerName as String] as? String == "Orca",
              window[kCGWindowLayer as String] as? Int == 0,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds)
        else { return nil }
        let isOnScreen = window[kCGWindowIsOnscreen as String] as? Bool ?? false
        return OrcaWindow(frame: fromTopLeft(frame, mainHeight: mainHeight), isOnScreen: isOnScreen)
    }
    func area(_ window: OrcaWindow) -> CGFloat { window.frame.width * window.frame.height }
    return orca.filter(\.isOnScreen).max { area($0) < area($1) } ?? orca.max { area($0) < area($1) }
}

/// Whether Orca runs. macOS can miss an app for a moment, while others are registered. So an Orca seen before is gone only once its process is.
public struct OrcaProcess {
    private var pid: pid_t?

    public init() {}

    public mutating func isRunning(find: () -> pid_t?) -> Bool {
        if let pid, kill(pid, 0) == 0 { return true }
        pid = find()
        return pid != nil
    }
}

/// The upper edge of Orca's tabs, while they are at the top of the screen: full screen, also under a notch, or zoomed.
public func tabTop(of window: OrcaWindow?, on screen: CGRect) -> CGFloat? {
    guard let window, window.isOnScreen, window.frame.intersects(screen), 0...60 ~= screen.maxY - window.frame.maxY else { return nil }
    return window.frame.maxY
}
#endif
