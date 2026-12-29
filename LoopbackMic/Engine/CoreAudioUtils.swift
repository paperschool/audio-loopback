import Foundation
import CoreAudio
import AudioToolbox

/// Thin helpers around the C `AudioObjectGetPropertyData` API so the rest of the
/// engine reads like Swift instead of pointer soup.
enum CA {

    static func check(_ status: OSStatus, _ what: String) {
        if status != noErr {
            NSLog("[LoopbackMic] \(what) failed: \(status) (\(fourCC(status)))")
        }
    }

    static func fourCC(_ code: OSStatus) -> String {
        let n = UInt32(bitPattern: code)
        let bytes = [UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)]
        let s = String(bytes: bytes, encoding: .ascii) ?? ""
        return s.allSatisfy { $0.isLetter || $0.isNumber || $0 == " " } ? "'\(s)'" : "\(code)"
    }

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    /// Read an array of fixed-size elements for a property.
    static func array<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ type: T.Type) -> [T] {
        var a = addr
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        return Array(unsafeUninitializedCapacity: count) { ptr, filled in
            var s = size
            let st = AudioObjectGetPropertyData(object, &a, 0, nil, &s, ptr.baseAddress!)
            filled = st == noErr ? count : 0
        }
    }

    /// Read a single scalar value for a property.
    static func value<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = addr
        var v = initial
        var size = UInt32(MemoryLayout<T>.size)
        let st = AudioObjectGetPropertyData(object, &a, 0, nil, &size, &v)
        return st == noErr ? v : nil
    }

    /// Read a CFString property (bundle id, name, uid...).
    static func string(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> String? {
        var a = addr
        var cf: CFString? = nil
        var size = UInt32(MemoryLayout<CFString?>.size)
        let st = withUnsafeMutablePointer(to: &cf) { ptr -> OSStatus in
            AudioObjectGetPropertyData(object, &a, 0, nil, &size, ptr)
        }
        guard st == noErr, let s = cf else { return nil }
        return s as String
    }
}
