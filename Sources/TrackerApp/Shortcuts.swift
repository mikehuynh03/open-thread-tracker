import Carbon
import os
import TrackerCore

private let log = Logger(subsystem: "io.github.mikehuynh03.open-thread-tracker", category: "popup")
private let codes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3]

/// Control+Option+1 to 3, taken from whatever app he is in while a card has buttons for them. macOS asks for no permission for this.
/// Option alone with a digit types `#`, `@` or `|` on many layouts.
/// It has to stay for as long as the app runs, because the handler keeps no reference of its own.
@MainActor
final class Shortcuts {
    /// `n` from 1, and the card the shortcuts were taken for.
    var onPress: (_ n: Int, _ card: Int) -> Void = { _, _ in }
    private var isListening = false
    private var timer: Timer?
    private var keys = ShortcutKeys<EventHotKeyRef>(register: { n, id in
        var key: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(codes[n - 1]), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x54524b31, id: id), GetApplicationEventTarget(), 0, &key)
        // The buttons still take clicks.
        if status != noErr { log.error("Control+Option+\(n) refused: \(status)") }
        return key
    }, unregister: { UnregisterEventHotKey($0) }, isDown: { n in
        // Once Control or Option is up, macOS can only repeat what the rest types, after a hold of half a second. We never took that, so the shortcut can go back.
        CGEventSource.flagsState(.combinedSessionState).contains([.maskControl, .maskAlternate])
            && CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(codes[n - 1]))
    })

    init() {
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, shortcuts in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard let shortcuts else { return noErr }
            let (id, isDown, me) = (key.id, GetEventKind(event) == UInt32(kEventHotKeyPressed), Unmanaged<Shortcuts>.fromOpaque(shortcuts).takeUnretainedValue())
            MainActor.assumeIsolated { me.hear(id, isDown: isDown) }
            return noErr
        }, kinds.count, kinds, Unmanaged.passUnretained(self).toOpaque(), nil)
        isListening = status == noErr
        if !isListening { log.error("no shortcuts, the handler was refused: \(status)") }
    }

    /// Control+Option+1 up to Control+Option+`count`, at most 3. 0 gives all back, a key he holds down once it comes up.
    func take(_ count: Int, for card: Int) {
        // Or the keys would be gone from his app, and nothing would hear them.
        guard isListening else { return }
        keys.take(count, for: card)
        watch()
    }

    private func hear(_ id: UInt32, isDown: Bool) {
        if isDown {
            if let press = keys.pressed(id) { onPress(press.n, press.card) }
        } else {
            keys.released(id)
        }
        watch()
    }

    private func watch() {
        guard keys.isWaiting else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.keys.check()
                self?.watch()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
