import CTracker
import Foundation
import Synchronization
import TrackerCore

// The Mac app without its window. The desktop app draws that, and the two talk in lines of JSON: its messages come in here, and what
// it has to show or do goes out. It ends with the desktop app, when the lines do.

/// Every message there is, both ways. `type` says which one, and so which of the others it has.
struct Message: Codable, Sendable {
    struct Rect: Codable { var x, y, width, height: Int32 }
    var type: String
    var on: Bool?
    var state: PageState?
    var place: Place?
    /// The page's number for what he did, or the one here for something that the desktop app has to do.
    var action: Int?
    var message: String?
    var notes: [String: String]?
    var id, ask, target, text: String?
    var ids, asked, close: [String]?
    var page, reopen: Bool?
    var window: UInt32?
    var rects: [Rect]?
    /// An editor's or another program, and what it should open.
    var app, path: String?
    var parents: [Int32]?
    var ok: Bool?
}

private let output = Mutex(FileHandle.standardOutput)

func send(_ message: Message) {
    guard let line = try? JSONEncoder().encode(message) else { return }
    output.withLock { $0.write(line + Data("\n".utf8)) }
}

/// Asks the desktop app to do something, and waits for how that went.
final class Desktop: Sendable {
    private let waiting = Mutex<(last: Int, by: [Int: CheckedContinuation<Message, Never>])>((0, [:]))

    func ask(_ message: Message) async -> Message {
        await withCheckedContinuation { done in
            var message = message
            message.action = waiting.withLock { waiting in
                waiting.last += 1
                waiting.by[waiting.last] = done
                return waiting.last
            }
            send(message)
        }
    }

    func answered(_ message: Message) {
        waiting.withLock { waiting in message.action.flatMap { waiting.by.removeValue(forKey: $0) } }?.resume(returning: message)
    }

    /// For a queue that is there to wait.
    func askAndWait(_ message: Message) -> Message {
        let done = DispatchSemaphore(value: 0), answer = Mutex(message)
        Task {
            let got = await ask(message)
            answer.withLock { $0 = got }
            done.signal()
        }
        done.wait()
        return answer.withLock { $0 }
    }
}

/// On Wayland no program can see or raise the windows of others, except those that still use X11.
private let isWayland = ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.isEmpty == false

/// Off the main thread, since a window can take a second to come.
private func raise(_ processes: [Int32], hint: String = "") async throws {
    let result = await Task.detached { tracker_raise(processes, Int32(processes.count), hint) }.value
    if result == TrackerRaised { return }
    throw isWayland || result == TrackerRefused ? ActionError.cannotRaise : .notShown
}

/// Reaches the sessions outside Orca.
struct DesktopApps: OtherApps {
    let desktop: Desktop

    func show(_ place: OtherApp, folder: String) async throws {
        if let link = place.link { return try await browse(link.absoluteString) }
        guard let app = place.app else { throw ActionError.unknownApp }
        let editor = await desktop.ask(Message(type: "showInEditor", app: nativePath(app), parents: place.parents))
        // Zed goes to the window that has the folder open. Others would open a new one.
        let open = editor.ok == true ? editor.path : programName(app.path).hasPrefix("zed") ? folder : nil
        try await raise(app, showing: open, among: place.parents)
    }

    func resume(_ sessionID: String, command: String, folder: String, in app: URL?) async throws -> Bool {
        if let app {
            let editor = await desktop.ask(Message(type: "resumeInEditor", id: sessionID, app: nativePath(app), path: folder))
            if editor.message != nil { throw ActionError.notConfirmed }
            if editor.ok == true {
                // It runs by now, in a window that may stay behind.
                try? await raise(app, showing: editor.path, among: [])
                return true
            }
        }
        guard await desktop.ask(Message(type: "copy", text: command)).ok == true else { throw ActionError.copyFailed }
        return false
    }

    func browse(_ address: String) async throws {
        guard await desktop.ask(Message(type: "browse", path: address)).ok == true else { throw ActionError.pageNotOpened }
    }

    private func raise(_ app: URL, showing path: String?, among processes: [Int32]) async throws {
        guard let path else { return try await raiseWindow(processes) }
        // An editor that is asked for what it has open brings that window forward, but not every desktop lets it.
        guard await desktop.ask(Message(type: "launch", app: nativePath(app), path: path)).ok == true else { throw ActionError.notShown }
        if !processes.isEmpty { try await raiseWindow(processes, hint: URL(filePath: path).deletingPathExtension().lastPathComponent) }
    }

    private func raiseWindow(_ processes: [Int32], hint: String = "") async throws { try await tracker_host.raise(processes, hint: hint) }
}

private final class Running: Sendable {
    let orca = Mutex<(pid: Int32, program: String)?>(nil)
}

@MainActor
final class Host {
    private static let claude = URL.homeDirectory.appending(path: ".claude")
    /// For checks and recordings: a file with a `PageState`. No real session is read then.
    private static let fixture = ProcessInfo.processInfo.environment["TRACKER_FIXTURE"].map { URL(filePath: $0) }

    private let desktop = Desktop()
    private let memory = Memory(Store(folder: Platform.data))
    private let settings = DispatchQueue(label: "open-thread-tracker.settings")
    /// The last answer of `look`, for the queues beside the main one.
    private let running = Running()
    private let orca: OrcaCLI
    private let processes = ProcessReader()
    private let t3 = T3Threads(home: T3Threads.home)
    private let agents: OtherAgents
    #if os(Linux)
    private let routes = AnswerRoutes([ModRoute(folder: Platform.data.appending(path: "answers"))])
    #else
    private let routes = AnswerRoutes()
    #endif
    private let refresher: Refresher
    private lazy var actions = Actions(orca: orca, hasOrca: { [running] in running.orca.withLock { $0 != nil } }, others: DesktopApps(desktop: desktop),
                                       routes: routes, claude: Self.claude, t3: t3, agents: agents, memory: memory, process: processes.process,
                                       thread: { [refresher] in refresher.thread(of: $0) }, transcripts: { [refresher] in refresher.transcripts(of: $0) },
                                       raiseOrca: { [running, desktop] in try await Self.raiseOrca(running, desktop) },
                                       page: { [refresher] in refresher.page(of: $0) },
                                       address: { [desktop] file in
        guard let address = desktop.askAndWait(Message(type: "lavish", path: file)).path else { throw ActionError.pageNotOpened }
        return address
    }, onHold: { [weak self] isHeld in
        // A queue keeps the order. Tasks don't promise to.
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.isActing = isHeld } }
    })
    private var isTucked = false
    /// By the page's number. They stay here after their end, for an Undo that comes just then.
    private var deletes: [Int: UndoToken] = [:]
    private var isActing = false { didSet { send(Message(type: "hold", on: isActing)) } }
    private var passIsDue = false
    private var pause: Task<Void, Never>?
    private var window: UInt32 = 0
    private var hot: [TrackerRect] = []
    private var typing: Task<Void, Never>?
    private var orcaAt: Message.Rect?

    init() {
        orca = ProcessInfo.processInfo.environment["TRACKER_ORCA"].map { OrcaCLI(path: $0) } ?? OrcaCLI(beside: { [running] in running.orca.withLock { $0?.program } })
        agents = OtherAgents(t3: t3, codex: OtherAgents.codexHome, agents: builtInAgents)
        refresher = Refresher(orca: orca, claude: Self.claude, memory: memory, pictures: Platform.data.appending(path: "pictures"),
                              lavish: URL.homeDirectory.appending(path: ".lavish-axi"), t3: t3, routes: routes, agents: agents, process: processes.process)
    }

    func run() async {
        if Self.fixture == nil, let saved = await Task.detached(operation: { [memory] in try? memory.change() }).value {
            isTucked = saved.tucked
            send(Message(type: "place", place: saved.place))
        }
        send(Message(type: "tuck", on: isTucked))
        Task {
            // A pass can hang. The row still has to turn grey in time.
            while true {
                try? await Task.sleep(for: .seconds(2))
                if Self.fixture == nil { showNow() }
            }
        }
        while true {
            passIsDue = false
            let state = if let fixture = Self.fixture {
                try? JSONDecoder().decode(PageState.self, from: Data(contentsOf: fixture))
            } else {
                await refresher.pass(orcaIsRunning: look(), orcaIsFront: orcaIsFront)
            }
            if let state { send(Message(type: "state", state: state)) }
            let seconds = refresher.pause(isTucked: isTucked)
            pause = Task { try? await Task.sleep(for: .seconds(seconds)) }
            if !passIsDue { await pause?.value }
        }
    }

    func receive(_ message: Message) {
        switch message.type {
        case "answered":
            desktop.answered(message)
        #if os(Linux)
        case "window":
            window = message.window ?? 0
            _ = tracker_prepare(window)
            send(Message(type: "prepared", on: tracker_can_be_clear()))
        case "hot":
            hot = (message.rects ?? []).map { TrackerRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            tracker_hot(window, hot, Int32(hot.count))
        case "typing":
            type(message.on == true)
        #elseif os(Windows)
        case "typing":
            Task.detached { tracker_give_back() }
        #endif
        case "tuck":
            isTucked = message.on ?? false
            if Self.fixture == nil { settings.async { [memory, isTucked] in _ = try? memory.change { $0.tucked = isTucked } } }
        case "place":
            // Checked once more. Without one it goes back to its usual place.
            let place = message.place.flatMap { Place(corner: $0.corner, x: $0.x, y: $0.y) }
            if Self.fixture == nil { settings.async { [memory] in _ = try? memory.change { $0.place = place } } }
        case "open":
            guard let id = message.id, let action = message.action else { return }
            Task { await run(action) { await $0.open(id, withPage: message.page ?? false, reopen: message.reopen ?? false) } }
        case "answer":
            guard let id = message.id, let ask = message.ask, let text = message.text, let action = message.action else { return }
            Task {
                await run(action) { [refresher] actions in
                    let error = await actions.answer(id, askID: ask, target: message.target, text: text)
                    if error == nil { refresher.answered(id, askID: ask) }
                    return error
                }
            }
        case "delete":
            guard let ids = message.ids, let asked = message.asked, let action = message.action else { return }
            delete(ids, asked: Set(asked), mayClose: Set(message.close ?? []), action: action)
        case "undo":
            if let action = message.action { undo(action) }
        default:
            break
        }
    }

    #if os(Linux)
    private func type(_ on: Bool) {
        typing?.cancel()
        tracker_keyboard(window, on)
        guard on else { return }
        typing = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                if !Task.isCancelled, tracker_is_pressed_outside(window, hot, Int32(hot.count)) { return send(Message(type: "stopTyping")) }
            }
        }
    }
    #endif

    private func showNow() {
        if let state = refresher.current(orcaIsRunning: look()) { send(Message(type: "state", state: state)) }
    }

    private func refreshSoon() {
        passIsDue = true
        pause?.cancel()
    }

    private func run(_ action: Int, _ work: (Actions) async -> ActionError?) async {
        guard Self.fixture == nil else {
            send(Message(type: "hold", on: false))
            return send(Message(type: "actionEnded", action: action))
        }
        let error = await work(actions)
        refreshSoon()
        send(Message(type: "actionEnded", action: action, message: error?.message))
    }

    private func delete(_ ids: [String], asked: Set<String>, mayClose: Set<String>, action: Int) {
        guard Self.fixture == nil else { return send(Message(type: "deleteEnded", action: action, notes: [:])) }
        let token = actions.delete(ids, asked: asked, mayClose: mayClose)
        deletes[action] = token
        refresher.hide(token)
        showNow()
        Task {
            let failed = await token.end.value
            refresher.bringBack(failed.keys)
            showNow()
            refreshSoon()
            send(Message(type: "deleteEnded", action: action, notes: failed.mapValues(\.message)))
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
            DispatchQueue.main.async { MainActor.assumeIsolated { self.refreshSoon() } }
        }
    }

    private static func raiseOrca(_ running: Running, _ desktop: Desktop) async throws {
        guard let orca = running.orca.withLock({ $0 }) else { throw OrcaError.unreadable }
        do { try await raise([orca.pid]) } catch ActionError.notShown {
            // It runs without a window. Started once more, it opens one.
            _ = await desktop.ask(Message(type: "launch", app: orca.program))
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(100))
                if (try? await raise([orca.pid])) != nil { return }
            }
            throw ActionError.notShown
        }
    }

    /// Not while a tab is on its way: Orca still names the one before it then, which he never saw.
    private var orcaIsFront: Bool {
        let pid = running.orca.withLock { $0?.pid }
        return !isActing && pid != nil && tracker_front() == pid
    }

    /// Whether Orca runs, and on which display.
    private func look() -> Bool {
        let found = orcaProgram()
        running.orca.withLock { $0 = found }
        var rect = TrackerRect()
        let place = found.flatMap { tracker_place($0.pid, &rect) ? Message.Rect(x: rect.x, y: rect.y, width: rect.width, height: rect.height) : nil }
        if place.map({ [$0.x, $0.y, $0.width, $0.height] }) != orcaAt.map({ [$0.x, $0.y, $0.width, $0.height] }) {
            orcaAt = place
            send(Message(type: "orca", rects: place.map { [$0] } ?? []))
        }
        return found != nil
    }
}

let host = Host()
Thread.detachNewThread {
    while let line = readLine() {
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(line.utf8)) else { continue }
        DispatchQueue.main.async { MainActor.assumeIsolated { host.receive(message) } }
    }
    exit(0)
}
Task { await host.run() }
dispatchMain()
