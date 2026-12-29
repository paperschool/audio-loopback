import Foundation
import CoreMIDI
import Combine
import os

// MARK: - CoreMIDI property helpers

private func midiString(_ obj: MIDIObjectRef, _ prop: CFString) -> String {
    var val: Unmanaged<CFString>?
    guard MIDIObjectGetStringProperty(obj, prop, &val) == noErr, let v = val else { return "" }
    return v.takeRetainedValue() as String
}
private func midiInt(_ obj: MIDIObjectRef, _ prop: CFString) -> Int32 {
    var v: Int32 = 0
    return MIDIObjectGetIntegerProperty(obj, prop, &v) == noErr ? v : 0
}
private func endpointInfo(_ ep: MIDIEndpointRef, virtual: Bool = false) -> MidiEndpointInfo {
    MidiEndpointInfo(
        endpoint: ep,
        uniqueID: midiInt(ep, kMIDIPropertyUniqueID),
        name: midiString(ep, kMIDIPropertyName),
        displayName: midiString(ep, kMIDIPropertyDisplayName),
        manufacturer: midiString(ep, kMIDIPropertyManufacturer),
        model: midiString(ep, kMIDIPropertyModel),
        driver: midiString(ep, kMIDIPropertyDriverOwner),
        online: midiInt(ep, kMIDIPropertyOffline) == 0,
        isVirtual: virtual)
}

/// Number of UMP words for a message type nibble.
private func umpWordCount(_ mt: UInt32) -> Int {
    switch mt {
    case 0x0, 0x1, 0x2: return 1
    case 0x3, 0x4: return 2
    case 0x5: return 4
    default: return 1
    }
}

private let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

// MARK: - Receiver (runs on CoreMIDI threads, no actor isolation)

/// Parses incoming UMP words, logs them to the matching runtime, and forwards
/// passing messages to that runtime's route destination. Touches only
/// thread-safe state (refs + the runtime), never @MainActor data.
final class MidiReceiver {
    var outputPort: MIDIPortRef = 0
    var virtualSource: MIDIEndpointRef = 0
    private var seqLock = os_unfair_lock_s()
    private var seq: UInt64 = 0

    private func nextSeq() -> UInt64 {
        os_unfair_lock_lock(&seqLock); defer { os_unfair_lock_unlock(&seqLock) }
        seq &+= 1; return seq
    }

    func handle(_ evtList: UnsafePointer<MIDIEventList>, _ rt: MidiSourceRuntime) {
        let mList = UnsafeMutablePointer(mutating: evtList)
        let n = Int(evtList.pointee.numPackets)
        withUnsafeMutablePointer(to: &mList.pointee.packet) { first in
            var pkt = first
            for _ in 0..<n {
                processPacket(pkt, rt)
                pkt = MIDIEventPacketNext(pkt)
            }
        }
    }

    private func processPacket(_ pkt: UnsafeMutablePointer<MIDIEventPacket>, _ rt: MidiSourceRuntime) {
        let wc = Int(pkt.pointee.wordCount)
        guard wc > 0 else { return }
        withUnsafeMutableBytes(of: &pkt.pointee.words) { raw in
            let words = raw.bindMemory(to: UInt32.self)
            var i = 0
            while i < wc {
                let w0 = words[i]
                let mt = (w0 >> 28) & 0xF
                let consumed = min(umpWordCount(mt), wc - i)
                parseAndDispatch(w0, mt, wordsPtr: words.baseAddress! + i, count: consumed, rt: rt)
                i += consumed
            }
        }
    }

    private func parseAndDispatch(_ w0: UInt32, _ mt: UInt32,
                                  wordsPtr: UnsafePointer<UInt32>, count: Int,
                                  rt: MidiSourceRuntime) {
        var category = "Other"
        var group = MidiFilterGroup.realtime
        var channel: Int? = nil
        var d1 = 0, d2 = 0, detail = ""

        switch mt {
        case 0x2:   // MIDI 1.0 channel voice
            let status = (w0 >> 16) & 0xFF
            d1 = Int((w0 >> 8) & 0x7F); d2 = Int(w0 & 0x7F)
            channel = Int(status & 0x0F) + 1
            switch status & 0xF0 {
            case 0x80: category = "Note Off"; group = .notes; detail = noteName(d1)
            case 0x90: category = d2 == 0 ? "Note Off" : "Note On"; group = .notes; detail = noteName(d1)
            case 0xA0: category = "Poly Aftertouch"; group = .expression; detail = noteName(d1)
            case 0xB0: category = "CC"; group = .cc; detail = "CC \(d1)"
            case 0xC0: category = "Program"; group = .program; detail = "Prog \(d1)"
            case 0xD0: category = "Chan Pressure"; group = .expression
            case 0xE0: category = "Pitch Bend"; group = .expression; detail = "\((d2 << 7) | d1)"
            default: break
            }
        case 0x1:   // system real-time / common
            let status = (w0 >> 16) & 0xFF
            group = .realtime
            switch status {
            case 0xF8: category = "Clock"
            case 0xFA: category = "Start"
            case 0xFB: category = "Continue"
            case 0xFC: category = "Stop"
            case 0xFE: category = "Active Sensing"
            default: category = "System"
            }
        case 0x3, 0x5:   // SysEx / data
            category = "SysEx"; group = .sysex
        default:
            category = "Other"; group = .realtime
        }

        if !rt.paused {
            rt.append(MidiMessage(id: nextSeq(), time: Date(), category: category,
                                  group: group, channel: channel, d1: d1, d2: d2, detail: detail))
        }
        if rt.routeDestination != 0, rt.passes(group: group, channel: channel) {
            forward(wordsPtr: wordsPtr, count: count, rt: rt)
        }
    }

    private func forward(wordsPtr: UnsafePointer<UInt32>, count: Int, rt: MidiSourceRuntime) {
        var outList = MIDIEventList()
        let begin = MIDIEventListInit(&outList, ._1_0)
        _ = MIDIEventListAdd(&outList, MemoryLayout<MIDIEventList>.size, begin, 0,
                             count, wordsPtr)
        if rt.routeIsVirtualSource {
            MIDIReceivedEventList(virtualSource, &outList)
        } else {
            MIDISendEventList(outputPort, rt.routeDestination, &outList)
        }
    }

    private func noteName(_ n: Int) -> String { "\(noteNames[n % 12])\(n / 12 - 1)" }
}

// MARK: - Engine

@MainActor
final class MidiEngine: ObservableObject {
    @Published var sources: [MidiEndpointInfo] = []        // monitorable inputs (left list)
    @Published var destinations: [MidiEndpointInfo] = []   // route targets (dropdown)
    @Published var selectedID: MIDIUniqueID? { didSet { loadSelectionConfig() } }
    @Published var messages: [MidiMessage] = []            // filtered, newest-first

    // Mirrored config for the selected source (write-through to its runtime).
    @Published var routeTargetID: MIDIUniqueID? { didSet { guard !loading else { return }; applyRoute() } }
    @Published var enabledGroups: Set<MidiFilterGroup> = Set(MidiFilterGroup.allCases) { didSet { guard !loading else { return }; applyFilters() } }
    @Published var enabledChannels: Set<Int> = Set(1...16) { didSet { guard !loading else { return }; applyFilters() } }
    @Published var paused = false { didSet { guard !loading else { return }; currentRuntime?.paused = paused } }

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var outputPort = MIDIPortRef()
    private var virtualSource = MIDIEndpointRef()
    private var virtualDest = MIDIEndpointRef()
    private var virtualDestUID: MIDIUniqueID = 0
    private let receiver = MidiReceiver()
    private var runtimes: [MIDIUniqueID: MidiSourceRuntime] = [:]
    private var connected: Set<MIDIEndpointRef> = []
    private var uiTimer: Timer?
    private var loading = false

    var selectedEndpoint: MidiEndpointInfo? { sources.first { $0.uniqueID == selectedID } }
    private var currentRuntime: MidiSourceRuntime? { selectedID.flatMap { runtimes[$0] } }

    // MARK: setup

    func start() {
        let notify: MIDINotifyBlock = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.refresh() }
        }
        MIDIClientCreateWithBlock("com.loopbackmic.midi" as CFString, &client, notify)

        MIDIInputPortCreateWithProtocol(client, "Input" as CFString, ._1_0, &inputPort) { [receiver] evtList, refCon in
            guard let refCon else { return }
            let rt = Unmanaged<MidiSourceRuntime>.fromOpaque(refCon).takeUnretainedValue()
            receiver.handle(evtList, rt)
        }
        MIDIOutputPortCreate(client, "Output" as CFString, &outputPort)
        receiver.outputPort = outputPort

        // Virtual source others can read (a route target).
        MIDISourceCreateWithProtocol(client, "LoopbackMic MIDI Out" as CFString, ._1_0, &virtualSource)
        receiver.virtualSource = virtualSource

        // Virtual destination others can send to (monitorable, appears in the list).
        let vdRuntime = MidiSourceRuntime(uniqueID: 0) // uid patched after creation
        MIDIDestinationCreateWithProtocol(client, "LoopbackMic MIDI In" as CFString, ._1_0, &virtualDest) { [receiver] evtList, _ in
            receiver.handle(evtList, vdRuntime)
        }
        virtualDestUID = midiInt(virtualDest, kMIDIPropertyUniqueID)
        runtimes[virtualDestUID] = vdRuntime

        refresh()
        startUITimer()
    }

    func refresh() {
        // Sources: hardware/app inputs + our virtual destination.
        var srcs: [MidiEndpointInfo] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let ep = MIDIGetSource(i)
            let info = endpointInfo(ep)
            connect(ep, uid: info.uniqueID)
            srcs.append(info)
        }
        if virtualDest != 0 {
            var vd = endpointInfo(virtualDest, virtual: true)
            vd = MidiEndpointInfo(endpoint: virtualDest, uniqueID: virtualDestUID,
                                  name: "LoopbackMic MIDI In", displayName: "LoopbackMic MIDI In",
                                  manufacturer: "LoopbackMic", model: "Virtual", driver: "LoopbackMic",
                                  online: true, isVirtual: true)
            srcs.append(vd)
        }
        if srcs != sources { sources = srcs }

        // Destinations: hardware/app outputs + our virtual source.
        var dsts: [MidiEndpointInfo] = []
        for i in 0..<MIDIGetNumberOfDestinations() {
            dsts.append(endpointInfo(MIDIGetDestination(i)))
        }
        if virtualSource != 0 {
            dsts.append(MidiEndpointInfo(endpoint: virtualSource, uniqueID: midiInt(virtualSource, kMIDIPropertyUniqueID),
                                         name: "LoopbackMic MIDI Out", displayName: "LoopbackMic MIDI Out",
                                         manufacturer: "LoopbackMic", model: "Virtual", driver: "LoopbackMic",
                                         online: true, isVirtual: true))
        }
        if dsts != destinations { destinations = dsts }

        if selectedID == nil { selectedID = sources.first?.uniqueID }
    }

    private func connect(_ ep: MIDIEndpointRef, uid: MIDIUniqueID) {
        guard !connected.contains(ep) else { return }
        let rt = runtimes[uid] ?? {
            let r = MidiSourceRuntime(uniqueID: uid); runtimes[uid] = r; return r
        }()
        let refCon = Unmanaged.passUnretained(rt).toOpaque()
        if MIDIPortConnectSource(inputPort, ep, refCon) == noErr { connected.insert(ep) }
    }

    // MARK: selection / config

    private func loadSelectionConfig() {
        loading = true
        defer { loading = false }
        guard let rt = currentRuntime else {
            routeTargetID = nil
            enabledGroups = Set(MidiFilterGroup.allCases)
            enabledChannels = Set(1...16)
            paused = false
            messages = []
            return
        }
        routeTargetID = destinations.first { $0.endpoint == rt.routeDestination }?.uniqueID
        enabledGroups = Set(MidiFilterGroup.allCases.filter { rt.typeMask & $0.bit != 0 })
        enabledChannels = Set((1...16).filter { rt.channelMask & (1 << UInt16($0 - 1)) != 0 })
        paused = rt.paused
    }

    private func applyRoute() {
        guard let rt = currentRuntime else { return }
        if let target = destinations.first(where: { $0.uniqueID == routeTargetID }) {
            rt.routeDestination = target.endpoint
            rt.routeIsVirtualSource = target.endpoint == virtualSource
        } else {
            rt.routeDestination = 0
            rt.routeIsVirtualSource = false
        }
    }

    private func applyFilters() {
        guard let rt = currentRuntime else { return }
        rt.typeMask = enabledGroups.reduce(0) { $0 | $1.bit }
        var chMask: UInt16 = 0
        for c in enabledChannels { chMask |= (1 << UInt16(c - 1)) }
        rt.channelMask = chMask
    }

    func clearLog() { currentRuntime?.clear(); messages = [] }

    // MARK: UI pump

    private func startUITimer() {
        uiTimer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.pumpMessages() }
        }
        RunLoop.main.add(t, forMode: .common)
        uiTimer = t
    }

    private func pumpMessages() {
        guard let rt = currentRuntime else { return }
        let filtered = rt.snapshot().filter {
            enabledGroups.contains($0.group) && ($0.channel.map { enabledChannels.contains($0) } ?? true)
        }
        messages = Array(filtered.suffix(200).reversed())
    }

    func shutdown() {
        uiTimer?.invalidate()
        if virtualSource != 0 { MIDIEndpointDispose(virtualSource) }
        if virtualDest != 0 { MIDIEndpointDispose(virtualDest) }
        if client != 0 { MIDIClientDispose(client) }
    }
}
