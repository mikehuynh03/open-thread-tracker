import CoreAudio
import CoreGraphics
import CoreMediaIO
import Foundation
import TrackerCore

/// The moments in which no card opens by itself. None of this needs a permission. What can't be told counts as not quiet.
enum Quiet {
    enum Reason: String, Sendable { case microphone, camera, game, screen }

    /// Not on the main thread: CoreAudio can hang while a headset connects.
    nonisolated static func reason(front: URL?) -> Reason? {
        // The ones that can hang come last.
        if isScreenOff { return .screen }
        if let front, isGame(front, category: { Bundle(url: $0)?.infoDictionary?["LSApplicationCategoryType"] as? String }) { return .game }
        if isMicrophoneInUse { return .microphone }
        return isCameraInUse ? .camera : nil
    }

    /// Locked, or every screen asleep, or none there at all.
    private nonisolated static var isScreenOff: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true { return true }
        var screens = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(screens.count), &screens, &count) == .success else { return false }
        return screens.prefix(Int(count)).allSatisfy { CGDisplayIsAsleep($0) != 0 }
    }

    private nonisolated static var isMicrophoneInUse: Bool {
        func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var all = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &all, 0, nil, &size) == noErr else { return false }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyData(system, &all, 0, nil, &size, &devices) == noErr else { return false }
        return devices.contains { device in
            // Speakers run too, while he listens to music.
            var inputs = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput), inputSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &inputs, 0, nil, &inputSize) == noErr, inputSize > 0 else { return false }
            var running = address(kAudioDevicePropertyDeviceIsRunningSomewhere), isRunning: UInt32 = 0
            var length = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(device, &running, 0, nil, &length, &isRunning) == noErr && isRunning != 0
        }
    }

    private nonisolated static var isCameraInUse: Bool {
        func address(_ selector: Int) -> CMIOObjectPropertyAddress {
            CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                      mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        }
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var all = address(kCMIOHardwarePropertyDevices), size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &all, 0, nil, &size) == noErr else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.stride)
        guard CMIOObjectGetPropertyData(system, &all, 0, nil, size, &used, &devices) == noErr else { return false }
        return devices.contains { device in
            var running = address(kCMIODevicePropertyDeviceIsRunningSomewhere), isRunning: UInt32 = 0
            return CMIOObjectGetPropertyData(device, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &isRunning) == noErr && isRunning != 0
        }
    }
}
