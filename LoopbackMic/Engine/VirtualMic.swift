import Foundation
import CoreAudio

/// A nicely-named virtual microphone: an aggregate device wrapping BlackHole.
/// BlackHole's own name isn't client-settable, so instead of renaming it we
/// present an aggregate whose input mirrors BlackHole's — the audio we write to
/// BlackHole loops through and shows up here under our (renameable) name.
enum VirtualMic {
    static let uid = "com.loopbackmic.mic"
    static let defaultName = "Loopback Mic"
    private static let nameKey = "virtualMicName"

    static var storedName: String {
        get { UserDefaults.standard.string(forKey: nameKey) ?? defaultName }
        set { UserDefaults.standard.set(newValue, forKey: nameKey) }
    }

    /// Returns the virtual-mic device id, creating it if missing, and makes sure
    /// its name matches the stored name. Idempotent across launches (by UID).
    @discardableResult
    static func ensure(wrapping blackhole: AudioObjectID) -> AudioObjectID? {
        let device: AudioObjectID
        if let existing = deviceByUID(uid) {
            device = existing
        } else {
            guard let bhUID = CA.string(blackhole, CA.address(kAudioDevicePropertyDeviceUID)) else { return nil }
            let dict: [String: Any] = [
                kAudioAggregateDeviceNameKey as String: storedName,
                kAudioAggregateDeviceUIDKey as String: uid,
                kAudioAggregateDeviceIsPrivateKey as String: false,
                kAudioAggregateDeviceIsStackedKey as String: false,
                kAudioAggregateDeviceMasterSubDeviceKey as String: bhUID,
                kAudioAggregateDeviceSubDeviceListKey as String: [[kAudioSubDeviceUIDKey as String: bhUID]],
            ]
            var aggID = AudioObjectID(0)
            let st = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &aggID)
            guard st == noErr, aggID != 0 else { CA.check(st, "CreateVirtualMic"); return nil }
            device = aggID
        }
        setName(device, storedName)
        return device
    }

    /// Rename the device in place (aggregate names are client-settable).
    static func setName(_ device: AudioObjectID, _ name: String) {
        var addr = CA.address(kAudioObjectPropertyName)
        var cf = name as CFString
        let st = withUnsafeMutablePointer(to: &cf) {
            AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<CFString>.size), $0)
        }
        CA.check(st, "SetVirtualMicName")
    }

    private static func deviceByUID(_ target: String) -> AudioObjectID? {
        let devs = CA.array(AudioObjectID(kAudioObjectSystemObject),
                            CA.address(kAudioHardwarePropertyDevices), AudioObjectID.self)
        return devs.first { CA.string($0, CA.address(kAudioDevicePropertyDeviceUID)) == target }
    }
}
