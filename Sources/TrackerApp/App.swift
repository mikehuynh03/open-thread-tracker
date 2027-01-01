import AppKit
import os
import ServiceManagement
import Synchronization
import TrackerCore

private let log = Logger(subsystem: "io.github.mikehuynh03.open-thread-tracker", category: "popup")

@main
@MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    // NSApplication keeps only a weak reference to its delegate.
    private static let shared = App()
    private static let orca = "com.stablyai.orca"
    private static let claude = URL.homeDirectory.appending(path: ".claude")
    private static let data = URL.applicationSupportDirectory.appending(path: "open-thread-tracker")
    /// For checks and recordings: a file with a `PageState`, and its pictures in `pictures` next to it. No real session is read then.
    private static let fixture = ProcessInfo.processInfo.environment["TRACKER_FIXTURE"].map { URL(filePath: $0) }

    /// macOS would start whichever copy asks, so only this one may.
    private static let isInstalled = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        == URL.homeDirectory.appending(path: "Applications/Open Thread Tracker.app").resolvingSymlinksInPath().path

    private let panel = RowPanel(pictures: (fixture?.deletingLastPathComponent() ?? data).appending(path: "pictures"))
    private let spaces = SpaceJump()
    private let memory = Memory(Store(folder: data))
    private let settings = DispatchQueue(label: "open-thread-tracker.settings")
    // His own orca is never stopped for a check. A command that fails stands in for that.
    private let orca = ProcessInfo.processInfo.environment["TRACKER_ORCA"].map { OrcaCLI(path: $0) } ?? OrcaCLI()
    private var orcaProcess = OrcaProcess()
    /// The last answer of `orcaIsRunning`, for the queues beside the main one.
    private let hasOrca = Running()
    private let processes = ProcessReader()
    private let t3 = T3Threads(home: T3Threads.home)
    private lazy var agents = OtherAgents(t3: t3, codex: OtherAgents.codexHome, agents: builtInAgents)
    private let routes = AnswerRoutes([ModRoute(folder: data.appending(path: "answers")), T3Route(home: T3Threads.home, key: data.appending(path: "t3-key"))])
    private lazy var refresher = Refresher(orca: orca, claude: Self.claude, memory: memory, pictures: Self.data.appending(path: "pictures"),
                                           lavish: URL.homeDirectory.appending(path: ".lavish-axi"), t3: t3, routes: routes, agents: agents, icon: MacApps.icon, process: processes.process)
    private lazy var actions = Actions(orca: orca, hasOrca: { [hasOrca] in hasOrca.is.withLock { $0 } },
                                       others: MacApps(editors: EditorWindows(folder: Self.data.appending(path: "editors")), spaces: spaces), routes: routes, claude: Self.claude, t3: t3, agents: agents, memory: memory, process: processes.process,
                                       thread: { [refresher] in refresher.thread(of: $0) }, transcripts: { [refresher] in refresher.transcripts(of: $0) }, raiseOrca: { [panel, spaces] in try await Self.raiseOrca(from: panel, over: spaces) },
                                       page: { [refresher] in refresher.page(of: $0) }, onHold: { [weak self] isHeld in
        // A queue keeps the order. Tasks don't promise to.
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.isActing = isHeld } }
    })
    private let menuBarItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let tuckItem = NSMenuItem(title: "", action: #selector(switchTucked), keyEquivalent: "")
    private let cardsItem = NSMenuItem(title: "Open a card when a session asks", action: #selector(switchCards), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "", action: #selector(switchLogin), keyEquivalent: "")
    private var isTucked = false
    private var opensCards = true
    /// By the page's number. They stay here after their end, for an Undo that comes just then.
    private var deletes: [Int: UndoToken] = [:]
    private var isActing = false { didSet { panel.hold(isActing) } }
    private var passIsDue = false
    private var pause: Task<Void, Never>?
    private var isAsking = false
    private var isLateLogged = false
    /// Why cards wait at the moment.
    private var quiet: Quiet.Reason?

    static func main() {
        guard isOnlyCopy(holding: data.appending(path: "running.lock")) else { return }
        let app = NSApplication.shared
        app.delegate = shared
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBarItem.button?.image = NSImage(systemSymbolName: "photo.stack", accessibilityDescription: "Open Thread Tracker")
        let menu = NSMenu()
        // Or AppKit would enable the two switches before what is saved has been read.
        menu.autoenablesItems = false
        tuckItem.target = self
        menu.addItem(tuckItem)
        cardsItem.target = self
        menu.addItem(cardsItem)
        menu.addItem(.separator())
        if Self.isInstalled {
            loginItem.target = self
            menu.addItem(loginItem)
            menu.delegate = self
        }
        menu.addItem(withTitle: "Quit Open Thread Tracker", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menuBarItem.menu = menu
        NSApp.mainMenu = editMenu()

        panel.onTuck = { [weak self] in self?.setTucked($0) }
        panel.onPlace = { [memory, settings] place in
            if Self.fixture == nil { settings.async { _ = try? memory.change { $0.place = place } } }
        }
        panel.onOpen = { [weak self] id, withPage, reopen, action in Task { await self?.run(action) { await $0.open(id, withPage: withPage, reopen: reopen) } } }
        panel.onAnswer = { [weak self] id, ask, target, text, action in
            Task {
                await self?.run(action) { [refresher = self?.refresher] actions in
                    let error = await actions.answer(id, askID: ask, target: target, text: text)
                    if error == nil { refresher?.answered(id, askID: ask) }
                    return error
                }
            }
        }
        panel.onDelete = { [weak self] in self?.delete($0, asked: $1, mayClose: $2, action: $3) }
        panel.onUndo = { [weak self] in self?.undo($0) }
        tuckItem.isEnabled = false
        cardsItem.isEnabled = false
        Task { await refresh() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Nothing on this queue waits for the main thread.
        settings.sync {}
    }

    private func refresh() async {
        if Self.fixture == nil, let saved = await Task.detached(operation: { [memory] in try? memory.change() }).value {
            isTucked = saved.tucked
            opensCards = saved.opensCards
            panel.hang(at: saved.place)
        }
        showTucked()
        showOpensCards()
        tuckItem.isEnabled = true
        cardsItem.isEnabled = true
        panel.start()
        if Self.fixture == nil {
            // A pass can hang. The row still has to turn grey in time, also while the right-click menu is open.
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.showNow() }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        while true {
            passIsDue = false
            let state = if let fixture = Self.fixture {
                try? JSONDecoder().decode(PageState.self, from: Data(contentsOf: fixture))
            } else {
                await refresher.pass(orcaIsRunning: orcaIsRunning, orcaIsFront: orcaIsFront)
            }
            if let state {
                panel.show(state)
                if Self.fixture == nil { announce() }
            }
            let seconds = refresher.pause(isTucked: isTucked)
            pause = Task { try? await Task.sleep(for: .seconds(seconds)) }
            if !passIsDue { await pause?.value }
        }
    }

    private func showNow() {
        if let state = refresher.current(orcaIsRunning: orcaIsRunning) { panel.show(state) }
    }

    /// Beside the loop, so a sound system that hangs holds up the cards and not the row.
    private func announce() {
        // Taken all the same, and the page hears of each pass: nothing that asked until now may open a card once the switch is on again.
        guard opensCards else { return panel.announce(fresh: refresher.takeNews(), seen: [], when: .never) }
        guard !isAsking else {
            if !isLateLogged { log.error("no card can open: still asking whether it is quiet") }
            isLateLogged = true
            return
        }
        isAsking = true
        let app = NSWorkspace.shared.frontmostApplication?.bundleURL
        Task {
            let reason = await Task.detached { Quiet.reason(front: app) }.value
            (isAsking, isLateLogged) = (false, false)
            // The page can't hear it now, or he has turned the switch off or gone to another app since, as he can while the sound system hangs.
            // What is new stays with the refresher then, and the next pass asks again.
            guard opensCards, panel.isPageLoaded, app == NSWorkspace.shared.frontmostApplication?.bundleURL else { return }
            if reason != quiet, let reason { log.notice("quiet: \(reason.rawValue, privacy: .public)") }
            quiet = reason
            // T3 Code's sessions carry no app of their own, so it is the one that opens such links.
            let t3 = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "t3code://threads/x")!)
            let front = FrontApp(app: app, isOrcaInSight: orcaIsInSight, isT3: app != nil && app == t3)
            // Another pass may have finished while Quiet was away.
            let fresh = refresher.takeNews()
            showNow()
            panel.announce(fresh: fresh, seen: refresher.inSight(front: front), when: reason == nil ? .now : .later)
        }
    }

    private func refreshSoon() {
        passIsDue = true
        pause?.cancel()
    }

    private func run(_ action: Int, _ work: (Actions) async -> ActionError?) async {
        guard Self.fixture == nil else {
            panel.hold(false)
            return panel.actionEnded(action, message: nil)
        }
        let error = await work(actions)
        refreshSoon()
        panel.actionEnded(action, message: error?.message)
    }

    private func delete(_ ids: [String], asked: Set<String>, mayClose: Set<String>, action: Int) {
        guard Self.fixture == nil else { return panel.deleteEnded(action, notes: [:]) }
        let token = actions.delete(ids, asked: asked, mayClose: mayClose)
        deletes[action] = token
        refresher.hide(token)
        showNow()
        Task {
            let failed = await token.end.value
            refresher.bringBack(failed.keys)
            showNow()
            refreshSoon()
            panel.deleteEnded(action, notes: failed.mapValues(\.message))
            try? await Task.sleep(for: .seconds(10))
            deletes[action] = nil
        }
    }

    private func undo(_ action: Int) {
        guard let token = deletes.removeValue(forKey: action) else { return }
        token.end.cancel()
        refresher.bringBack(token.ids)
        showNow()
        settings.async { [actions] in
            actions.undo(token)
            DispatchQueue.main.async { self.refreshSoon() }
        }
    }

    private static func raiseOrca(from panel: RowPanel, over spaces: SpaceJump) async throws {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == orca })?.bundleURL else { throw OrcaError.unreadable }
        defer { panel.followOrca() }
        try await spaces.bring(app, isOrca: true) { try await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
    }

    /// Not while a tab is on its way: Orca still names the one before it then, which he never saw.
    private var orcaIsFront: Bool { !isActing && orcaIsInSight }

    /// Not on another Space, where it can be the active app all the same.
    private var orcaIsInSight: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.orca && panel.isOrcaInSight }

    // Not asked by its id: when macOS registers another app, the answer to that can be no app at all for a moment.
    private var orcaIsRunning: Bool {
        let isRunning = orcaProcess.isRunning { NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == Self.orca }?.processIdentifier }
        hasOrca.is.withLock { $0 = isRunning }
        return isRunning
    }

    @objc private func switchTucked() { setTucked(!isTucked) }

    private func setTucked(_ on: Bool) {
        isTucked = on
        showTucked()
        if Self.fixture == nil { settings.async { [memory] in _ = try? memory.change { $0.tucked = on } } }
    }

    private func showTucked() {
        tuckItem.title = isTucked ? "Bring back" : "Tuck away"
        panel.tuck(isTucked)
    }

    @objc private func switchCards() {
        opensCards.toggle()
        showOpensCards()
        // Now, not at the next pass: the page folds a card that came by itself, and gives its keys back.
        if !opensCards { announce() }
        if Self.fixture == nil { settings.async { [memory, opensCards] in _ = try? memory.change { $0.opensCards = opensCards } } }
    }

    private func showOpensCards() {
        cardsItem.state = opensCards ? .on : .off
    }

    /// He can also change it in System Settings, so it is asked for each time.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let status = SMAppService.mainApp.status
        loginItem.state = status == .enabled ? .on : .off
        loginItem.title = status == .requiresApproval ? "Start at login: allow it in System Settings…" : "Start at login"
    }

    @objc private func switchLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled: try SMAppService.mainApp.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
    }

    /// Never seen, but without it Cmd+X, C, V and A do nothing in the answer box.
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let bar = NSMenu()
        bar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return bar
    }
}

private final class Running: Sendable {
    let `is` = Mutex(false)
}
