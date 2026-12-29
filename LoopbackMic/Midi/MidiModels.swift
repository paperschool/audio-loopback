import Foundation
import CoreMIDI
import os

/// Coarse groups the user can filter on.
enum MidiFilterGroup: String, CaseIterable, Identifiable {
    case notes = "Notes"
    case cc = "CC"
    case program = "Program"
    case expression = "Pitch/Touch"
    case realtime = "Clock/RT"
    case sysex = "SysEx"

    var id: String { rawValue }
    var bit: UInt32 { 1 << UInt32(Self.allCases.firstIndex(of: self)!) }
    static var allMask: UInt32 { allCases.reduce(0) { $0 | $1.bit } }
}

/// A single parsed MIDI message for the throughput table.
struct MidiMessage: Identifiable {
    let id: UInt64
    let time: Date
    let category: String        // "Note On", "CC", …
    let group: MidiFilterGroup
    let channel: Int?           // 1…16, nil for system messages
    let d1: Int
    let d2: Int
    let detail: String          // note name / cc number / etc.
}

/// One monitorable endpoint (a MIDI source, or our virtual destination).
struct MidiEndpointInfo: Identifiable, Hashable {
    let endpoint: MIDIEndpointRef
    let uniqueID: MIDIUniqueID
    let name: String
    let displayName: String
    let manufacturer: String
    let model: String
    let driver: String
    let online: Bool
    let isVirtual: Bool

    var id: MIDIUniqueID { uniqueID }
    static func == (l: MidiEndpointInfo, r: MidiEndpointInfo) -> Bool {
        l.uniqueID == r.uniqueID && l.online == r.online && l.name == r.name
    }
    func hash(into h: inout Hasher) { h.combine(uniqueID) }
}

/// Thread-safe per-source state: config read by the CoreMIDI thread, plus a
/// capped log the UI snapshots. Mirrors the audio meter pattern.
final class MidiSourceRuntime {
    let uniqueID: MIDIUniqueID

    // Config — written on main, read on the MIDI thread (scalar reads are fine).
    var routeDestination: MIDIEndpointRef = 0     // 0 = no routing
    var routeIsVirtualSource = false              // send via MIDIReceived vs MIDISend
    var typeMask: UInt32 = MidiFilterGroup.allMask
    var channelMask: UInt16 = 0xFFFF              // bits 0…15 → channels 1…16
    var paused = false

    private var lock = os_unfair_lock_s()
    private var buffer: [MidiMessage] = []
    private let cap = 500

    init(uniqueID: MIDIUniqueID) { self.uniqueID = uniqueID }

    func append(_ m: MidiMessage) {
        os_unfair_lock_lock(&lock)
        buffer.append(m)
        if buffer.count > cap { buffer.removeFirst(buffer.count - cap) }
        os_unfair_lock_unlock(&lock)
    }

    func snapshot() -> [MidiMessage] {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return buffer
    }

    func clear() {
        os_unfair_lock_lock(&lock)
        buffer.removeAll(keepingCapacity: true)
        os_unfair_lock_unlock(&lock)
    }

    /// Does a message pass the current type/channel filters?
    func passes(group: MidiFilterGroup, channel: Int?) -> Bool {
        if typeMask & group.bit == 0 { return false }
        if let ch = channel, channelMask & (1 << UInt16(ch - 1)) == 0 { return false }
        return true
    }
}
