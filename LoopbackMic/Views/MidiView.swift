import SwiftUI
import CoreMIDI

struct MidiView: View {
    @EnvironmentObject var engine: MidiEngine

    var body: some View {
        HSplitView {
            deviceList
                .frame(minWidth: 200, idealWidth: 230, maxWidth: 300)
            middlePanel
                .frame(minWidth: 240, idealWidth: 280, maxWidth: 360)
            throughputTable
                .frame(minWidth: 320)
        }
    }

    // MARK: left — device list

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("MIDI Sources").font(.headline).padding(.horizontal, 12).padding(.vertical, 10)
            Divider()
            List(selection: $engine.selectedID) {
                ForEach(engine.sources) { s in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(s.online ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.name.isEmpty ? "Unknown" : s.name).font(.system(size: 12, weight: .medium))
                            if s.isVirtual {
                                Text("virtual").font(.caption2).foregroundStyle(.secondary)
                            } else if !s.manufacturer.isEmpty {
                                Text(s.manufacturer).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                    .tag(s.uniqueID)
                }
            }
            .listStyle(.sidebar)
        }
    }

    // MARK: middle — metadata + options

    private var middlePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let ep = engine.selectedEndpoint {
                    metadata(ep)
                    Divider()
                    options
                } else {
                    Text("Select a MIDI source").foregroundStyle(.secondary).padding()
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func metadata(_ ep: MidiEndpointInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ep.name.isEmpty ? "Unknown" : ep.name).font(.headline)
            metaRow("Manufacturer", ep.manufacturer)
            metaRow("Model", ep.model)
            metaRow("Driver", ep.driver)
            metaRow("Unique ID", String(ep.uniqueID))
            metaRow("Status", ep.online ? "Online" : "Offline")
            metaRow("Type", ep.isVirtual ? "Virtual" : "Hardware / App")
        }
    }

    private func metaRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
            Text(value.isEmpty ? "—" : value).font(.caption).textSelection(.enabled)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Options").font(.headline)

            // Route-to destination
            VStack(alignment: .leading, spacing: 4) {
                Text("Route to").font(.caption).foregroundStyle(.secondary)
                Picker("", selection: $engine.routeTargetID) {
                    Text("None").tag(MIDIUniqueID?.none)
                    ForEach(engine.destinations) { d in
                        Text(d.name.isEmpty ? "Unknown" : d.name).tag(Optional(d.uniqueID))
                    }
                }
                .labelsHidden()
            }

            // Message-type filter
            VStack(alignment: .leading, spacing: 4) {
                Text("Message types").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 6)], alignment: .leading, spacing: 4) {
                    ForEach(MidiFilterGroup.allCases) { g in
                        Toggle(g.rawValue, isOn: groupBinding(g))
                            .toggleStyle(.checkbox).font(.caption)
                    }
                }
            }

            // Channel filter
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Channels").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("All") { engine.enabledChannels = Set(1...16) }.buttonStyle(.link).font(.caption2)
                    Button("None") { engine.enabledChannels = [] }.buttonStyle(.link).font(.caption2)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 4), count: 8), spacing: 4) {
                    ForEach(1...16, id: \.self) { ch in
                        let on = engine.enabledChannels.contains(ch)
                        Text("\(ch)")
                            .font(.caption2).monospacedDigit()
                            .frame(width: 28, height: 22)
                            .background(RoundedRectangle(cornerRadius: 5)
                                .fill(on ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.15)))
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .onTapGesture {
                                if on { engine.enabledChannels.remove(ch) } else { engine.enabledChannels.insert(ch) }
                            }
                    }
                }
            }

            // Pause / clear
            HStack {
                Toggle("Pause", isOn: $engine.paused).toggleStyle(.switch)
                Spacer()
                Button("Clear log") { engine.clearLog() }
            }
        }
    }

    // MARK: right — throughput

    private var throughputTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Throughput").font(.headline)
                Spacer()
                Text("\(engine.messages.count) shown").font(.caption2).foregroundStyle(.secondary)
                if engine.paused {
                    Text("PAUSED").font(.caption2).bold().foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            Divider()
            Table(engine.messages) {
                TableColumn("Time") { Text(Self.timeString($0.time)).monospacedDigit().font(.caption) }
                    .width(min: 88, ideal: 96)
                TableColumn("Type") { Text($0.category).font(.caption) }
                    .width(min: 80, ideal: 110)
                TableColumn("Ch") { Text($0.channel.map(String.init) ?? "—").monospacedDigit().font(.caption) }
                    .width(min: 30, ideal: 40)
                TableColumn("Detail") { Text($0.detail).font(.caption) }
                    .width(min: 60, ideal: 90)
                TableColumn("D1 / D2") { Text("\($0.d1) / \($0.d2)").monospacedDigit().font(.caption) }
                    .width(min: 60, ideal: 80)
            }
        }
    }

    // MARK: helpers

    private func groupBinding(_ g: MidiFilterGroup) -> Binding<Bool> {
        Binding(get: { engine.enabledGroups.contains(g) },
                set: { on in if on { engine.enabledGroups.insert(g) } else { engine.enabledGroups.remove(g) } })
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f
    }()
    private static func timeString(_ d: Date) -> String { timeFormatter.string(from: d) }
}
