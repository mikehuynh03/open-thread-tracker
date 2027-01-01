import Foundation

/// What a command line says about the session in an OpenCode. `arguments` come after the program, and after the script when an interpreter runs it.
struct OpenCodeArguments: Equatable {
    var isInteractive = true
    /// It shows the sessions of a server, which can be in any folder.
    var isAttached = false
    /// The one it opened with. He may have gone to another since.
    var sessionID: String?

    private static let withValue: Set = ["--log-level", "--port", "--hostname", "--mdns-domain", "--cors", "--model", "-m", "--session", "-s", "--prompt", "--agent", "--replay-limit",
                                         "--command", "--format", "--file", "-f", "--title", "--attach", "--password", "-p", "--username", "-u", "--dir", "--variant"]
    /// Everything but `attach`, `run` and a project's folder, which is what OpenCode takes any other word for.
    private static let commands: Set = ["completion", "acp", "mcp", "debug", "providers", "auth", "agent", "upgrade", "uninstall", "serve", "web", "models", "stats", "export", "import",
                                        "github", "pr", "session", "plugin", "plug", "db", "generate", "console"]

    init(_ arguments: [String]) {
        var words: [String] = [], options: Set<String> = []
        var isFork = false
        var index = 0
        while index < arguments.count {
            let one = arguments[index]
            index += 1
            if one == "--" {
                words += arguments[index...]
                break
            }
            guard one.hasPrefix("-"), one.count > 1 else {
                words.append(one)
                continue
            }
            var name = one, value: String?
            if let equals = one.firstIndex(of: "=") {
                (name, value) = (String(one[..<equals]), String(one[one.index(after: equals)...]))
            } else if !one.hasPrefix("--"), one.count > 2, Self.withValue.contains(String(one.prefix(2))) {
                (name, value) = (String(one.prefix(2)), String(one.dropFirst(2)))
            } else if Self.withValue.contains(one), index < arguments.count {
                value = arguments[index]
                index += 1
            }
            if name == "--session" || name == "-s" { sessionID = value }
            if value == "false" { continue }
            if name == "--fork" { isFork = true }
            options.insert(name)
        }
        // A fork is a new session, which only the log can name.
        if isFork || sessionID.map(OpenCodeSessions.isValidID) != true { sessionID = nil }
        isAttached = words.first == "attach" || options.contains("--attach")
        let isHelp = !options.isDisjoint(with: ["--help", "-h", "--version", "-v"])
        let isRun = words.first == "run" && options.isDisjoint(with: ["--interactive", "-i"])
        isInteractive = !isHelp && !isRun && !(words.first.map(Self.commands.contains) ?? false)
    }

    /// From a whole command line, as a process has it.
    init(of one: AgentProcess) {
        let program = one.arguments.first.flatMap { folders(in: $0).last?.lowercased() } ?? ""
        let isScript = ["node", "bun", "deno"].contains { program == $0 || program == $0 + ".exe" }
        let rest = one.arguments.dropFirst()
        self.init(Array(isScript ? rest.drop { $0.hasPrefix("-") }.dropFirst() : rest))
    }
}
