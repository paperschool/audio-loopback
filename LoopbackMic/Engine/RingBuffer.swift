import Foundation
import os

/// Single-producer / single-consumer ring of interleaved Float32 samples.
/// Producer = capture IOProc thread, consumer = output IOProc thread.
/// Uses a short os_unfair_lock around the memcpy — critical sections are a few
/// hundred bytes so contention is negligible for a personal loopback tool.
final class RingBuffer {
    private var storage: UnsafeMutablePointer<Float>
    private let capacity: Int            // in samples (frames * channels)
    private var writeIndex = 0
    private var readIndex = 0
    private var lock = os_unfair_lock_s()
    let channels: Int

    init(capacityFrames: Int, channels: Int) {
        self.channels = channels
        self.capacity = capacityFrames * channels
        self.storage = .allocate(capacity: self.capacity)
        self.storage.initialize(repeating: 0, count: self.capacity)
    }

    deinit { storage.deallocate() }

    var availableSamples: Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return (writeIndex - readIndex + capacity) % capacity
    }

    /// Push `count` interleaved samples. Drops the oldest data on overflow.
    func write(_ src: UnsafePointer<Float>, count: Int) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        for i in 0..<count {
            storage[writeIndex] = src[i]
            writeIndex = (writeIndex + 1) % capacity
            if writeIndex == readIndex {            // overwrote unread data
                readIndex = (readIndex + 1) % capacity
            }
        }
    }

    /// Pull up to `count` samples into `dst`. Returns how many were read;
    /// remaining destination is left untouched (caller zero-fills for underrun).
    @discardableResult
    func read(into dst: UnsafeMutablePointer<Float>, count: Int) -> Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        var read = 0
        while read < count && readIndex != writeIndex {
            dst[read] = storage[readIndex]
            readIndex = (readIndex + 1) % capacity
            read += 1
        }
        return read
    }

    func clear() {
        os_unfair_lock_lock(&lock)
        readIndex = writeIndex
        os_unfair_lock_unlock(&lock)
    }
}
