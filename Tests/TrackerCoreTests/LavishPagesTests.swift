import Foundation
import Testing
@testable import TrackerCore

private struct Desk {
    let file = FileManager.default.temporaryDirectory.appending(path: "tracker-lavish-\(UUID().uuidString).json")

    func write(_ text: String, at second: Double = 0) throws {
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_772_442_000 + second)], ofItemAtPath: file.path)
    }
}

@Test func onlyPagesThatHaveNotEndedAreOpen() throws {
    let desk = Desk()
    try desk.write(#"{"sessions":{"1":{"file":"/g/a.html","status":"open"},"2":{"file":"/g/b.html","status":"ended"},"3":{"file":"/g/c.html","status":"feedback","chat":[{"text":"x"}]}}}"#)
    var pages = LavishPages(state: desk.file)
    #expect(pages.open() == ["/g/a.html", "/g/c.html"])
}

@Test func lavishsFileIsReadAgainOnlyWhenItChanged() throws {
    let desk = Desk()
    try desk.write(#"{"sessions":{"1":{"file":"/g/a.html","status":"open"}}}"#)
    var pages = LavishPages(state: desk.file)
    #expect(pages.open() == ["/g/a.html"])
    // The same size and date, so nobody can tell without reading it.
    try desk.write(#"{"sessions":{"1":{"file":"/g/b.html","status":"open"}}}"#)
    #expect(pages.open() == ["/g/a.html"])
    try desk.write(#"{"sessions":{"1":{"file":"/g/b.html","status":"open"}}}"#, at: 1)
    #expect(pages.open() == ["/g/b.html"])
}

@Test func aMissingOrBrokenFileHasNoPages() throws {
    let desk = Desk()
    var pages = LavishPages(state: desk.file)
    #expect(pages.open() == [])
    try desk.write("{\"sessions\":")
    #expect(pages.open() == [])
    try desk.write(#"{"sessions":{"1":{"file":"/g/a.html","status":"open"}}}"#, at: 1)
    #expect(pages.open() == ["/g/a.html"])
    try FileManager.default.removeItem(at: desk.file)
    #expect(pages.open() == [])
}

#if os(macOS)
/// Stands in for `lx.sh`: writes down its arguments and its PATH, one per line.
private func script(exit: Int = 0) throws -> String {
    let path = FileManager.default.temporaryDirectory.appending(path: "tracker-lx-\(UUID().uuidString)").path
    try "printf '%s\\n' \"$@\" \"$PATH\" > \"$0.args\"\nexit \(exit)\n".write(toFile: path, atomically: true, encoding: .utf8)
    return path
}

private func ran(_ script: String) -> [Substring]? {
    (try? String(contentsOfFile: script + ".args", encoding: .utf8))?.split(separator: "\n")
}

/// Calls `work` with a port something listens on, then gives that port back with nobody on it.
private func withListener(_ work: (Int) throws -> Void) throws -> Int {
    let handle = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let isOn = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(handle, $0, size) == 0 && listen(handle, 5) == 0 && getsockname(handle, $0, &size) == 0 }
    }
    try #require(isOn)
    defer { close(handle) }
    let port = Int(UInt16(bigEndian: address.sin_port))
    try work(port)
    return port
}

@Test func lavishIsStartedOnlyWhenItIsAsleep() throws {
    let awake = try script(), asleep = try script()
    let free = try withListener { port in
        let address = try lavishAddress(of: "/g/beds.html", port: port, command: ["bash", awake])
        #expect(address == "http://127.0.0.1:\(port)/session/72efe883db655fac")
    }
    #expect(ran(awake) == nil)
    #expect(try lavishAddress(of: "/g/beds.html", port: free, command: ["bash", asleep]) == "http://127.0.0.1:\(free)/session/72efe883db655fac")
    #expect(ran(asleep)?.prefix(2) == ["/g/beds.html", "--no-open"])
    // Where node and npx are.
    #expect(ran(asleep)?.last?.split(separator: ":").contains("/opt/homebrew/bin") == true)
    let broken = try script(exit: 1)
    #expect(throws: (any Error).self) { try lavishAddress(of: "/g/beds.html", port: free, command: ["bash", broken]) }
}
#endif
