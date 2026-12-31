import AppKit
import os
import TrackerCore

private let log = Logger(subsystem: "io.github.mikehuynh03.open-thread-tracker", category: "jump")

/// The way to an app on another Space. When he has turned off that macOS switches Spaces with the app, a raised app is
/// active but stays out of sight. An app's own window still brings its Space along, so one that nobody sees is put there first.
@MainActor
final class SpaceJump {
    private final class Anchor: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    private let spaces = WindowSpaces()

    /// Runs `open` once the app's Space is on show, or right away when there is nowhere to go. Before that, raising the app would stop the slide.
    /// Throws when the app was out of sight and stays there. Orca has all its sessions in its biggest window, and always has to come up.
    func bring(_ app: URL?, isOrca: Bool = false, open: @Sendable () async throws -> Void) async throws {
        guard let app, let pid = processOf(app) else { return try await open() }
        let wasInSight = isInSight(pid, in: listedWindows())
        let (anchor, isLost) = await jump(to: pid, orBiggest: isOrca)
        // Not before the app has the keyboard. And it can't stay: AppKit remembers its last key window and would revive it at the next click.
        defer { anchor?.orderOut(nil) }
        try await open()
        // An app without a window can take its time to make one, and it comes to him.
        guard wasInSight == false || isOrca && wasInSight == nil else { return }
        guard await !comesTrue(within: 2, { isInSight(pid, in: listedWindows()) == true }) else { return }
        let name = app.deletingPathExtension().lastPathComponent
        log.error("\(name, privacy: .public) stays out of sight, the jump is \(isLost ? "lost" : "there", privacy: .public)")
        throw isLost ? ActionError.jumpLost(name) : .outOfSight(name)
    }

    private func processOf(_ app: URL) -> pid_t? {
        let path = app.resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.first { $0.activationPolicy == .regular && $0.bundleURL?.resolvingSymlinksInPath().path == path }?.processIdentifier
    }

    /// `isLost` when macOS doesn't let the unseen window go to that Space.
    private func jump(to pid: pid_t, orBiggest: Bool) async -> (anchor: NSPanel?, isLost: Bool) {
        guard let spaces else { return (nil, true) }
        guard let away = findAwayWindow(in: listedWindows(), of: pid, mainHeight: NSScreen.screens.first?.frame.height ?? 0, orBiggest: orBiggest, onShow: spaces.onShow, spaces: spaces.of) else { return (nil, false) }
        let spot = CGRect(x: away.frame.midX, y: away.frame.midY, width: 1, height: 1)
        let anchor = Anchor(contentRect: spot, styleMask: .borderless, backing: .buffered, defer: false)
        anchor.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        anchor.alphaValue = 0.01
        anchor.hidesOnDeactivate = false
        anchor.ignoresMouseEvents = true
        anchor.animationBehavior = .none
        anchor.orderFrontRegardless()
        spaces.move(anchor.windowNumber, to: away.space)
        guard await comesTrue(within: 0.5, { spaces.of(anchor.windowNumber) == [away.space] }) else { return (anchor, true) }
        // On the Space he is on, it would take the keyboard and lead nowhere.
        guard await comesTrue(within: 0.5, { !anchor.isOnActiveSpace }) else { return (anchor, false) }
        NSApp.activate(ignoringOtherApps: true)
        anchor.makeKeyAndOrderFront(nil)
        _ = await comesTrue(within: 2) { listedWindows().contains { $0[kCGWindowNumber as String] as? Int == away.number && $0[kCGWindowIsOnscreen as String] as? Bool == true } }
        return (anchor, false)
    }
}

@MainActor
func comesTrue(within seconds: Double, _ check: () -> Bool) async -> Bool {
    for _ in 0..<Int(seconds / 0.05) {
        if check() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return check()
}

/// Only owners, places and numbers are read from this, so macOS doesn't ask for screen recording permission.
func listedWindows() -> [[String: Any]] {
    CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
}

/// macOS has no public way to say which Space a window is on, or to put one's own window on another.
/// Looked up while running, so a macOS without these only loses the jump.
private struct WindowSpaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Copy = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias Move = @convention(c) (Int32, CFArray, UInt64) -> Void
    private let connection: Int32
    private let copy: Copy
    private let displays: Displays
    private let move: Move

    init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(library, "SLSMainConnectionID"),
              let copy = dlsym(library, "SLSCopySpacesForWindows"),
              let displays = dlsym(library, "SLSCopyManagedDisplaySpaces"),
              let move = dlsym(library, "SLSMoveWindowsToManagedSpace") else { return nil }
        self.connection = unsafeBitCast(connection, to: Connection.self)()
        self.copy = unsafeBitCast(copy, to: Copy.self)
        self.displays = unsafeBitCast(displays, to: Displays.self)
        self.move = unsafeBitCast(move, to: Move.self)
    }

    /// One for each display.
    var onShow: Set<UInt64> {
        let all = displays(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
        return Set(all.compactMap { ($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? UInt64 })
    }

    func of(_ window: Int) -> [UInt64] {
        // 7 asks for every kind of Space, full screen ones too.
        copy(connection, 7, [window] as CFArray)?.takeRetainedValue() as? [UInt64] ?? []
    }

    func move(_ window: Int, to space: UInt64) { move(connection, [window] as CFArray, space) }
}
