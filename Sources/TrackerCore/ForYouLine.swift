import Foundation

public enum ForYou: Equatable, Sendable {
    case ask(question: String, answers: [String])
    case nothing
}

/// Reads the "For you" line that ends a reply. Only the last non-blank line counts.
public func parseForYou(_ reply: String) -> ForYou? {
    let lines = reply.components(separatedBy: .newlines)
    guard let last = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
    var line = last.trimmingCharacters(in: .whitespaces)
    if line.count > 2, line.hasPrefix("`"), line.hasSuffix("`") {
        line = String(line.dropFirst().dropLast())
    }
    let bold = line.hasPrefix("**")
    if bold { line.removeFirst(2) }
    guard let label = line.range(of: "For you:", options: [.anchored, .caseInsensitive]) else { return nil }
    var body = line[label.upperBound...].trimmingCharacters(in: .whitespaces)
    if body.hasPrefix("**") {
        body.removeFirst(2)
    } else if bold, body.hasSuffix("**") {
        body.removeLast(2)
    }
    body = body.trimmingCharacters(in: .whitespaces)
    guard !body.isEmpty else { return nil }
    if body.lowercased() == "nothing" || body.lowercased() == "nothing." { return .nothing }

    guard body.hasSuffix(")"), let open = matchingOpen(body) else {
        return .ask(question: body, answers: [])
    }
    let inside = body[body.index(after: open)..<body.index(before: body.endIndex)]
    guard inside.contains(" / ") else { return .ask(question: body, answers: []) }
    let question = body[..<open].trimmingCharacters(in: .whitespaces)
    guard !question.isEmpty else { return nil }
    let answers = inside.components(separatedBy: " / ")
        .map(unwrapMarks)
        .filter { !$0.isEmpty }
    return .ask(question: question, answers: Array(answers.prefix(3)))
}

/// The "(" that pairs with the final ")", so answers may hold brackets of their own.
private func matchingOpen(_ text: String) -> String.Index? {
    var depth = 0
    var index = text.endIndex
    while index > text.startIndex {
        index = text.index(before: index)
        if text[index] == ")" {
            depth += 1
        } else if text[index] == "(" {
            depth -= 1
            if depth == 0 { return index }
        }
    }
    return nil
}

/// Answers may be wrapped in bold or backticks; the wrapping is not part of the answer.
private func unwrapMarks(_ text: String) -> String {
    var answer = text.trimmingCharacters(in: .whitespaces)
    for mark in ["**", "`"] where answer.count > 2 * mark.count && answer.hasPrefix(mark) && answer.hasSuffix(mark) {
        answer = String(answer.dropFirst(mark.count).dropLast(mark.count)).trimmingCharacters(in: .whitespaces)
    }
    return answer
}
