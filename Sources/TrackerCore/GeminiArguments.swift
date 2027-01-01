import Foundation

/// What a Gemini CLI was started with, read by the rules of its own parser (yargs).
struct GeminiArguments: Equatable {
    enum Resume: Equatable {
        case latest
        case id(String)
        /// A number in a list that has changed since, or a file from anywhere.
        case unclear
    }

    private(set) var isInteractive = true
    private(set) var resume: Resume?

    private static let withValue: Set = ["model", "m", "prompt-interactive", "i", "approval-mode", "policy", "admin-policy", "allowed-mcp-server-names", "allowed-tools",
                                         "extensions", "e", "include-directories", "output-format", "o", "fake-responses", "fake-responses-non-strict", "record-responses",
                                         "session-id", "session-file", "prompt", "p", "delete-session"]
    private static let withOptionalValue: Set = ["resume", "r", "worktree", "w"]
    /// Nobody sits in front of these, or they only print something and end.
    private static let ending: Set = ["prompt", "p", "acp", "experimental-acp", "list-extensions", "l", "list-models", "list-sessions", "delete-session",
                                      "version", "v", "help", "h"]
    private static let commands: Set = ["mcp", "extensions", "extension", "skills", "skill", "hooks", "hook", "gemma", "models"]

    /// `arguments` are those after the program or its script.
    init(_ arguments: [String]) {
        var left = arguments[...]
        var hasWord = false
        while let one = left.popFirst() {
            if one == "--" { break }
            guard one.hasPrefix("-"), one != "-" else {
                if !hasWord, Self.commands.contains(one) { isInteractive = false }
                hasWord = true
                continue
            }
            let parts = one.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            var name = String(parts[0].drop { $0 == "-" }), value = parts.count > 1 ? parts[1] : nil
            if one.hasPrefix("--") {
                name = name.reduce(into: "") { $0 += $1.isUppercase ? "-" + $1.lowercased() : String($1) }
            } else {
                // `-yp` is `-y -p`, and `-mpro` is `-m pro`.
                while name.count > 1 {
                    let first = String(name.removeFirst())
                    if Self.withValue.contains(first) || Self.withOptionalValue.contains(first) {
                        (name, value) = (first, name + (value.map { "=" + $0 } ?? ""))
                    } else {
                        take(first, nil)
                    }
                }
            }
            if value == nil, let next = left.first {
                let isValue = Self.withValue.contains(name) || (Self.withOptionalValue.contains(name) ? !next.hasPrefix("-") : ["true", "false"].contains(next))
                if isValue { value = left.removeFirst() }
            }
            take(name, value)
        }
    }

    private mutating func take(_ name: String, _ value: String?) {
        if Self.ending.contains(name), value != "false" || Self.withValue.contains(name) { isInteractive = false }
        switch name {
        case "resume", "r":
            let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            resume = value.isEmpty || value == "latest" ? .latest : GeminiSessions.isValidID(value) ? .id(value) : .unclear
        case "session-file": resume = .unclear
        default: break
        }
    }

    /// The arguments behind the program, or behind the script when an interpreter runs it.
    static func own(of arguments: [String]) -> [String] {
        let program = arguments.first.map(plainPath)?.split(separator: "/").last?.lowercased() ?? ""
        let rest = arguments.dropFirst()
        guard ["node", "node.exe", "bun", "bun.exe", "deno", "deno.exe"].contains(program) else { return Array(rest) }
        return Array(rest.drop { $0.hasPrefix("-") }.dropFirst())
    }
}
