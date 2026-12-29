import AppKit
import TrackerCore

/// Reaches the sessions outside Orca. No app lets another one do more than this without the permission to control the whole Mac.
struct MacApps: OtherApps {
    let editors: EditorWindows

    func show(_ place: OtherApp, folder: String) async throws {
        // T3 Code can run without its app, and then the link belongs to whatever opens such links here.
        if let link = place.link, place.app == nil {
            try await NSWorkspace.shared.open(link, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        guard let app = place.app else { throw ActionError.unknownApp }
        if let link = place.link { return try await open(link, in: app) }
        if let window = await offMain({ editors.show(place.parents, in: app) }) { return try await raise(app, at: window.open) }
        // Zed goes to the window that has the folder open. Others would open a new one.
        let zed = Bundle(url: app)?.bundleIdentifier?.hasPrefix("dev.zed.") == true
        try await raise(app, at: zed && folder.hasPrefix("/") ? folder : nil)
    }

    func resume(_ sessionID: String, command: String, folder: String, in app: URL?) async throws -> Bool {
        if let app, let window = try await offMain({ Result { try editors.resume(sessionID, folder: folder, in: app) } }).get() {
            do { try await raise(app, at: window.open) } catch { throw ActionError.notShown }
            return true
        }
        let copied = await MainActor.run {
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(command, forType: .string)
        }
        guard copied else { throw ActionError.copyFailed }
        if let app { try? await raise(app, at: nil) }
        return false
    }

    func browse(_ address: String) async throws {
        guard let url = URL(string: address) else { throw ActionError.pageNotOpened }
        try await NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func raise(_ app: URL, at folder: String?) async throws {
        if let folder, folder.hasPrefix("/") { return try await open(URL(filePath: folder), in: app) }
        try await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    private func open(_ url: URL, in app: URL) async throws {
        try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// A window that hangs takes 2 seconds to give up on.
    private func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) } }
    }
}
