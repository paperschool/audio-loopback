import Foundation
import CoreAudio
import Combine
import AVFoundation
import AppKit

/// UI-facing config for one source. Enabled/gain changes are pushed straight to
/// the audio-thread MixerInput.
final class SourceConfig: ObservableObject, Identifiable {
    let id = UUID()
    let process: AudioProcessInfo
    @Published var name: String
    @Published var enabled: Bool = true { didSet { mixer?.enabled = enabled } }
    @Published var gain: Double = 1.0 { didSet { mixer?.gain = Float(gain) } }
    fileprivate var mixer: MixerInput?

    init(process: AudioProcessInfo) {
        self.process = process
        self.name = process.name
    }
}

@MainActor
final class LoopbackEngine: ObservableObject {
    @Published var sources: [SourceConfig] = []
    @Published var available: [AudioProcessInfo] = []
    @Published var meters: [UUID: MeterSnapshot] = [:]
    @Published var masterPeak: Float = 0
    @Published var loopbackReady = false
    @Published var statusMessage = "Starting…"
    @Published var micName = VirtualMic.storedName
    /// BlackHole is muted or below 100% — the mic will be quiet or silent.
    @Published var loopbackAttenuated = false
    private var virtualMicID: AudioObjectID = 0
    private var loopbackDeviceID: AudioObjectID = 0

    private let output = OutputUnit()
    private var captures: [UUID: CaptureUnit] = [:]
    private var meterTimer: Timer?
    private var refreshTick = 0
    private var iconCache: [pid_t: NSImage] = [:]

    func start() {
        refreshProcesses()
        startMeterTimer()
        // Device + routing need no permission — bring them up immediately.
        startOutput()
        // Capture taps DO need audio-input permission (silent otherwise); request it.
        requestCapturePermission()
    }

    private func requestCapturePermission() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard let self, !granted else { return }
                    self.statusMessage = "Microphone permission denied — enable it in System Settings › Privacy & Security › Microphone."
                }
            }
        default:
            statusMessage = "Microphone permission denied — enable it in System Settings › Privacy & Security › Microphone."
        }
    }

    private func startOutput() {
        guard let dev = OutputUnit.findLoopbackDevice() else {
            loopbackReady = false
            statusMessage = "BlackHole not found. Install it, then relaunch."
            return
        }
        loopbackDeviceID = dev
        loopbackAttenuated = OutputUnit.isAttenuated(dev)
        // Present a nicely-named virtual mic wrapping BlackHole.
        virtualMicID = VirtualMic.ensure(wrapping: dev) ?? 0
        micName = VirtualMic.storedName
        // Render through the aggregate we publish rather than BlackHole itself.
        // As two separate HAL clients (us directly, plus the aggregate's own
        // output pass once another app opens it) our ring writes clobber
        // each other; one client means the HAL sums the IOProcs for us.
        if output.start(device: virtualMicID != 0 ? virtualMicID : dev) {
            loopbackReady = true
            statusMessage = "Select “\(micName)” as your microphone in other apps."
        } else {
            statusMessage = "Found BlackHole but couldn’t start output."
        }
    }

    func restoreLoopbackLevel() {
        guard loopbackDeviceID != 0 else { return }
        OutputUnit.restoreFullLevel(loopbackDeviceID)
        loopbackAttenuated = OutputUnit.isAttenuated(loopbackDeviceID)
    }

    /// Commit an edited virtual-mic name (called when the field is submitted).
    func applyMicName() {
        let trimmed = micName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, virtualMicID != 0 else {
            micName = VirtualMic.storedName   // revert empty input
            return
        }
        VirtualMic.storedName = trimmed
        VirtualMic.setName(virtualMicID, trimmed)
        micName = trimmed
        if loopbackReady { statusMessage = "Select “\(trimmed)” as your microphone in other apps." }
    }

    func refreshProcesses() {
        let taken = Set(sources.map { $0.process.id })
        // Core Audio enumeration can briefly block — do it off the main thread,
        // resolve icons (cached) on main, and only republish when the list changed.
        Task.detached(priority: .utility) {
            let procs = AudioProcessList.current().filter { !taken.contains($0.id) }
            await self.applyScanned(procs)
        }
    }

    private func applyScanned(_ procs: [AudioProcessInfo]) {
        let withIcons = procs.map { p -> AudioProcessInfo in
            var p = p
            p.icon = icon(for: p.pid)
            return p
        }
        if withIcons != available { available = withIcons }
    }

    private func icon(for pid: pid_t) -> NSImage? {
        if let cached = iconCache[pid] { return cached }
        guard let img = NSRunningApplication(processIdentifier: pid)?.icon else { return nil }
        iconCache[pid] = img
        return img
    }

    func addSource(_ process: AudioProcessInfo) {
        let capture = CaptureUnit(processID: process.id)
        guard capture.start() else {
            statusMessage = "Couldn’t capture “\(process.name)”. Grant audio recording permission and retry."
            return
        }
        let config = SourceConfig(process: process)
        let mix = MixerInput(ring: capture.ring, srcRate: capture.sampleRate)
        mix.gain = Float(config.gain)
        mix.enabled = config.enabled
        config.mixer = mix
        captures[config.id] = capture
        sources.append(config)
        rebuildOutputInputs()
        refreshProcesses()
    }

    func removeSource(_ config: SourceConfig) {
        captures[config.id]?.stop()
        captures[config.id] = nil
        meters[config.id] = nil
        sources.removeAll { $0.id == config.id }
        rebuildOutputInputs()
        refreshProcesses()
    }

    private func rebuildOutputInputs() {
        output.setInputs(sources.compactMap { $0.mixer })
    }

    private func startMeterTimer() {
        meterTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                for (id, cap) in self.captures { self.meters[id] = cap.meter.snapshot() }
                self.masterPeak = self.output.currentMasterPeak()
                // Refresh the pickable process list (~2s) so live/stale dots stay current.
                self.refreshTick += 1
                if self.refreshTick % 60 == 0 { self.refreshProcesses() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        meterTimer = t
    }

    func shutdown() {
        meterTimer?.invalidate()
        for cap in captures.values { cap.stop() }
        captures.removeAll()
        output.stop()
    }
}
