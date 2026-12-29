import Foundation
import CoreAudio
import AppKit

/// A tappable audio process discovered from Core Audio.
/// `icon` is filled in once on the main thread (see LoopbackEngine) rather than
/// recomputed per render. Equality ignores the icon so list diffing is cheap.
struct AudioProcessInfo: Identifiable {
    let id: AudioObjectID          // the Core Audio process object id
    let pid: pid_t
    let bundleID: String
    let name: String
    var isPlaying: Bool
    var icon: NSImage? = nil
}

extension AudioProcessInfo: Equatable, Hashable {
    static func == (l: AudioProcessInfo, r: AudioProcessInfo) -> Bool {
        l.id == r.id && l.isPlaying == r.isPlaying && l.name == r.name
    }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Turn a bundle id into a readable name: drop the reverse-DNS prefix, split on
/// dots, and capitalize each remaining part.
/// "com.google.chrome.helper" -> "Google Chrome Helper"
func prettify(_ bundleID: String) -> String? {
    guard !bundleID.isEmpty else { return nil }
    var parts = bundleID.split(separator: ".").map(String.init)
    if parts.count > 1 { parts.removeFirst() }          // drop com / org / io / ...
    let pretty = parts
        .map { $0.isEmpty ? $0 : $0.prefix(1).uppercased() + $0.dropFirst() }
        .joined(separator: " ")
    return pretty.isEmpty ? nil : pretty
}

enum AudioProcessList {

    /// All audio-capable processes, best-effort named via the running app list.
    static func current() -> [AudioProcessInfo] {
        let addr = CA.address(kAudioHardwarePropertyProcessObjectList)
        let objects = CA.array(AudioObjectID(kAudioObjectSystemObject), addr, AudioObjectID.self)

        var result: [AudioProcessInfo] = []
        for obj in objects {
            let pid = CA.value(obj, CA.address(kAudioProcessPropertyPID), pid_t(0)) ?? -1
            guard pid > 0 else { continue }
            let bundleID = CA.string(obj, CA.address(kAudioProcessPropertyBundleID)) ?? ""
            let running = CA.value(obj, CA.address(kAudioProcessPropertyIsRunningOutput), UInt32(0)) ?? 0

            let app = NSRunningApplication(processIdentifier: pid)
            let name = app?.localizedName
                ?? prettify(bundleID)
                ?? "PID \(pid)"

            // Skip our own process and nameless system helpers with no bundle.
            if pid == ProcessInfo.processInfo.processIdentifier { continue }
            if bundleID.isEmpty && app?.localizedName == nil { continue }

            result.append(AudioProcessInfo(id: obj, pid: pid, bundleID: bundleID,
                                           name: name, isPlaying: running != 0))
        }
        // Currently-playing first, then alphabetical.
        return result.sorted {
            $0.isPlaying != $1.isPlaying ? $0.isPlaying
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
