import AudioToolbox

/// The volume of the output in use. Needs no permission.
enum SystemVolume {
    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    /// Some outputs, such as many HDMI displays, have no volume that software can change.
    private static func output() throws -> AudioObjectID {
        var device = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var which = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                               mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume), settable = DarwinBoolean(false)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &which, 0, nil, &size, &device) == noErr,
              AudioObjectIsPropertySettable(device, &volume, &settable) == noErr, settable.boolValue else {
            throw ActionError("지금 쓰는 스피커는 음량을 조절할 수 없어요")
        }
        return device
    }

    static func get() throws -> Double {
        let device = try output()
        var level = Float32(0), size = UInt32(MemoryLayout<Float32>.size)
        var volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectGetPropertyData(device, &volume, 0, nil, &size, &level) == noErr else { throw ActionError("음량을 읽지 못했어요") }
        return Double(level)
    }

    static func set(_ value: Double) throws {
        let device = try output()
        var level = Float32(value), volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectSetPropertyData(device, &volume, 0, nil, UInt32(MemoryLayout<Float32>.size), &level) == noErr else {
            throw ActionError("음량을 바꾸지 못했어요")
        }
        var muted = UInt32(value > 0 ? 0 : 1), mute = address(kAudioDevicePropertyMute)
        if AudioObjectHasProperty(device, &mute) {
            AudioObjectSetPropertyData(device, &mute, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muted)
        }
    }
}
