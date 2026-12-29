import Foundation
import CoreAudio
import AudioToolbox

/// Captures one process's audio via a Core Audio process tap.
/// tap -> private aggregate device -> IOProc -> ring buffer (+ live metering).
/// Metering is pre-gain (shows the source "firing"); gain is applied downstream
/// by the output mixer.
final class CaptureUnit {
    let processID: AudioObjectID
    let ring: RingBuffer
    let meter = MeterProcessor()
    private(set) var sampleRate: Double = 48_000
    private(set) var channels: Int = 2

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var monoScratch = [Float](repeating: 0, count: 4096)

    init(processID: AudioObjectID) {
        self.processID = processID
        // Generous ring: ~0.5s of stereo @ 48k.
        self.ring = RingBuffer(capacityFrames: 24_000, channels: 2)
    }

    /// Returns false if the tap/aggregate/IOProc could not be created.
    func start() -> Bool {
        // 1. Process tap (stereo mixdown of the target process).
        let desc = CATapDescription(stereoMixdownOfProcesses: [processID])
        desc.name = "LoopbackMic-Tap-\(processID)"
        desc.isPrivate = true                   // default mute behavior leaves the source audible

        var status = AudioHardwareCreateProcessTap(desc, &tapID)
        guard status == noErr, tapID != kAudioObjectUnknown else {
            CA.check(status, "CreateProcessTap"); return false
        }

        // 2. Tap's stream format (sample rate / channels).
        if let asbd = CA.value(tapID, CA.address(kAudioTapPropertyFormat), AudioStreamBasicDescription()) {
            sampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000
            channels = Int(asbd.mChannelsPerFrame == 0 ? 2 : asbd.mChannelsPerFrame)
        }

        // 3. Private aggregate device wrapping the tap.
        let subTap: [String: Any] = [
            kAudioSubTapUIDKey as String: desc.uuid.uuidString,
            kAudioSubTapDriftCompensationKey as String: true,
        ]
        let aggUID = "com.loopbackmic.agg.\(desc.uuid.uuidString)"
        let aggDict: [String: Any] = [
            kAudioAggregateDeviceNameKey as String: "LoopbackMic-Capture-\(processID)",
            kAudioAggregateDeviceUIDKey as String: aggUID,
            kAudioAggregateDeviceIsPrivateKey as String: true,
            kAudioAggregateDeviceIsStackedKey as String: false,
            kAudioAggregateDeviceTapAutoStartKey as String: true,
            kAudioAggregateDeviceTapListKey as String: [subTap],
        ]
        status = AudioHardwareCreateAggregateDevice(aggDict as CFDictionary, &aggregateID)
        guard status == noErr, aggregateID != kAudioObjectUnknown else {
            CA.check(status, "CreateAggregateDevice"); teardown(); return false
        }

        // 4. IOProc pulls tapped frames into the ring buffer + meters them.
        let ring = self.ring
        let meter = self.meter
        var scratch = self.monoScratch
        let ioBlock: AudioDeviceIOBlock = { _, inInputData, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            guard buffers.count > 0 else { return }

            if buffers.count == 1 {
                // Interleaved: one buffer, N channels.
                let buf = buffers[0]
                let ch = max(1, Int(buf.mNumberChannels))
                let floats = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
                let frames = floats / ch
                guard let raw = buf.mData else { return }
                let ptr = raw.assumingMemoryBound(to: Float.self)

                if ch == 2 {
                    ring.write(ptr, count: floats)
                } else {
                    // Up/down-mix to stereo interleaved.
                    var stereo = [Float](repeating: 0, count: frames * 2)
                    for f in 0..<frames {
                        let s = ptr[f * ch]
                        stereo[f * 2] = s
                        stereo[f * 2 + 1] = ch > 1 ? ptr[f * ch + 1] : s
                    }
                    stereo.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: $0.count) }
                }
                // Mono downmix for metering.
                let m = min(frames, scratch.count)
                for f in 0..<m { scratch[f] = ptr[f * ch] }
                scratch.withUnsafeBufferPointer { meter.process(mono: $0.baseAddress!, count: m) }
            } else {
                // Non-interleaved: buffer per channel. Take up to 2.
                let l = buffers[0]
                let frames = Int(l.mDataByteSize) / MemoryLayout<Float>.size
                guard let lp = l.mData?.assumingMemoryBound(to: Float.self) else { return }
                let rp = buffers.count > 1
                    ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : lp
                var stereo = [Float](repeating: 0, count: frames * 2)
                for f in 0..<frames {
                    stereo[f * 2] = lp[f]
                    stereo[f * 2 + 1] = (rp ?? lp)[f]
                }
                stereo.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: $0.count) }
                let m = min(frames, scratch.count)
                for f in 0..<m { scratch[f] = lp[f] }
                scratch.withUnsafeBufferPointer { meter.process(mono: $0.baseAddress!, count: m) }
            }
        }

        status = AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, nil, ioBlock)
        guard status == noErr, ioProcID != nil else {
            CA.check(status, "CreateIOProcID"); teardown(); return false
        }
        status = AudioDeviceStart(aggregateID, ioProcID)
        guard status == noErr else { CA.check(status, "DeviceStart"); teardown(); return false }
        return true
    }

    func stop() { teardown() }

    private func teardown() {
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
        ring.clear()
        meter.reset()
    }

    deinit { teardown() }
}
