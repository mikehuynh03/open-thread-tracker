#if os(macOS)
import CoreGraphics
import Foundation

/// A window he can't see, because it is on a Space that isn't on show.
public struct AwayWindow: Equatable, Sendable {
    public let number: Int
    /// In AppKit's coordinates, where y grows upwards.
    public let frame: CGRect
    public let space: UInt64

    public init(number: Int, frame: CGRect, space: UInt64) {
        self.number = number
        self.frame = frame
        self.space = space
    }
}

/// Where to go to see this app, from what `CGWindowListCopyWindowInfo` returns. Nil when one of its windows is in sight.
/// With windows on several Spaces nobody can say which is meant, so it is nil then too, or the biggest with `orBiggest`.
/// `onShow` are the Spaces he sees now. A window there that isn't on screen is minimized or never shown, and there is nowhere to go for it.
public func findAwayWindow(in windows: [[String: Any]], of pid: pid_t, mainHeight: CGFloat, orBiggest: Bool = false, onShow: Set<UInt64>, spaces: (Int) -> [UInt64]) -> AwayWindow? {
    let real = realWindows(of: pid, in: windows)
    guard !real.contains(where: \.isOnScreen) else { return nil }
    let away = real.compactMap { window -> AwayWindow? in
        let on = spaces(window.number)
        return on.count == 1 && !onShow.contains(on[0]) ? AwayWindow(number: window.number, frame: fromTopLeft(window.frame, mainHeight: mainHeight), space: on[0]) : nil
    }
    guard orBiggest || Set(away.map(\.space)).count == 1 else { return nil }
    return away.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
}

/// Whether he can see a window of this app. Nil when it has none.
public func isInSight(_ pid: pid_t, in windows: [[String: Any]]) -> Bool? {
    let real = realWindows(of: pid, in: windows)
    return real.isEmpty ? nil : real.contains(where: \.isOnScreen)
}

/// Without the bars, helpers and windows never shown that apps also list.
private func realWindows(of pid: pid_t, in windows: [[String: Any]]) -> [(number: Int, frame: CGRect, isOnScreen: Bool)] {
    windows.compactMap { window in
        guard window[kCGWindowOwnerPID as String] as? Int == Int(pid),
              window[kCGWindowLayer as String] as? Int == 0,
              window[kCGWindowAlpha as String] as? Double ?? 1 > 0,
              let number = window[kCGWindowNumber as String] as? Int,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), frame.width >= 200, frame.height >= 200
        else { return nil }
        return (number, frame, window[kCGWindowIsOnscreen as String] as? Bool ?? false)
    }
}
#endif
