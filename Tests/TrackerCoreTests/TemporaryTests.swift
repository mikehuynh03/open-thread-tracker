#if os(Windows)
import Foundation
import Synchronization
import Testing
@testable import TrackerCore

/// Temporary: how often does Windows refuse to put a new file in the place of the old one?
@Test func savesOnWindows() throws {
    let failures = Mutex<[String]>([])
    DispatchQueue.concurrentPerform(iterations: 8) { one in
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "tracker-\(UUID().uuidString)"))
        for count in 0..<250 {
            do { try store.save(Saved(seenAt: ["a": Date(timeIntervalSince1970: Double(count))])) } catch { failures.withLock { $0.append("\(one)/\(count): \(error)") } }
        }
    }
    let all = failures.withLock { $0 }
    print("SAVES: \(all.count) of 2000 failed", all.prefix(5))
}
#endif
