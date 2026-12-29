import Foundation
import CoreAudio
import AudioToolbox
import os

/// One mixer input: a capture ring plus its live gain/enable flags.
/// Fields are read from the audio thread; plain Float/Bool reads are atomic
/// enough on arm64 for a volume control.
final class MixerInput {
    let ring: RingBuffer
    let srcRate: Double
    var gain: Float = 1.0
    var enabled: Bool = true
    private var scratch = [Float](repeating: 0, count: 8192)   // interleaved stereo

    init(ring: RingBuffer, srcRate: Double) {
        self.ring = ring
        self.srcRate = srcRate
    }

    /// Mix `outFrames` (stereo) into `accum` at `outRate`, applying gain.
    /// Block-independent linear resample when rates differ (same-rate is the
    /// common case and takes the clean 1:1 path).
    func mix(into accum: UnsafeMutablePointer<Float>, outFrames: Int, outRate: Double) {
        guard enabled, gain > 0.0001 else { return }
        let ratio = srcRate / outRate

        if abs(ratio - 1.0) < 0.001 {
            let need = outFrames * 2
            let got = scratch.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: need) }
            let frames = got / 2
            for i in 0..<(frames * 2) { accum[i] += scratch[i] * gain }
        } else {
            let srcFrames = max(1, Int((Double(outFrames) * ratio).rounded()))
            let need = srcFrames * 2
            let got = scratch.withUnsafeMutableBufferPointer {
                ring.read(into: $0.baseAddress!, count: min(need, $0.count))
            }
            let haveFrames = got / 2
            guard haveFrames > 1 else { return }
            for f in 0..<outFrames {
                let pos = Double(f) * Double(haveFrames - 1) / Double(max(1, outFrames - 1))
                let i = Int(pos)
                let frac = Float(pos - Double(i))
                let j = min(i + 1, haveFrames - 1)
                let l = scratch[i * 2] + (scratch[j * 2] - scratch[i * 2]) * frac
                let r = scratch[i * 2 + 1] + (scratch[j * 2 + 1] - scratch[i * 2 + 1]) * frac
                accum[f * 2] += l * gain
                accum[f * 2 + 1] += r * gain
            }
        }
    }
}

/// Renders the mixed sources into BlackHole, which loops them back out as a mic.
final class OutputUnit {
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private(set) var outRate: Double = 48_000

    private var lock = os_unfair_lock_s()
    private var inputs: [MixerInput] = []
    private var accum = [Float](repeating: 0, count: 8192)

    /// Master output level (peak) for the UI, published under the same trylock.
    private var masterPeak: Float = 0

    static func findLoopbackDevice(nameContains: String = "BlackHole") -> AudioObjectID? {
        let devs = CA.array(AudioObjectID(kAudioObjectSystemObject),
                            CA.address(kAudioHardwarePropertyDevices), AudioObjectID.self)
        for d in devs {
            let name = CA.string(d, CA.address(kAudioObjectPropertyName)) ?? ""
            let outCh = outputChannelCount(d)
            if name.localizedCaseInsensitiveContains(nameContains) && outCh > 0 { return d }
        }
        return nil
    }

    private static func outputChannelCount(_ device: AudioObjectID) -> Int {
        var addr = CA.address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let abl = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { abl.deallocate() }
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, abl) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(abl.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static let levelScopes = [kAudioObjectPropertyScopeOutput, kAudioObjectPropertyScopeInput]

    /// True if the loopback device is muted or below full volume on either side —
    /// either one silently attenuates everything we route through it.
    static func isAttenuated(_ device: AudioObjectID) -> Bool {
        levelScopes.contains { scope in
            let muted = CA.value(device, CA.address(kAudioDevicePropertyMute, scope), UInt32(0)) ?? 0
            let vol = CA.value(device, CA.address(kAudioDevicePropertyVolumeScalar, scope), Float32(1)) ?? 1
            return muted != 0 || vol < 0.999
        }
    }

    /// Unmute and set full volume on both sides of the loopback device.
    static func restoreFullLevel(_ device: AudioObjectID) {
        for scope in levelScopes {
            var muteAddr = CA.address(kAudioDevicePropertyMute, scope)
            var unmuted: UInt32 = 0
            CA.check(AudioObjectSetPropertyData(device, &muteAddr, 0, nil, 4, &unmuted), "Unmute")
            var volAddr = CA.address(kAudioDevicePropertyVolumeScalar, scope)
            var full: Float32 = 1
            CA.check(AudioObjectSetPropertyData(device, &volAddr, 0, nil, 4, &full), "SetVolume")
        }
    }

    /// Force the loopback device's nominal rate to match the taps (48k), so no
    /// resampling/pitch-shift is needed on the common path.
    private func matchSampleRate(_ device: AudioObjectID, to rate: Double) {
        var addr = CA.address(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal)
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue else { return }
        var target = rate
        let st = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Double>.size), &target)
        CA.check(st, "SetNominalSampleRate")
    }

    func setInputs(_ newInputs: [MixerInput]) {
        os_unfair_lock_lock(&lock)
        inputs = newInputs
        os_unfair_lock_unlock(&lock)
    }

    func currentMasterPeak() -> Float {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return masterPeak
    }

    @discardableResult
    func start(device: AudioObjectID) -> Bool {
        deviceID = device
        matchSampleRate(device, to: 48_000)
        if let r = CA.value(device, CA.address(kAudioDevicePropertyNominalSampleRate,
                                               kAudioObjectPropertyScopeOutput), Double(0)), r > 0 {
            outRate = r
        }

        let ioBlock: AudioDeviceIOBlock = { [weak self] _, _, _, outOutputData, _ in
            guard let self else { return }
            let out = UnsafeMutableAudioBufferListPointer(outOutputData)
            guard out.count > 0 else { return }

            // Determine output frame count from the first buffer.
            let firstCh = max(1, Int(out[0].mNumberChannels))
            let outFloats = Int(out[0].mDataByteSize) / MemoryLayout<Float>.size
            let interleaved = out.count == 1 && firstCh >= 2
            let frames = interleaved ? outFloats / firstCh : outFloats

            // Zero all output buffers first (silence on underrun).
            for b in out { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }

            guard os_unfair_lock_trylock(&self.lock) else { return }
            let ins = self.inputs
            let rate = self.outRate
            // Mix into stereo accumulator.
            let need = frames * 2
            if self.accum.count < need { os_unfair_lock_unlock(&self.lock); return }
            for i in 0..<need { self.accum[i] = 0 }
            self.accum.withUnsafeMutableBufferPointer { acc in
                for input in ins { input.mix(into: acc.baseAddress!, outFrames: frames, outRate: rate) }
            }

            // Track master peak for the UI.
            var pk: Float = 0
            for i in 0..<need { let a = abs(self.accum[i]); if a > pk { pk = a } }
            self.masterPeak = pk

            // Write accumulator to the device buffers (clamped).
            if interleaved {
                if let d = out[0].mData?.assumingMemoryBound(to: Float.self) {
                    for f in 0..<frames {
                        d[f * firstCh]     = max(-1, min(1, self.accum[f * 2]))
                        d[f * firstCh + 1] = max(-1, min(1, self.accum[f * 2 + 1]))
                    }
                }
            } else {
                if let dl = out[0].mData?.assumingMemoryBound(to: Float.self) {
                    for f in 0..<frames { dl[f] = max(-1, min(1, self.accum[f * 2])) }
                }
                if out.count > 1, let dr = out[1].mData?.assumingMemoryBound(to: Float.self) {
                    for f in 0..<frames { dr[f] = max(-1, min(1, self.accum[f * 2 + 1])) }
                }
            }
            os_unfair_lock_unlock(&self.lock)
        }

        var status = AudioDeviceCreateIOProcIDWithBlock(&ioProcID, deviceID, nil, ioBlock)
        guard status == noErr, ioProcID != nil else { CA.check(status, "Output CreateIOProcID"); return false }
        status = AudioDeviceStart(deviceID, ioProcID)
        guard status == noErr else { CA.check(status, "Output DeviceStart"); return false }
        return true
    }

    func stop() {
        if let ioProcID, deviceID != kAudioObjectUnknown {
            AudioDeviceStop(deviceID, ioProcID)
            AudioDeviceDestroyIOProcID(deviceID, ioProcID)
        }
        ioProcID = nil
    }

    deinit { stop() }
}
