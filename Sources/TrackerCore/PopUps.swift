import Foundation

/// What he has in front of him.
public struct FrontApp: Equatable, Sendable {
    /// The app in front, or nil when that can't be told.
    public let app: URL?
    /// Orca is that app, and its window can be seen.
    public let isOrcaInSight: Bool
    public let isT3: Bool

    public init(app: URL?, isOrcaInSight: Bool = false, isT3: Bool = false) {
        self.app = app
        self.isOrcaInSight = isOrcaInSight
        self.isT3 = isT3
    }
}

/// Remembers what each session asked, so a question counts once.
struct NewQuestions {
    private enum Asked: Equatable {
        case menu
        /// With when he last wrote: the same words after a message of his are another question.
        case question(ForYou, lastHumanAt: Date?)
    }
    /// The sessions that were open in the last look, or nil before the first one.
    private var open: Set<String>?
    /// What they asked then.
    private var then: [String: Asked] = [:]
    /// The question each session last asked. A background job can wake it, and it ends with the same words again.
    private var lastQuestion: [String: Asked] = [:]

    /// The sessions that ask something they didn't ask the last time, longest wait first. Nothing at the first look.
    mutating func look(at threads: [SessionThread]) -> [String] {
        let sessions = threads.flatMap(\.sessions).filter { $0.live != nil }
        var now: [String: Asked] = [:]
        var new: [(id: String, at: Date)] = []
        for session in sessions where session.state == .needsYou {
            let id = session.facts.sessionID
            let asked: Asked
            if session.isAtMenu {
                asked = .menu
            } else if let forYou = session.facts.openReply?.forYou {
                asked = .question(forYou, lastHumanAt: session.facts.lastHumanAt)
            } else {
                continue
            }
            now[id] = asked
            if open?.contains(id) == true, then[id] != asked, asked == .menu || lastQuestion[id] != asked {
                new.append((id, askedAt(session)))
            }
            if asked != .menu { lastQuestion[id] = asked }
        }
        open = Set(sessions.map(\.facts.sessionID))
        then = now
        return new.sorted { ($0.at, $0.id) < ($1.at, $1.id) }.map(\.id)
    }

    /// After a grey row the next look is a first one again. The words a session asked stay the same question.
    mutating func forget() {
        open = nil
        then = [:]
    }
}

/// The sessions he can see now. In Orca and in other apps that is a matter of what is in front,
/// and in T3 Code of whether he has looked at the thread since it asked, or at a menu, of whether he opened it last.
func inSight(_ threads: [SessionThread], front: FrontApp) -> Set<String> {
    let sessions = threads.flatMap(\.sessions)
    let lastSeenInT3 = sessions.compactMap { $0.live?.otherApp }.filter { $0.link?.scheme == "t3code" }.compactMap(\.seenAt).max()
    return Set(sessions.filter { session in
        guard let live = session.live else { return false }
        guard let place = live.otherApp else { return live.isInSight && front.isOrcaInSight }
        if place.link?.scheme == "t3code" {
            guard front.isT3, let seenAt = place.seenAt else { return false }
            // No turn ends at a menu, so T3 doesn't write then that he looks at it.
            return session.isAtMenu ? seenAt == lastSeenInT3 : seenAt >= askedAt(session)
        }
        // Which pane he sees there can't be known.
        return place.app != nil && place.app?.path == front.app?.path
    }.map(\.facts.sessionID))
}

/// A menu has no reply of its own, so the last message stands for it.
private func askedAt(_ session: Session) -> Date {
    (session.isAtMenu ? nil : session.facts.openReply?.at) ?? session.facts.lastMessageAt
}

/// By Apple's game categories. A game can lie inside its launcher: League's match has the category, and its lobby only lies inside.
public func isGame(_ app: URL, category: (URL) -> String?) -> Bool {
    var folder = app
    while true {
        if folder.pathExtension == "app", let found = category(folder), found.hasPrefix("public.app-category."), found.hasSuffix("games") { return true }
        let parent = folder.deletingLastPathComponent()
        // Not every path gets to "/".
        guard parent.path.count < folder.path.count else { return false }
        folder = parent
    }
}
