#if os(macOS)
import CryptoKit
#endif
import Foundation

/// Lavish's own list of its pages. Read only.
public struct LavishPages {
    private struct State: Decodable {
        struct Page: Decodable { let file, status: String? }
        let sessions: [String: Page]
    }
    private let file: URL
    private var stamp: Refresher.Stamp?
    private var pages: Set<String> = []

    public init(state: URL) { file = state }

    /// The files of the pages that haven't ended.
    public mutating func open() -> Set<String> {
        let stamp = Refresher.Stamp(file)
        if stamp != self.stamp {
            let state = try? JSONDecoder().decode(State.self, from: Data(contentsOf: file))
            pages = Set(state?.sessions.values.filter { $0.status != "ended" }.compactMap { $0.file.map(plainPath) } ?? [])
            self.stamp = stamp
        }
        return pages
    }
}

/// The session's latest page that is still open. Without one, that of the newest other session of its thread:
/// after a handoff the new session hasn't touched the page yet.
func lavishPage(of session: Session, in thread: SessionThread, open: Set<String>) -> String? {
    ([session] + thread.sessions.reversed()).lazy.compactMap { $0.facts.pages.last(where: open.contains) }.first
}

#if os(macOS)
/// Where Lavish serves a page's file. A missing package must never trigger a registry lookup or install.
public func lavishAddress(of file: String) throws -> String {
    try lavishAddress(of: file, port: 4387, command: ["npx", "--offline", "--no", "lavish-axi"])
}

func lavishAddress(of file: String, port: Int, command: [String]) throws -> String {
    if try runCommand("/usr/bin/nc", ["-z", "127.0.0.1", "\(port)"], timeout: 5).status != 0 {
        let path = "PATH=\(NSHomeDirectory())/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin"
        guard try runCommand("/usr/bin/env", [path] + command + [file, "--no-open"], timeout: 30).status == 0 else { throw ActionError.pageNotOpened }
    }
    let key = SHA256.hash(data: Data(file.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    return "http://127.0.0.1:\(port)/session/\(key)"
}
#else
/// The desktop app has its own way there, and `Actions` gets that.
public func lavishAddress(of file: String) throws -> String { throw ActionError.pageNotOpened }
#endif
