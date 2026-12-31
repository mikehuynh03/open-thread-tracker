import Foundation
import TrackerCore

// The threads as the app would show them, for checking against the real Mac. It reads nothing the app saved and writes nothing,
// so a session he has already opened can still say "not opened yet".
let claude = URL(filePath: NSHomeDirectory()).appending(path: ".claude")
let now = Date.now
#if os(macOS)
let hasOrca = try runCommand("/usr/bin/pgrep", ["-x", "Orca"], timeout: 5).status == 0
let orca = OrcaCLI()
#else
let hasOrca = orcaProgram() != nil
let orca = OrcaCLI(beside: { orcaProgram()?.program })
#endif
let t3 = T3Threads(home: T3Threads.home).all()
let (live, worktrees, running, closedInT3) = try liveSessions(orca: hasOrca ? orca : nil, claudeSessionsFolder: claude.appending(path: "sessions"), t3: t3, now: now, process: claudeProcess)
let read = try transcriptFiles(in: claude.appending(path: "projects"), changedSince: now.addingTimeInterval(-60 * 24 * 3600))
    .files.map { (id: $0.deletingPathExtension().lastPathComponent, read: try readFacts($0, after: nil, from: 0)) }
let open = Set(live.map(\.sessionID))
let untold = Set(running.values).subtracting(open).subtracting(closedInT3)
let facts = read.compactMap(\.read.facts).filter { !untold.contains($0.sessionID) && (!$0.isInT3 || t3[$0.sessionID] != nil || open.contains($0.sessionID)) }
let clears = Dictionary(read.compactMap { one in one.read.clear.map { (one.id, $0) } }) { first, _ in first }

let start = ContinuousClock.now
let threads = buildThreads(facts: facts, live: live, worktrees: worktrees, saved: Saved(), clears: clears, now: now)
let took = ContinuousClock.now - start

// Only open tabs have a status line here. Those of closed ones are among what the app saved.
let lines = Saved(statusLine: Dictionary(live.compactMap { one in one.statusLine.map { (one.sessionID, $0) } }) { first, _ in first })
let lavish = LavishProjects(file: URL.homeDirectory.appending(path: ".lavish-axi/projects.json"))
var lavishPages = LavishPages(state: URL.homeDirectory.appending(path: ".lavish-axi/state.json"))
let page = pageState(threads: threads, worktrees: hasOrca ? worktrees : nil, saved: lines, pictures: [:], projects: lavish.projects(for: threads),
                     here: worktrees.first(where: \.isActive)?.project, openPages: lavishPages.open(), now: now)
if CommandLine.arguments.contains("--json") {
    print(String(decoding: try JSONEncoder().encode(page), as: UTF8.self))
    exit(0)
}

for (thread, shown) in zip(threads, page.threads) {
    print("\(thread.state)  [\(thread.project)]  \(thread.name)\n    title: \(shown.title)\n    line:  \(shown.sessions.last?.line ?? "(none)")")
    for session in thread.sessions {
        let id = session.facts.sessionID.prefix(8)
        let place = session.live.map { "\($0.status.rawValue)\($0.isFront ? ", front" : ""), \($0.otherApp.map { "in \($0.name)" } ?? "tab \($0.tabName ?? "(no name)")")" } ?? "closed"
        let reason = switch (session.state, session.facts.openReply?.forYou) {
        case _ where session.isAtMenu: "  <- a menu is open (\(session.live?.waitingFor ?? "no reason given"))"
        case (.needsYou, .ask(_, let answers)): "  <- asks (\(answers.count) answers)"
        case (.stopped, _) where session.facts.openReply == nil: "  <- stopped without answering his last message, not opened yet"
        case (.stopped, _): "  <- stopped without the line, not opened yet"
        default: ""
        }
        print("    \(session.number.map { "#\($0)" } ?? "#-")  \(id)  \(session.state)  \(session.facts.lastMessageAt.formatted(date: .abbreviated, time: .shortened))  \(place)\(reason)")
    }
}
print("\n\(threads.count) threads, \(needsYouCount(threads)) need him, \(live.count) sessions open, \(facts.count) read, built in \(took)")
let shown = Set(threads.flatMap(\.sessions).map(\.facts.sessionID))
for session in live where !shown.contains(session.sessionID) { print("open but not shown: \(session.sessionID) \(session.tabName ?? "")") }
