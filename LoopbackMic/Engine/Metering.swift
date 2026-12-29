import Foundation
import Accelerate
import os

/// What the UI reads: overall level plus 8 log-spaced magnitude bands (the "EQ").
struct MeterSnapshot: Sendable {
    var rms: Float = 0
    var peak: Float = 0
    var bands: [Float] = Array(repeating: 0, count: MeterProcessor.bandCount)
}

/// Runs in the capture audio thread. Computes RMS + FFT bands from mono samples
/// and publishes a snapshot guarded by a trylock (skips update on contention so
/// it never blocks the audio thread).
final class MeterProcessor {
    static let bandCount = 8
    private static let fftSize = 512
    private static let log2n = vDSP_Length(9)   // 2^9 = 512

    private let setup: FFTSetup
    private var window = [Float](repeating: 0, count: fftSize)
    private var windowed = [Float](repeating: 0, count: fftSize)
    private var realp = [Float](repeating: 0, count: fftSize / 2)
    private var imagp = [Float](repeating: 0, count: fftSize / 2)
    private var mags = [Float](repeating: 0, count: fftSize / 2)
    private let bandBins: [Range<Int>]

    private var lock = os_unfair_lock_s()
    private var latest = MeterSnapshot()

    init() {
        setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))!
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
        // Log-spaced bin ranges across the lower half of the spectrum.
        let bins = Self.fftSize / 2
        var ranges: [Range<Int>] = []
        for b in 0..<Self.bandCount {
            let lo = Int(pow(Double(bins), Double(b) / Double(Self.bandCount)))
            let hi = Int(pow(Double(bins), Double(b + 1) / Double(Self.bandCount)))
            ranges.append(max(1, lo)..<max(lo + 1, hi))
        }
        bandBins = ranges
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// `mono` holds `count` samples. Cheap enough to run every capture callback.
    func process(mono: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }

        var rms: Float = 0
        vDSP_rmsqv(mono, 1, &rms, vDSP_Length(count))
        var peak: Float = 0
        vDSP_maxmgv(mono, 1, &peak, vDSP_Length(count))

        // FFT on the first fftSize samples (zero-padded if fewer).
        let n = Self.fftSize
        let take = min(count, n)
        for i in 0..<take { windowed[i] = mono[i] * window[i] }
        if take < n { for i in take..<n { windowed[i] = 0 } }

        var bands = [Float](repeating: 0, count: Self.bandCount)
        realp.withUnsafeMutableBufferPointer { rp in
            imagp.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(kFFTDirection_Forward))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(n / 2))
                for (b, range) in bandBins.enumerated() {
                    var sum: Float = 0
                    let clamped = range.clamped(to: 0..<(n / 2))
                    if !clamped.isEmpty {
                        mags.withUnsafeBufferPointer { mp in
                            vDSP_meanv(mp.baseAddress! + clamped.lowerBound, 1, &sum, vDSP_Length(clamped.count))
                        }
                    }
                    // Compress to a 0..1-ish visual range.
                    bands[b] = min(1.0, sqrt(sum) * 0.05)
                }
            }
        }

        if os_unfair_lock_trylock(&lock) {
            latest.rms = rms
            latest.peak = peak
            latest.bands = bands
            os_unfair_lock_unlock(&lock)
        }
    }

    func snapshot() -> MeterSnapshot {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return latest
    }

    func reset() {
        os_unfair_lock_lock(&lock)
        latest = MeterSnapshot()
        os_unfair_lock_unlock(&lock)
    }
}
