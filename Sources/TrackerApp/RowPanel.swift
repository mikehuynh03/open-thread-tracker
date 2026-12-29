import AppKit
import TrackerCore

/// Hangs the row where he put it, on whichever screen Orca is on.
final class RowPanel: NSPanel {
    var onTuck: (Bool) -> Void = { _ in }
    var onPlace: (Place?) -> Void = { _ in }
    /// `action` is the page's number for what he did. `actionEnded` gives it back.
    var onOpen: (_ sessionID: String, _ withPage: Bool, _ reopen: Bool, _ action: Int) -> Void = { _, _, _, _ in }
    var onAnswer: (_ sessionID: String, _ askID: String, _ text: String, _ action: Int) -> Void = { _, _, _, _ in }
    /// `asked` are the ones still doing something that he agreed to stop.
    var onDelete: (_ sessionIDs: [String], _ asked: Set<String>, _ mayClose: Set<String>, _ action: Int) -> Void = { _, _, _, _ in }
    /// `action` is the number of the delete.
    var onUndo: (_ action: Int) -> Void = { _ in }
    private let page: Page
    private let deleteMenu = NSMenu()
    private let orcaSpace = OrcaSpace()
    private var hot: [CGRect] = []
    private static let initialRoom = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var room: CGRect? = initialRoom
    private var typing = false
    private var tucked = false
    private var pointerInside = false
    /// From a press in the panel until the button comes up. He may be pulling the shape.
    private var isPressed = false
    private var keyboardIsDue = false
    private var placedOn = Placement(screen: .zero, visible: .zero, orcaTop: nil)

    private struct Placement: Equatable {
        var screen: CGRect
        var visible: CGRect
        var orcaTop: CGFloat?
    }

    override var canBecomeKey: Bool { typing }
    override var canBecomeMain: Bool { false }

    /// He clicked into another window, so the keyboard is no longer the row's.
    override func resignKey() {
        super.resignKey()
        guard typing else { return }
        typing = false
        page.stopTyping()
    }

    init(pictures: URL) {
        page = Page(pictures: pictures)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        animationBehavior = .none

        deleteMenu.autoenablesItems = false
        deleteMenu.addItem(withTitle: "", action: nil, keyEquivalent: "")

        let content = NSView()
        content.addSubview(page.view)
        content.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: content))
        contentView = content
        page.onMessage = { [weak self] in self?.receive($0) }
        page.onCrash = { [weak self] in
            // The next page knows nothing of this press.
            self?.isPressed = false
            self?.receive(.typing(false))
            self?.receive(.hot([]))
            self?.receive(.room(Self.initialRoom))
        }
    }

    func start() {
        followOrca()
        page.load()
        orderFrontRegardless()

        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followOrca() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.followOrca() }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.pointerMoved() }
        NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.pointerMoved()
            return event
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.followButton(event)
            return event
        }
    }

    func show(_ state: PageState) { page.show(state) }

    func hold(_ on: Bool) { page.hold(on) }

    func actionEnded(_ action: Int, message: String?) { page.actionEnded(action, message: message) }

    func deleteEnded(_ action: Int, notes: [String: String]) { page.deleteEnded(action, notes: notes) }

    func tuck(_ on: Bool) {
        tucked = on
        page.tuck(on)
    }

    func hang(at place: Place?) { page.hang(at: place) }

    var isOrcaInSight: Bool { currentOrcaWindow(mainHeight: NSScreen.screens.first?.frame.height ?? 0)?.isOnScreen ?? false }

    /// Within 2 seconds.
    func orcaComesInSight() async -> Bool {
        for _ in 0..<40 {
            if isOrcaInSight { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return isOrcaInSight
    }

    func showOrcaSpace() async {
        guard !isOrcaInSight else { return }
        await orcaSpace.show(comesInSight: orcaComesInSight)
    }

    func followOrca() {
        endLostPress()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let orca = currentOrcaWindow(mainHeight: screens[0].frame.height)
        orcaSpace.follow(orca)
        let screen = screens[screenIndex(orcaWindow: orca?.frame, screens: screens.map(\.frame))]
        let placement = Placement(
            screen: screen.frame,
            visible: screen.visibleFrame,
            orcaTop: tabTop(of: orca, on: screen.frame)
        )
        // In mid-pull the page keeps its size and its place, and gets the new ones soon after.
        guard placement != placedOn, !isPressed else { return }
        placedOn = placement
        place()
    }

    private func frame(room: CGRect?) -> CGRect {
        panelFrame(screen: placedOn.screen, visible: placedOn.visible, orcaTop: placedOn.orcaTop, room: room)
    }

    private func place() {
        let panel = frame(room: room)
        let open = frame(room: nil)
        setFrame(panel, display: true)
        // The page always has its open size and keeps its place on the screen, so it never jumps
        // or lays itself out again when the panel around it changes size.
        page.view.frame = CGRect(x: open.minX - panel.minX, y: open.minY - panel.minY, width: open.width, height: open.height)
    }

    private func receive(_ message: PageMessage) {
        switch message {
        case .room(let room):
            self.room = room
            place()
        case .hot(let rects):
            hot = rects
            letClicksThroughOutsideHot(at: pointOnPage(NSEvent.mouseLocation))
        case .typing(let on):
            typing = on
            if on {
                makeKey()
                makeFirstResponder(page.view)
            } else {
                letGoOfKeyboard()
            }
        case .tuck(let on):
            onTuck(on)
        case .place(let place):
            onPlace(place)
        case .open(let id, let withPage, let reopen, let action):
            onOpen(id, withPage, reopen, action)
        case .answer(let id, let ask, let text, let action):
            onAnswer(id, ask, text, action)
        case .delete(let ids, let asked, let mayClose, let action):
            onDelete(ids, asked, mayClose, action)
        case .undo(let action):
            onUndo(action)
        case .menu(let name?):
            showMenu(of: name)
        case .menu(nil):
            deleteMenu.cancelTracking()
        }
    }

    private func showMenu(of name: String) {
        deleteMenu.items[0].title = "Remove “\(name)”"
        // `popUp` returns only once the menu has closed, so WebKit gets to end its message first.
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let isChosen = self.deleteMenu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                self.page.menuEnded(isChosen: isChosen)
                // He moved while only the menu heard of it.
                self.pointerMoved()
            }
        }
    }

    /// Only a window leaving the screen hands the keyboard back to the app he was in. This is needed even when
    /// the keyboard is already gone: AppKit remembers its last key window and would revive it at the next click.
    private func letGoOfKeyboard() {
        // A pull could end when the window it began in leaves the screen, so `release` comes back to this.
        keyboardIsDue = isPressed
        guard !isPressed else { return }
        orderOut(nil)
        orderFrontRegardless()
    }

    private func pointOnPage(_ mouse: CGPoint) -> CGPoint {
        let open = frame(room: nil)
        return CGPoint(x: mouse.x - open.minX, y: open.maxY - mouse.y)
    }

    private func letClicksThroughOutsideHot(at point: CGPoint) {
        // The pointer can be faster than the shape he pulls.
        let ignore = !isPressed && !hot.contains { $0.contains(point) }
        if ignoresMouseEvents != ignore { ignoresMouseEvents = ignore }
        // A button may have appeared under a stationary pointer.
        if !ignore { pointerInside = true }
    }

    private func followButton(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: isPressed = event.window === self
        case .leftMouseDragged where isPressed:
            // Where it happened. While the app was busy he may have moved on, and a click would count as a pull.
            page.drag(to: pointOnPage(event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation))
        case .leftMouseUp where isPressed: release()
        default: break
        }
    }

    private func release() {
        isPressed = false
        page.drop()
        // The window gets its mouse-up before it lets clicks through or leaves the screen.
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.letClicksThroughOutsideHot(at: self.pointOnPage(NSEvent.mouseLocation))
                if self.keyboardIsDue, !self.typing { self.letGoOfKeyboard() }
            }
        }
    }

    /// The button can come up where the app doesn't hear of it, as over the right-click menu.
    private func endLostPress() {
        if isPressed, NSEvent.pressedMouseButtons & 1 == 0 { release() }
    }

    private func pointerMoved() {
        endLostPress()
        guard !isPressed else { return }
        let mouse = NSEvent.mouseLocation
        // Unlike CGRect.contains, this counts the screen's top edge as inside.
        let inside = NSMouseInRect(mouse, frame, false)
        guard inside || pointerInside else { return }
        let point = pointOnPage(mouse)
        letClicksThroughOutsideHot(at: point)
        pointerInside = inside
        guard !tucked else { return }
        if inside { page.pointer(at: point) }
        else { page.pointerLeft() }
    }
}

private func currentOrcaWindow(mainHeight: CGFloat) -> OrcaWindow? {
    // Lets a check place the row as if Orca were elsewhere: "x,y,width,height" from the main display's top left.
    if let fake = ProcessInfo.processInfo.environment["TRACKER_ORCA_WINDOW"] {
        let numbers = fake.split(separator: ",").compactMap { Double($0) }
        if numbers.count == 4 {
            let frame = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
            return OrcaWindow(frame: fromTopLeft(frame, mainHeight: mainHeight), isOnScreen: true)
        }
    }
    // Only owners and bounds are read from this, so macOS doesn't ask for screen recording permission.
    let windows = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return findOrcaWindow(in: windows, mainHeight: mainHeight)
}
