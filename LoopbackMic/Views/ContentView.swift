import SwiftUI

struct ContentView: View {
    @EnvironmentObject var engine: LoopbackEngine

    var body: some View {
        VStack(spacing: 0) {
            header
            if engine.loopbackAttenuated { levelWarning }
            Divider()
            HStack(spacing: 0) {
                SourcePickerPanel()
                Divider()
                rightPane
            }
        }
        .frame(minWidth: 780, minHeight: 440)
    }

    private var rightPane: some View {
        Group {
            if engine.sources.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(engine.sources) { source in
                            SourceRow(config: source,
                                      meter: engine.meters[source.id] ?? MeterSnapshot(),
                                      onRemove: { engine.removeSource(source) })
                        }
                    }
                    .padding(12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: engine.loopbackReady ? "mic.circle.fill" : "mic.slash.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(engine.loopbackReady ? .green : .orange)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Mic device").font(.caption).foregroundStyle(.secondary)
                    TextField("Loopback Mic", text: $engine.micName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .onSubmit { engine.applyMicName() }
                        .help("Rename the virtual microphone other apps see. Press Enter to apply.")
                }
                Text(engine.statusMessage).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Text("Output").font(.caption2).foregroundStyle(.secondary)
            MasterMeter(peak: engine.masterPeak)
                .frame(width: 70, height: 22)
        }
        .padding(12)
    }

    private var levelWarning: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.slash.fill").foregroundStyle(.orange)
            Text("BlackHole is muted or below full volume — apps using the mic will hear it quiet or silent.")
                .font(.caption)
            Spacer()
            Button("Set to 100%") { engine.restoreLoopbackLevel() }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "waveform.badge.plus").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("No sources yet").font(.title3)
            Text("Pick a running app from the list on the left\nto route its audio into the virtual mic.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Simple horizontal peak bar for the master mix.
struct MasterMeter: View {
    var peak: Float
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .separatorColor))
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [.green, .yellow, .red], startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * CGFloat(min(max(peak, 0), 1)))
                    .animation(.linear(duration: 0.05), value: peak)
            }
        }
    }
}
