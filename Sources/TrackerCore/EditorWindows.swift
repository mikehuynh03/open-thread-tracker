// Elsewhere the desktop app asks the windows itself.
#if os(macOS)
import Darwin
import Foundation

/// The windows of VS Code and its relatives that run the extension in `editors/vscode`. Each listens on a socket in `folder`.
public struct EditorWindows: Sendable {
    public struct Window: Decodable, Equatable, Sendable {
        let ok: Bool
        /// The folder or workspace file it has open. Opening that again brings the window forward.
        public let open: String?
    }
    private let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// Shows the terminal that one of these processes runs in. Nil when no window has it.
    public func show(_ processes: [Int32], in app: URL) -> Window? {
        struct Request: Encodable { let show: [Int32], app: String }
        return try? ask(Request(show: processes, app: app.path), mayRetry: true)
    }

    /// Resumes the session in a window of `app` that has `folder` open. Nil when there is none.
    public func resume(_ sessionID: String, folder: String, in app: URL) throws -> Window? {
        struct Request: Encodable { let resume, folder, app: String }
        return try ask(Request(resume: sessionID, folder: folder, app: app.path))
    }

    private func ask(_ request: some Encodable, mayRetry: Bool = false) throws -> Window? {
        guard isPrivate(folder.path, type: S_IFDIR),
              let line = try? JSONEncoder().encode(request) + Data("\n".utf8),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        for name in names.sorted() where name.wholeMatch(of: #/[0-9]+\.sock/#) != nil {
            let path = folder.appending(path: name).path
            guard isPrivate(path, type: S_IFSOCK), let reply = exchange(line, with: path) else { continue }
            // After a full write, only an explicit refusal makes it safe to try another window.
            guard let window = try? JSONDecoder().decode(Window.self, from: reply) else {
                if mayRetry { continue }
                throw ActionError.notConfirmed
            }
            if window.ok { return window }
        }
        return nil
    }
}

private func isPrivate(_ path: String, type: mode_t) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0 && info.st_uid == getuid() && info.st_mode & 0o077 == 0 && info.st_mode & S_IFMT == type
}

/// Nil means the request never made it to the window.
private func exchange(_ line: Data, with path: String) -> Data? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

    let connection = socket(AF_UNIX, SOCK_STREAM, 0)
    guard connection >= 0 else { return nil }
    defer { close(connection) }
    var on: Int32 = 1
    guard setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0,
          fcntl(connection, F_SETFL, O_NONBLOCK) == 0 else { return nil }
    let deadline = ProcessInfo.processInfo.systemUptime + 2
    func ready(_ event: Int32) -> Bool {
        var descriptor = pollfd(fd: connection, events: Int16(event), revents: 0)
        let left = deadline - ProcessInfo.processInfo.systemUptime
        return left > 0 && poll(&descriptor, 1, Int32(left * 1000)) == 1
    }
    let isConnected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(connection, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
    }
    var user = uid_t(), group = gid_t()
    guard isConnected || errno == EINPROGRESS && ready(POLLOUT),
          getpeereid(connection, &user, &group) == 0, user == getuid(),
          line.withUnsafeBytes({ send(connection, $0.baseAddress, $0.count, 0) }) == line.count else { return nil }

    var reply = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while reply.count < 64 * 1024 && ready(POLLIN) {
        let count = recv(connection, &chunk, chunk.count, 0)
        if count <= 0 { break }
        reply += chunk[..<count]
        if reply.last == 10 { return reply }
    }
    return Data()
}
#endif
