#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import Synchronization
#if canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

private let log = Log(category: "refresh")

/// Reads Claude's files, and Orca if it runs, again and again, and turns them into what the page draws.
/// It has a queue of its own, so its passes wait for programs and disks off the main thread, and never run two at a time.
public actor Refresher {
    private let queue = DispatchSerialQueue(label: "io.github.mikehuynh03.open-thread-tracker.refresh")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let orca: any Orca
    private let claude: URL
    private let memory: Memory
    private let pictureFolder: URL
    private let lavish: URL
    private var lavishPages: LavishPages
    private let t3: T3Threads
    private let agents: (any AgentSessions)?
    private let targets: Targets
    private let icon: @Sendable (OtherApp) -> Data?
    private var active: [String] = []
    private let process: @Sendable (Int32) throws -> ClaudeProcess?
    private let clock: @Sendable () -> Date
    private let uptime: @Sendable () -> Double

    struct Stamp: Equatable {
        let size: Int64
        let changedAt: Date

        /// Linux and Windows set the time in steps of a few milliseconds. Something that comes right after a look can leave it as it was.
        var isSettled: Bool { abs(Date.now.timeIntervalSince(changedAt)) > 0.05 }

        /// Straight from the disk. A URL that is kept would give the values it had before.
        init?(_ file: URL) {
            #if os(Windows)
            var info = WIN32_FILE_ATTRIBUTE_DATA()
            guard nativePath(file).withCString(encodedAs: UTF16.self, { GetFileAttributesExW($0, GetFileExInfoStandard, &info) }) else { return nil }
            size = Int64(info.nFileSizeHigh) << 32 | Int64(info.nFileSizeLow)
            changedAt = date(info.ftLastWriteTime)
            #else
            var info = stat()
            guard stat(file.path, &info) == 0 else { return nil }
            size = Int64(info.st_size)
            #if os(macOS)
            let changed = info.st_mtimespec
            #else
            let changed = info.st_mtim
            #endif
            changedAt = Date(timeIntervalSince1970: Double(changed.tv_sec) + Double(changed.tv_nsec) / 1e9)
            #endif
        }
    }
    /// One project's transcripts, and what the folder's own stamp was before they were listed. A new file changes that.
    private struct Folder {
        let stamp: Stamp?
        let files: [String: URL]
    }
    private struct Transcript {
        let stamp: Stamp
        let facts: Facts?
        let offset: UInt64
        let clear: Clear?
    }
    /// Everything a state is made from, except the transcripts.
    private struct Inputs: Equatable {
        let live: [Live]
        let worktrees: [OrcaWorktree]
        let hasOrca: Bool
        let saved: Saved
        let untold: Set<String>
        let openPages: Set<String>
        let t3: [String: T3Thread]
        let targets: [String: String]
        /// Of the sessions that aren't Claude's.
        let otherFacts: [Facts]
        /// Whether a Claude runs in Orca. No other agent there turns the row grey.
        let needsOrca: Bool
        /// Days turn, and old threads leave, without anything else changing.
        let minute: Int
    }

    private var transcripts: [URL: Transcript] = [:]
    private var folders: [URL: Folder] = [:]
    private var projectsStamp: Stamp?
    /// When every file was last looked at. Nil when that has to happen in the next pass.
    private var lookedAt: Double?
    /// When each session was last seen running. What it writes at its end can come a moment later.
    private var ranAt: [String: Double] = [:]
    /// The session each Claude process was last seen in, and for how many passes in a row it couldn't be told.
    private var sessionOf: [Int32: String] = [:]
    private var unsure: [Int32: Int] = [:]
    /// The copy made for each session, and the last picture it had then.
    private var pictures: [String: (last: PictureRef, name: String?)] = [:]
    private let projectIcons = ProjectIcons()
    private var usedPictures: Set<String>?
    /// The file name of each icon that could be made, by app.
    private var appIcons: [String: String] = [:]
    /// What the last good state was made from, or nil when something was read since.
    private var inputs: Inputs?
    private var questions = NewQuestions()

    private struct Shown {
        var state: PageState?
        var threads: [SessionThread] = []
        var openPages: Set<String> = []
        var lastGood: Double
        /// When the first pass after the last good one began, and whether one has failed since.
        var triedAt: Double?
        var hasFailed = false
        var isGrey = false
        /// Whether a session runs in Orca. Without one, an Orca that is closed or missing changes nothing.
        var needsOrca = false
        var files: [String: [URL]] = [:]
        var answered: [String: (askID: String, at: Date)] = [:]
        /// When he deleted each session that is off the row while its tab may still be open.
        var hidden: [String: Date] = [:]
        /// The sessions with a new question that nothing has taken yet.
        var news: [String] = []
    }
    /// Outside the actor's own queue, so it can be asked while a pass hangs.
    private let shown: Mutex<Shown>

    /// `routes` say which sessions outside Orca can be answered, and where.
    /// `claude` is his `.claude` folder, `lavish` his `.lavish-axi` and `t3` the list T3 Code keeps, which are only read. `agents` finds the sessions that aren't Claude's. `uptime` counts seconds, and stands still while the Mac sleeps.
    public init(orca: any Orca, claude: URL, memory: Memory, pictures: URL, lavish: URL, t3: T3Threads, routes: AnswerRoutes = AnswerRoutes(), agents: (any AgentSessions)? = nil, icon: @escaping @Sendable (OtherApp) -> Data? = { _ in nil },
                process: @escaping @Sendable (Int32) throws -> ClaudeProcess?,
                clock: @escaping @Sendable () -> Date = { .now }, uptime: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.orca = orca
        self.claude = claude
        self.memory = memory
        pictureFolder = pictures
        self.lavish = lavish
        lavishPages = LavishPages(state: lavish.appending(path: "state.json"))
        self.t3 = t3
        self.agents = agents
        targets = Targets(routes)
        self.icon = icon
        self.process = process
        self.clock = clock
        self.uptime = uptime
        shown = Mutex(Shown(lastGood: uptime()))
    }

    /// Reads everything once, and returns what to show then.
    public func pass(orcaIsRunning: Bool, orcaIsFront: Bool) -> PageState? {
        let start = uptime()
        shown.withLock { $0.triedAt = $0.triedAt ?? start }
        do {
            let state = try read(orcaIsRunning: orcaIsRunning, orcaIsFront: orcaIsFront)
            let needsOrca = inputs?.needsOrca ?? false
            let deletedAt = inputs?.saved.deletedAt ?? [:]
            let (wasGrey, threads) = shown.withLock { shown in
                let wasGrey = shown.isGrey
                (shown.state, shown.lastGood, shown.triedAt, shown.hasFailed, shown.isGrey) = (state, uptime(), nil, false, false)
                shown.needsOrca = needsOrca
                // This state already leaves out the ones whose delete is saved.
                shown.hidden = shown.hidden.filter { deletedAt[$0.key] != $0.value }
                return (wasGrey, shown.threads)
            }
            // Only a good read is a look. What came up while the row was grey is not news.
            if wasGrey { questions.forget() }
            let new = questions.look(at: threads)
            shown.withLock { shown in shown.news += new.filter { !shown.news.contains($0) } }
        } catch LiveSessionsError.noOrca {
            lookedAt = nil
            shown.withLock { ($0.triedAt, $0.hasFailed, $0.needsOrca) = (nil, false, true) }
        } catch {
            lookedAt = nil
            shown.withLock { $0.hasFailed = true }
            let took = uptime() - start
            log.error("a pass failed after \(String(format: "%.2f", took)) s: \(name(of: error))")
        }
        return current(orcaIsRunning: orcaIsRunning)
    }

    /// How many seconds to wait before the next pass.
    public nonisolated func pause(isTucked: Bool) -> Double {
        if shown.withLock(\.hasFailed) { return 1 }
        // Tucked away it looks less often, and still in time to show within 5 seconds that something waits.
        return isTucked ? 4.5 : 3
    }

    /// What to show now, also while a pass hangs: the last good state, for 8 seconds at most. Nil before there is any.
    public nonisolated func current(orcaIsRunning: Bool) -> PageState? {
        shown.withLock { shown in
            let now = uptime()
            // The first pass reads everything there is. A later one gets as long as one orca command may take, also after the longer pause of a tucked row.
            let isSlow = !shown.hasFailed && now - (shown.triedAt ?? shown.lastGood) < 5
            let isLate = now - shown.lastGood >= (shown.state == nil ? 15 : 8) && !isSlow
            // Once grey it stays grey until a good read. An Orca that has just started doesn't bring the old states back.
            let isOrcaGone = shown.needsOrca && !orcaIsRunning
            if !shown.isGrey, isOrcaGone || isLate {
                shown.isGrey = true
                let (good, tried) = (now - shown.lastGood, now - (shown.triedAt ?? now))
                log.error("grey: \(isOrcaGone ? "Orca isn't running" : "no good pass"), \(String(format: "%.1f", good)) s since the last good one, trying for \(String(format: "%.1f", tried)) s")
            }
            let state = shown.state?.without(Set(shown.hidden.keys))
            guard shown.isGrey else { return state }
            return PageState(problem: shown.needsOrca || orcaIsRunning ? "Can't read Orca" : "Can't read Claude", projects: state?.projects ?? [], here: nil, threads: state?.threads ?? [])
        }
    }

    /// The sessions that have asked something new since this was last called, each once.
    public nonisolated func takeNews() -> [String] {
        shown.withLock { shown in
            defer { shown.news = [] }
            return shown.news
        }
    }

    /// The sessions he can see now, as in the last good state.
    public nonisolated func inSight(front: FrontApp) -> Set<String> {
        shown.withLock { TrackerCore.inSight($0.threads, front: front) }
    }

    /// The thread of a session in the last good state.
    public nonisolated func thread(of sessionID: String) -> SessionThread? {
        shown.withLock { $0.threads.first { $0.sessions.contains { $0.facts.sessionID == sessionID } } }
    }

    /// The file of the Lavish page that belongs to a session, as in the last good state.
    public nonisolated func page(of sessionID: String) -> String? {
        shown.withLock { shown in
            for thread in shown.threads {
                guard let session = thread.sessions.first(where: { $0.facts.sessionID == sessionID }) else { continue }
                return lavishPage(of: session, in: thread, open: shown.openPages)
            }
            return nil
        }
    }

    /// Where a session's transcript was in the last pass.
    public nonisolated func transcripts(of sessionID: String) -> [URL] {
        shown.withLock { $0.files[sessionID] ?? [] }
    }

    /// He has just answered this reply. Until Claude's files show it the session counts as running, or the question would come back for a moment.
    public nonisolated func answered(_ sessionID: String, askID: String) {
        shown.withLock { $0.answered[sessionID] = (askID, clock()) }
    }

    /// Keeps these off the row from now on, while their delete can still be undone.
    public nonisolated func hide(_ token: UndoToken) {
        shown.withLock { for id in token.ids { $0.hidden[id] = token.at } }
    }

    /// He undid the delete, or it didn't work.
    public nonisolated func bringBack(_ ids: some Sequence<String>) {
        shown.withLock { for id in ids { $0.hidden[id] = nil } }
    }

    private func read(orcaIsRunning: Bool, orcaIsFront: Bool) throws -> PageState {
        // Before the transcripts. The other way round, a session that ends in between would look stopped without a reply.
        let now = clock(), t3 = t3.all(now: now), orca = orcaIsRunning ? OnePass(orca) : nil
        var (live, worktrees, running, untold) = try readLive(orca: orca, t3: t3, now: now)
        // A whole turn in T3 can come and go between passes, even one he has since settled.
        let before = inputs?.t3 ?? t3
        // Not `seenAt`, which changes when he only looks at a thread.
        for (id, thread) in t3 where thread.open?.contains(now) == true || before[id]?.link != thread.link || before[id]?.open != thread.open { running.insert(id) }
        let (changed, unread, known) = try readTranscripts(running: running, now: now)
        // Before anything can fail, or the next good pass would not know of it.
        if changed { inputs = nil }
        if live.contains(where: { unread.contains($0.sessionID) }) { throw LiveSessionsError.transcript }
        // One that can't be told is neither as it was nor closed, so it is left out.
        let latest = Dictionary(transcripts.values.compactMap(\.facts).map { ($0.sessionID, $0) }) {
            ($0.lastMessageAt, $0.cwd) > ($1.lastMessageAt, $1.cwd) ? $0 : $1
        }
        // A deleted thread leaves its transcript behind. He can still resume it in a terminal.
        var facts = latest.values.filter { !untold.contains($0.sessionID) && (!$0.isInT3 || t3[$0.sessionID] != nil || running.contains($0.sessionID)) }
        if !t3.isEmpty {
            for index in facts.indices where t3[facts[index].sessionID] != nil { facts[index].isInT3 = true }
        }
        let needsOrca = live.contains { $0.orca != nil }
        let others = agents?.look(orca: orca, taken: Set(live.compactMap { $0.orca.map { leaf($0.paneKey) } }), now: now, forAction: false) ?? AgentsFound()
        live += others.live
        facts += others.facts
        shown.withLock { $0.answered = $0.answered.filter { now.timeIntervalSince($0.value.at) < 15 } }
        for (index, one) in live.enumerated() {
            guard let answer = shown.withLock({ $0.answered[one.sessionID] }) else { continue }
            let own = facts.firstIndex { $0.sessionID == one.sessionID }
            let reply = own.flatMap { facts[$0].openReply?.id } ?? ""
            // For 15 seconds at most. When nothing came of the answer, the question is still his.
            if one.status == .idle || one.status == .shell, reply == answer.askID, now.timeIntervalSince(answer.at) < 15 {
                live[index].status = .busy
                // The turn the answer begins isn't in the transcript yet.
                if let own { facts[own].turnStartedAt = answer.at }
            } else {
                shown.withLock { $0.answered[one.sessionID] = nil }
            }
        }
        let lastMessageAt = Dictionary(facts.map { ($0.sessionID, $0.lastMessageAt) }, uniquingKeysWith: max)

        let saved = try memory.change { saved in
            for one in live {
                saved.statusLine[one.sessionID] = one.orca == nil ? nil : one.statusLine ?? saved.statusLine[one.sessionID]
                saved.tabName[one.sessionID] = one.orca == nil ? nil : one.tabName ?? saved.tabName[one.sessionID]
                saved.app[one.sessionID] = one.otherApp?.app?.path
                saved.worktree[one.sessionID] = one.orca?.worktreeID
                guard orcaIsFront, one.isFront, one.status != .busy, let last = lastMessageAt[one.sessionID],
                      saved.seenAt[one.sessionID] ?? .distantPast <= last else { continue }
                // Later than anything read in this pass, or what he typed a moment ago would count as unseen.
                saved.seenAt[one.sessionID] = max(now, last.addingTimeInterval(0.001))
            }
            if let known, !others.historyIncomplete, let others = others.known, unsure.isEmpty { saved.keep(only: known.union(others).union(live.map(\.sessionID))) }
        }

        let inputs = Inputs(live: live, worktrees: worktrees, hasOrca: orcaIsRunning, saved: saved, untold: untold, openPages: lavishPages.open(), t3: t3,
                            targets: targets.ready(among: live), otherFacts: others.facts, needsOrca: needsOrca, minute: Int(now.timeIntervalSince1970 / 60))
        if inputs == self.inputs, var state = shown.withLock({ $0.state }) {
            // The settings and icon files can change independently of the sessions.
            state.projects = makeProjects(for: shown.withLock { $0.threads })
            return state
        }
        let clears = Dictionary(transcripts.compactMap { file, read in read.clear.map { (file.deletingPathExtension().lastPathComponent, $0) } }) { $0.at < $1.at ? $0 : $1 }
        let threads = buildThreads(facts: facts, live: live, worktrees: worktrees, saved: saved, clears: clears, now: now)
        makePictures(for: threads.flatMap(\.sessions).map(\.facts))
        self.inputs = inputs
        shown.withLock { ($0.threads, $0.openPages) = (threads, inputs.openPages) }
        let ids = worktrees.filter(\.isActive).map(\.id)
        active = ids.filter { !active.contains($0) } + active.filter { ids.contains($0) }
        let here = worktrees.first { $0.id == active.first }?.project
        let icons = makeAppIcons(for: threads.flatMap(\.sessions))
        return pageState(threads: threads, worktrees: orcaIsRunning ? worktrees : nil, saved: saved, pictures: pictures.compactMapValues(\.name), appIcons: icons,
                         projects: makeProjects(for: threads), here: here, openPages: inputs.openPages, targets: inputs.targets, now: now)
    }

    /// `untold` holds the sessions that can't be told. For two passes that is an error: Claude may just be writing the file, or ending.
    private func readLive(orca: (any Orca)?, t3: [String: T3Thread], now: Date) throws -> (live: [Live], worktrees: [OrcaWorktree], running: Set<String>, untold: Set<String>) {
        var unsure: [Int32: Int] = [:]
        // Also when Orca fails after it.
        defer { self.unsure = unsure }
        var untold: Set<String> = []
        var isUnnamed = false
        let (live, worktrees, running, closedInT3) = try liveSessions(orca: orca, claudeSessionsFolder: claude.appending(path: "sessions"), t3: t3, now: now, process: process) { pid, id, error in
            let count = (self.unsure[pid] ?? 0) + 1
            unsure[pid] = count
            if let id = id ?? sessionOf[pid] { untold.insert(id) } else { isUnnamed = true }
            if count <= 3 { log.error("process \(pid) can't be told, \(count) times now: \(name(of: error))") }
        }
        sessionOf = sessionOf.filter { unsure[$0.key] != nil }.merging(running) { $1 }
        // Without a name it can't be left out, and it would look closed.
        if isUnnamed || unsure.values.contains(where: { $0 < 3 }) { throw LiveSessionsError.unreadable }
        let runningIDs = Set(running.values)
        untold.formUnion(runningIDs.subtracting(live.map(\.sessionID)).subtracting(closedInT3))
        return (live, worktrees, runningIDs, untold)
    }

    /// The transcripts that may have changed since the last pass: of the sessions that run, and in a folder that has changed.
    /// Every half minute, and after anything went wrong, it is all there are. `isComplete` is true only then, when nothing could hide.
    /// `gone` are the ones known before that are no longer there.
    private func transcriptsToCheck(running: Set<String>) throws -> (files: [URL], gone: Set<URL>, isComplete: Bool) {
        let now = uptime()
        for id in running { ranAt[id] = now }
        ranAt = ranAt.filter { now - $0.value < 10 }

        let projects = claude.appending(path: "projects")
        let stamp = Stamp(projects)
        let isFull = stamp != projectsStamp || lookedAt.map { now - $0 >= 30 } ?? true
        var isReadable = stamp != nil
        var files: [URL] = []
        var changed: [URL: Folder] = [:]
        for project in isFull ? try claudeFiles(in: projects) : Array(folders.keys) {
            let stamp = Stamp(project)
            if !isFull, let known = folders[project], stamp != nil, known.stamp == stamp {
                files += ranAt.keys.compactMap { known.files[$0] }
            } else if let inside = try? sessionFiles(in: project) {
                changed[project] = Folder(stamp: stamp?.isSettled == true ? stamp : nil, files: inside)
                files += inside.values
            } else if (try? project.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true {
                // A plain file between the folders hides nothing.
                changed[project] = Folder(stamp: nil, files: [:])
                isReadable = false
            }
        }
        var gone: Set<URL> = []
        if isFull || !changed.isEmpty {
            folders = isFull ? changed : folders.merging(changed) { $1 }
            let paths = Dictionary(grouping: folders.values.flatMap(\.files), by: \.key).mapValues { $0.map(\.value) }
            shown.withLock { $0.files = paths }
            gone = Set(transcripts.keys).subtracting(folders.values.flatMap(\.files.values))
        }
        projectsStamp = stamp?.isSettled == true ? stamp : nil
        lookedAt = !isReadable ? nil : isFull ? now : lookedAt
        return (files, gone, isFull && isReadable)
    }

    /// Reads what grew since the last pass. `unread` holds the sessions whose file could not be read; they keep their old facts.
    /// `known` holds every session that has a transcript to read, or is nil when some may be missing from it.
    private func readTranscripts(running: Set<String>, now: Date) throws -> (changed: Bool, unread: Set<String>, known: Set<String>?) {
        var (files, gone, isComplete) = try transcriptsToCheck(running: running)
        var grown: [(file: URL, stamp: Stamp, known: Transcript?)] = []
        for file in files {
            let stamp = Stamp(file)
            if stamp == nil { isComplete = false }
            guard let stamp, stamp.changedAt >= now.addingTimeInterval(-60 * 24 * 3600) || running.contains(file.deletingPathExtension().lastPathComponent) else {
                if transcripts[file] != nil { gone.insert(file) }
                continue
            }
            let known = transcripts[file]
            if stamp != known?.stamp { grown.append((file, stamp, known)) }
        }
        for file in gone { transcripts[file] = nil }

        let read = inParallel(grown, atMost: ProcessInfo.processInfo.activeProcessorCount) { one in
            try? readFacts(one.file, after: one.known?.facts, from: one.known?.offset ?? 0)
        }
        var changed = !gone.isEmpty
        var unread: Set<String> = []
        for (one, result) in zip(grown, read) {
            guard let result else {
                unread.insert(one.file.deletingPathExtension().lastPathComponent)
                continue
            }
            let clear = result.clear ?? one.known?.clear
            changed = changed || result.facts != one.known?.facts || clear != one.known?.clear
            transcripts[one.file] = Transcript(stamp: one.stamp, facts: result.facts, offset: result.offset, clear: clear)
        }
        if !unread.isEmpty { lookedAt = nil }
        return (changed, unread, isComplete && unread.isEmpty ? Set(transcripts.keys.map { $0.deletingPathExtension().lastPathComponent }) : nil)
    }

    private func makePictures(for sessions: [Facts]) {
        let folder = pictureFolder
        let new = sessions.filter { $0.pictures.last != pictures[$0.sessionID]?.last }
        let made = inParallel(new, atMost: 4) { facts in
            autoreleasepool { Result { try smallPicture(for: facts, in: folder)?.lastPathComponent } }
        }
        for (facts, result) in zip(new, made) {
            // After an error it is tried again at the next change.
            guard case .success(let name) = result else { continue }
            pictures[facts.sessionID] = facts.pictures.last.map { ($0, name) }
        }

        // The copy of a session that left is cleaned out, so it is made again if the session comes back.
        let ids = Set(sessions.map(\.sessionID))
        pictures = pictures.filter { ids.contains($0.key) }
    }

    /// The icon file of each session's app, by session id.
    private func makeAppIcons(for sessions: [Session]) -> [String: String] {
        var found: [String: String] = [:]
        var tried: Set<String> = []
        for session in sessions {
            // T3 Code's sessions carry no app path of their own, and an open one without another app is in Orca.
            guard let live = session.live else { continue }
            let place = live.otherApp ?? OtherApp(app: orcaApp)
            guard let app = place.link?.scheme == "t3code" ? "t3code" : place.app?.path else { continue }
            // Only what worked is remembered, so a failure is tried again at the next change.
            if appIcons[app] == nil, tried.insert(app).inserted { appIcons[app] = icon(place).flatMap { keep($0, as: "png") } }
            found[session.facts.sessionID] = appIcons[app]
        }
        return found
    }

    /// Puts a copy where the page can load it, named after what is in it, and returns that name.
    private func keep(_ data: Data, as type: String) -> String? {
        let hash = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        let name = "\(hash).\(type)"
        let copy = pictureFolder.appending(path: name)
        if FileManager.default.fileExists(atPath: copy.path) { return name }
        return ProjectIcons.save(data, as: name, in: pictureFolder)
    }

    private func makeProjects(for threads: [SessionThread]) -> [PageState.Project] {
        let folder = pictureFolder
        // An icon is made once, so it stays listed also while no session runs in its app.
        var used = Set(pictures.values.compactMap(\.name)).union(appIcons.values)
        let looks = LavishProjects(file: lavish.appending(path: "projects.json"), icons: projectIcons)
        defer { projectIcons.finishPass() }
        let projects = looks.projects(for: threads) { file in
            guard let name = projectIcons.copy(file, to: folder) else { return nil }
            used.insert(name)
            return name
        }
        guard used != usedPictures else { return projects }
        // The page may still be drawing the state before this one.
        let kept = used.union(usedPictures ?? [])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        usedPictures = used
        return projects
    }
}

/// Asks the routes beside the pass. One that hangs holds up no pass: nothing outside Orca can be answered then, and it isn't asked again before it is done.
private final class Targets: Sendable {
    private let routes: AnswerRoutes
    private let state = Mutex((isAsking: false, found: [String: String]()))

    init(_ routes: AnswerRoutes) { self.routes = routes }

    func ready(among live: [Live]) -> [String: String] {
        guard state.withLock({ state in
            defer { state.isAsking = true }
            return !state.isAsking
        }) else { return [:] }
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let found = self.routes.ready(among: live)
            self.state.withLock { $0 = (false, found) }
            done.signal()
        }
        return done.wait(timeout: .now() + 1) == .success ? state.withLock { $0.found } : [:]
    }
}

/// Not Cocoa's own words, because a path is in them.
private func name(of error: any Error) -> String {
    error is CocoaError ? "Cocoa \((error as NSError).code)" : String(reflecting: error)
}

private func inParallel<Item: Sendable, Output: Sendable>(_ items: [Item], atMost: Int, _ work: @Sendable (Item) -> Output) -> [Output] {
    let next = Atomic(0)
    let outputs = Mutex([Output?](repeating: nil, count: items.count))
    DispatchQueue.concurrentPerform(iterations: min(atMost, items.count)) { _ in
        while case let index = next.add(1, ordering: .relaxed).oldValue, index < items.count {
            let output = work(items[index])
            outputs.withLock { $0[index] = output }
        }
    }
    return outputs.withLock { $0 }.map { $0! }
}
