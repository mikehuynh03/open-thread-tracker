import Foundation

/// Words that don't say what a session is about: small ones, those of the work itself, and replies.
private let emptyWords = Set("""
    a an the and or of for to in on with from by at is it my your \
    handoff handover plan build worktree session step steps part phase round next continue resume start test fix fixes project \
    ok okay yes yep no done almost thanks go good ready hi hello please sure now
    """.split(separator: " ").map(String.init))

/// What the page calls a thread: the newest title of its last three sessions that says more than its name, else that name.
func title(of thread: SessionThread) -> String {
    let numbered = thread.sessions.filter(\.saysItsNumber)
    let asked = numbered.isEmpty ? thread.sessions.suffix(1) : numbered.suffix(3)
    if let title = asked.reversed().lazy.compactMap({ ownTitle(of: $0, in: thread) }).first { return title }
    let name = thread.name.contains(" ") ? thread.name : thread.name.replacing("-", with: " ")
    return name.prefix(1).uppercased() + name.dropFirst()
}

/// The session's title, if two of its words are new next to the names of the thread and the project.
func ownTitle(of session: Session, in thread: SessionThread) -> String? {
    guard let title = session.facts.title?.trimmingCharacters(in: .whitespacesAndNewlines), title.contains(" ") else { return nil }
    let known = emptyWords.union(words(thread.name)).union(words(thread.project))
    return words(title).count { !known.contains($0) && !$0.contains(where: \.isNumber) } >= 2 ? title : nil
}

/// Where the thread stopped, or its name when nothing says so and the title is another.
func line(of thread: SessionThread, title: String, _ saved: Saved) -> String? {
    thread.sessions.last.flatMap { statusLine(of: $0, saved) } ?? (words(title) == words(thread.name) ? nil : filled(thread.name))
}

func statusLine(of session: Session, _ saved: Saved) -> String? {
    // What Claude writes there while only a command of its own still runs.
    saved.statusLine[session.facts.sessionID].flatMap { $0.wholeMatch(of: #/\d+ shells? still running/#) == nil ? filled($0) : nil }
}

func filled(_ text: String) -> String? { text.allSatisfy(\.isWhitespace) ? nil : text }

private func words(_ text: String) -> [String] {
    text.lowercased().matches(of: #/[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)?/#).map { String($0.0) }
}
