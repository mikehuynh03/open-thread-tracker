import Foundation

/// A way to hand an answer to a session outside Orca without typing into its terminal.
public protocol AnswerRoute: Sendable {
    /// The sessions among `live` that can take an answer this way right now, each with its target: the exact place and moment an answer would go to.
    /// The card keeps the target, and an answer goes nowhere else. Every pass asks, so it has to be quick, and in doubt a session is left out.
    func ready(among live: [Live]) -> [String: String]
    /// Hands `text` over as his next message, or throws without having sent anything.
    /// `notConfirmed` is the one error that says it may have been sent all the same.
    /// `recheck` throws when `reply` is no longer the last thing said there, or when the session isn't idle. The route calls it once it has made sure of `target`, and before it sends.
    func send(_ text: String, to live: Live, target: String, reply: Reply, recheck: @Sendable () async throws -> Void) async throws
}

public struct AnswerRoutes: Sendable {
    private let routes: [any AnswerRoute]

    public init(_ routes: [any AnswerRoute] = []) { self.routes = routes }

    /// An Orca pane has its own delivery path. Only T3 can address a Codex thread outside Orca.
    public func ready(among live: [Live]) -> [String: String] {
        let others = live.filter { $0.orca == nil && ($0.isClaudes || $0.codexNativeID != nil) }
        return others.isEmpty ? [:] : routes.reduce(into: [:]) { $0.merge($1.ready(among: others)) { first, _ in first } }
    }

    /// The route that still reaches `target`, or nil when the session went on or moved since the card was drawn.
    func route(to live: Live, target: String) -> (any AnswerRoute)? {
        live.orca == nil && (live.isClaudes || live.codexNativeID != nil) ? routes.first { $0.ready(among: [live])[live.sessionID] == target } : nil
    }
}
