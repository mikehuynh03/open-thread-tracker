import Foundation

/// Everything the page draws. It goes there as JSON.
public struct PageState: Codable, Equatable, Sendable {
    public struct Project: Codable, Equatable, Sendable {
        public var name, colour, ink, tile, letter: String
        public var icon: String?
    }

    public struct Ask: Codable, Equatable, Sendable {
        public var question: String
        public var answers: [String]
    }

    public struct Session: Codable, Equatable, Sendable {
        public var id: String
        public var state: String
        public var open: Bool
        /// Absent in recordings made before pane permissions were explicit.
        public var canUsePane: Bool?
        public var canReopen: Bool
        /// Why it can't be reopened.
        public var problem: String?
        /// The app it is open in when that isn't Orca. Without `answerTo` it can only be answered there. Empty when the app isn't known. "Orca" for a pane there that may only be opened.
        public var app: String?
        /// The icon of the app it is open in, also of Orca, when one could be made. Never without a name for it.
        public var appIcon: String?
        /// The agent name. Older recordings have no agent field.
        public var agent: String? = nil
        /// Nothing can be answered from the row while a menu is open in the session.
        public var atMenu: Bool
        /// A delete would stop something, so it asks first. The state doesn't say so: a question can wait while a command runs on.
        public var working: Bool
        /// Where an answer to a session outside Orca goes, or nil when it can't be answered from here. The page only hands it back with the answer.
        public var answerTo: String?
        /// The id of the reply he can answer, or empty when there is none. An answer goes back with it.
        public var reply: String
        /// Seconds since 1970: since when it waits for him, or works. Nil in every other state.
        public var since: Double?
        public var picture: String?
        /// What it was about, and where it stopped.
        public var title: String
        public var line: String?
        public var day: String
        /// The Lavish page that belongs to it.
        public var page: String?
        public var ask: Ask?
    }

    public struct Thread: Codable, Equatable, Sendable {
        public var key: String
        public var project: String
        public var title: String
        public var state: String
        public var sessions: [Session]
    }

    /// Why the states can't be known right now. The page then shows no states and no buttons.
    public var problem: String?
    public var projects: [Project]
    public var here: String?
    public var threads: [Thread]
}

public extension PageState {
    func without(_ ids: Set<String>) -> PageState {
        guard !ids.isEmpty else { return self }
        let states = SessionState.allCases.map(name(of:))
        let left = threads.compactMap { thread -> Thread? in
            var thread = thread
            thread.sessions.removeAll { ids.contains($0.id) }
            guard let state = states.first(where: { state in thread.sessions.contains { $0.state == state } }) else { return nil }
            thread.state = state
            if let last = thread.sessions.last { thread.title = last.title }
            return thread
        }
        var rest = self
        rest.threads = states.flatMap { state in left.filter { $0.state == state } }
        let projects = Set(left.map(\.project))
        rest.projects.removeAll { !projects.contains($0.name) }
        return rest
    }
}

/// `threads` come sorted from `buildThreads`. `worktrees` is nil without Orca. `pictures` holds the file names of the small copies, and `appIcons` those of the apps' icons, by session id.
public func pageState(threads: [SessionThread], worktrees: [OrcaWorktree]?, saved: Saved, pictures: [String: String], appIcons: [String: String] = [:], projects: [PageState.Project] = [],
                      here: String? = nil, openPages: Set<String> = [], targets: [String: String] = [:], now: Date, calendar: Calendar = .current) -> PageState {
    func canShowQuestion(_ session: Session) -> Bool {
        session.live != nil && session.live?.status != .busy && !session.isAtMenu
    }
    func target(of session: Session) -> String? {
        // With a guessed status the answer would be refused.
        guard canShowQuestion(session), session.live?.otherApp != nil, session.live?.isStatusKnown == true else { return nil }
        return targets[session.facts.sessionID]
    }
    func ask(of session: Session) -> PageState.Ask? {
        guard session.state == .needsYou, canShowQuestion(session), case .ask(let question, let answers) = session.facts.openReply?.forYou else { return nil }
        return PageState.Ask(question: question, answers: answers)
    }
    func since(_ session: Session) -> Date? {
        switch session.state {
        case .needsYou: session.isAtMenu ? session.facts.lastMessageAt : session.facts.openReply?.at
        case .running: session.facts.turnStartedAt
        case .stopped, .resting: nil
        }
    }
    func row(_ session: Session, in thread: SessionThread, title: String, line: String?) -> PageState.Session {
        let facts = session.facts
        var problem: String?
        // T3 opens a thread also when its folder is gone.
        if session.live == nil, !facts.isInT3 {
            do {
                if let worktrees, let last = saved.worktree[facts.sessionID], saved.app[facts.sessionID] == nil {
                    _ = try worktreeToReopen(facts, among: worktrees, last: last)
                } else {
                    try checkFolder(facts)
                }
            } catch { problem = error.message }
        }
        let app = session.live?.otherApp?.name
        return PageState.Session(
            id: facts.sessionID, state: name(of: session.state), open: session.live != nil, canUsePane: session.canUsePane,
            canReopen: problem == nil, problem: problem, app: app,
            appIcon: session.live != nil && app != "" ? appIcons[facts.sessionID].map { "tracker://p/\($0)" } : nil,
            agent: facts.agent?.name ?? "Claude",
            atMenu: session.isAtMenu,
            // Removing one there stops nothing, and neither does removing another agent's.
            working: session.isWorking && session.canUsePane, answerTo: target(of: session), reply: facts.openReply?.id ?? "",
            since: since(session)?.timeIntervalSince1970, picture: pictures[facts.sessionID].map { "tracker://p/\($0)" },
            title: title, line: line, day: day(facts.lastMessageAt, now: now, calendar),
            page: lavishPage(of: session, in: thread, open: openPages).map { URL(filePath: $0).deletingPathExtension().lastPathComponent },
            ask: ask(of: session))
    }
    return PageState(
        problem: nil, projects: projects, here: here, threads: threads.map { thread in
            let title = title(of: thread)
            let line = line(of: thread, title: title, saved)
            let sessions = thread.sessions.enumerated().map { index, session in
                let isNewest = index == thread.sessions.count - 1
                return row(session, in: thread, title: isNewest ? title : ownTitle(of: session, in: thread) ?? title,
                           line: isNewest ? line : statusLine(of: session, saved) ?? filled(firstLine(of: session.facts.lastHumanText ?? "")))
            }
            return PageState.Thread(key: thread.key, project: thread.project, title: title, state: name(of: thread.state), sessions: sessions)
        })
}

private func name(of state: SessionState) -> String {
    switch state {
    case .needsYou: "needsYou"
    case .stopped: "stopped"
    case .running: "running"
    case .resting: "resting"
    }
}

private func day(_ date: Date, now: Date, _ calendar: Calendar) -> String {
    switch calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0 {
    case ...0: return "today"
    case 1: return "yesterday"
    default:
        return date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day())
    }
}

/// The file behind a `tracker://` address: one of the page's own (`tracker://app/…`) or a picture (`tracker://p/…`).
/// Only a plain file name is taken, still encoded, so nothing can lead out of the two folders.
public func servedFile(for url: URL, web: URL, pictures: URL) -> URL? {
    let path = url.path(percentEncoded: true)
    guard url.scheme == "tracker", let folder = ["app": web, "p": pictures][url.host() ?? ""], path.wholeMatch(of: #/\/[A-Za-z0-9-]+\.[a-z]+/#) != nil else { return nil }
    return folder.appending(path: path.dropFirst())
}
