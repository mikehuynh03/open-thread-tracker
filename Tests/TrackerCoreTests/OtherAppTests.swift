import Foundation
import Testing
@testable import TrackerCore

#if os(macOS)
@Test(arguments: [
    (["/bin/zsh", "/Applications/Zed.app/Contents/MacOS/zed"], "/Applications/Zed.app"),
    (["/bin/zsh", "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper.app/Contents/MacOS/Cursor Helper", "/Applications/Cursor.app/Contents/MacOS/Cursor"], "/Applications/Cursor.app"),
    (["/bin/zsh", "/usr/bin/login", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"], "/System/Applications/Utilities/Terminal.app"),
    // A helper alone still names the app it is in.
    (["/bin/zsh", "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper.app/Contents/MacOS/Cursor Helper"], "/Applications/Cursor.app"),
    (["/bin/zsh", "/Applications/Zed.app/Contents/MacOS/zed", "/Applications/Orca.app/Contents/MacOS/Orca"], "/Applications/Zed.app"),
])
func theAppIsTheOutermostOneAround(programs: [String], app: String) {
    #expect(appAround(programs)?.path == app)
}
#endif

#if os(macOS)
@Test func tmuxHasNoAppAround() {
    #expect(appAround(["/bin/zsh", "/opt/homebrew/bin/tmux"]) == nil)
    #expect(appAround([]) == nil)
    #expect(OtherApp(app: nil).name == "")
    #expect(OtherApp(app: URL(filePath: "/Applications/Visual Studio Code.app")).name == "Visual Studio Code")
}
#endif

@Test func onlyWarpsOwnLinkIsTaken() {
    let id = String(repeating: "0a", count: 16)
    #expect(warpLink("warp://session/\(id)")?.absoluteString == "warp://session/\(id)")
    #expect(warpLink("warppreview://session/\(id)") != nil)
    #expect(warpLink("warpother://session/\(id)") == nil)
    for text in [nil, "", "file:///etc/passwd", "https://session/\(id)", "warp://action/new_tab?path=/", "warp://session/\(id)?x=1", "warp://session/\(id)\n"] {
        #expect(warpLink(text) == nil)
    }
}

@Test func theParentsOfThisProcessLeadUpwards() {
    let around = parents(of: ProcessInfo.processInfo.processIdentifier)
    #if !os(Windows)
    #expect(around.first?.pid == getppid())
    #endif
    #expect(around.allSatisfy { $0.pid > 1 })
    #expect(around.first.map { isAbsolute($0.program) } == true)
}

#if os(macOS)
@Test func anEditorThatTookTheCommandAndDisconnectedIsNotARefusal() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: String(UUID().uuidString.prefix(7)))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appending(path: "1.sock").path
    var address = sockaddr_un()
    try #require(path.utf8.count < MemoryLayout.size(ofValue: address.sun_path))
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(server) }
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    try #require(bound == 0 && chmod(path, 0o600) == 0 && listen(server, 1) == 0)
    Thread.detachNewThread {
        let client = accept(server, nil, nil)
        var bytes = [UInt8](repeating: 0, count: 1024)
        _ = recv(client, &bytes, bytes.count, 0)
        close(client)
    }
    let editors = EditorWindows(folder: folder)
    #expect(throws: ActionError.notConfirmed) {
        try editors.resume("11111111-aaaa-4bbb-8ccc-000000000001", folder: "/garden", in: URL(filePath: "/Applications/Code.app"))
    }
}
#endif
