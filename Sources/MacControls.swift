import AppKit
import AudioToolbox
import CoreAudio

/// Volume, music and brightness.
enum MacControls {
    static let actions = ["volume_up", "volume_down", "set_volume", "mute", "unmute", "play_pause", "next_track",
                          "previous_track", "brightness_up", "brightness_down"]

    static func run(_ action: String, value: Int?) -> Tools.Reply {
        switch action {
        case "volume_up": return change { min(1, $0 + Float32(value ?? 15) / 100) }
        case "volume_down": return change { max(0, $0 - Float32(value ?? 15) / 100) }
        case "set_volume":
            guard let value, (0...100).contains(value) else { return Tools.Reply(ok: false, text: "Volume goes from 0 to 100.") }
            return change { _ in Float32(value) / 100 }
        case "mute", "unmute":
            return set(kAudioDevicePropertyMute, UInt32(action == "mute" ? 1 : 0))
                ? Tools.Reply(ok: true, text: action == "mute" ? "Muted." : "Unmuted.") : Tools.Reply(ok: false, text: "This speaker can't be muted.")
        case "play_pause": return key(16, "Pressed play or pause.")
        case "next_track": return key(17, "Skipped to the next track.")
        case "previous_track": return key(18, "Went to the previous track.")
        case "brightness_up": return key(2, "Brightness up.", times: 3)
        case "brightness_down": return key(3, "Brightness down.", times: 3)
        default: return Tools.Reply(ok: false, text: "Unknown action.")
        }
    }

    private static func change(_ new: (Float32) -> Float32) -> Tools.Reply {
        let volume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        guard let old: Float32 = get(volume, 0) else { return Tools.Reply(ok: false, text: "This speaker's volume can't be changed.") }
        let wanted = min(1, max(0, new(old)))
        if wanted > 0 { _ = set(kAudioDevicePropertyMute, UInt32(0)) }
        return set(volume, wanted) ? Tools.Reply(ok: true, text: "Volume is now \(Int((wanted * 100).rounded())) percent.")
            : Tools.Reply(ok: false, text: "The volume couldn't be changed.")
    }

    private static var speaker: AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    private static func address(_ property: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: property, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func get<Value>(_ property: AudioObjectPropertySelector, _ start: Value) -> Value? {
        var where_ = address(property)
        var value = start
        var size = UInt32(MemoryLayout<Value>.size)
        let result = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(speaker, &where_, 0, nil, &size, $0) }
        return result == noErr ? value : nil
    }

    private static func set<Value>(_ property: AudioObjectPropertySelector, _ new: Value) -> Bool {
        var where_ = address(property)
        var value = new
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(speaker, &where_, 0, nil, UInt32(MemoryLayout<Value>.size), $0)
        } == noErr
    }

    /// Presses one of the special keys in the top row of the keyboard.
    private static func key(_ code: Int, _ done: String, times: Int = 1) -> Tools.Reply {
        guard AXIsProcessTrusted() else { return Tools.Reply(ok: false, text: "Momo needs Accessibility permission.") }
        for _ in 0..<times {
            for down in [true, false] {
                DispatchQueue.main.sync {
                    let state = down ? 0xA : 0xB
                    NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                       timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: (code << 16) | (state << 8), data2: -1)?
                        .cgEvent?.post(tap: .cghidEventTap)
                }
                Thread.sleep(forTimeInterval: 0.03)
            }
        }
        return Tools.Reply(ok: true, text: done)
    }
}
