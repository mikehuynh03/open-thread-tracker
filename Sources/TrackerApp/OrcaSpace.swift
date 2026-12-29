import AppKit
import TrackerCore

/// The way to Orca's Space. When he has turned off that macOS switches Spaces with the app, a raised Orca is active
/// but stays out of sight. An app's own window still brings its Space along, so one that nobody sees waits beside Orca.
@MainActor
final class OrcaSpace {
    private final class Anchor: NSPanel {
        var isUsed = false
        override var canBecomeKey: Bool { isUsed }
        override var canBecomeMain: Bool { false }
    }
    private var anchor: Anchor?
    private var awaySince: Date?
    private var isJumping = false

    /// A new window lands on the Space he is on, so this waits until that is Orca's.
    func follow(_ orca: OrcaWindow?) {
        guard !isJumping else { return }
        guard let orca, orca.isOnScreen else { return awaySince = nil }
        if let anchor, !anchor.isUsed {
            if anchor.isOnActiveSpace, orca.frame.contains(anchor.frame) { return awaySince = nil }
            // While he slides away, Orca can still be in sight. A new one would go along with him then.
            guard let awaySince else { return awaySince = .now }
            guard Date.now.timeIntervalSince(awaySince) > 1.5 else { return }
        }
        awaySince = nil
        // A used one goes at once: AppKit remembers its last key window and would revive it at the next click.
        anchor?.orderOut(nil)
        let spot = CGRect(x: orca.frame.midX, y: orca.frame.midY, width: 1, height: 1)
        let new = Anchor(contentRect: spot, styleMask: .borderless, backing: .buffered, defer: false)
        new.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        new.alphaValue = 0.01
        new.hidesOnDeactivate = false
        new.ignoresMouseEvents = true
        new.animationBehavior = .none
        new.orderFrontRegardless()
        anchor = new
    }

    /// Returns once Orca comes in sight, or is not going to. Before that, raising Orca would stop the slide.
    func show(comesInSight: () async -> Bool) async {
        guard let anchor, !anchor.isOnActiveSpace else { return }
        isJumping = true
        defer { isJumping = false }
        anchor.isUsed = true
        NSApp.activate(ignoringOtherApps: true)
        anchor.makeKeyAndOrderFront(nil)
        if await comesInSight() { return }
        // Orca has moved to another Space since. `follow` puts a new one beside it once he is there.
        anchor.orderOut(nil)
        self.anchor = nil
    }
}
