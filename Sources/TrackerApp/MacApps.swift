import AppKit
import TrackerCore

/// Reaches the sessions outside Orca. No app lets another one do more than this without the permission to control the whole Mac.
struct MacApps: OtherApps {
    let editors: EditorWindows
    let spaces: SpaceJump

    /// The icon of the app a session runs in, as a small PNG.
    static func icon(of place: OtherApp) -> Data? {
        // T3 Code's sessions carry no app of their own, so it is the one that opens such links.
        let opener = place.link.flatMap { $0.scheme == "t3code" ? NSWorkspace.shared.urlForApplication(toOpen: $0) : nil }
        // For an app that is gone macOS gives a blank document, which says less than the name alone.
        guard let app = opener ?? place.app, FileManager.default.fileExists(atPath: app.path) else { return nil }
        // Small enough for the pictures folder, and still sharp on the card.
        var box = CGRect(x: 0, y: 0, width: 64, height: 64)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = NSWorkspace.shared.icon(forFile: app.path).cgImage(forProposedRect: &box, context: nil, hints: nil) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    func show(_ place: OtherApp, folder: String) async throws {
        // T3 Code can run without its app, and then the link belongs to whatever opens such links here.
        if let link = place.link, place.app == nil {
            return try await spaces.bring(NSWorkspace.shared.urlForApplication(toOpen: link)) {
                try await NSWorkspace.shared.open(link, configuration: NSWorkspace.OpenConfiguration())
            }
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
            do { try await raise(app, at: window.open) } catch let error as ActionError { throw error } catch { throw ActionError.notShown }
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
        try await spaces.bring(app) { try await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
    }

    private func open(_ url: URL, in app: URL) async throws {
        try await spaces.bring(app) { try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
    }

    /// A window that hangs takes 2 seconds to give up on.
    private func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) } }
    }
}
