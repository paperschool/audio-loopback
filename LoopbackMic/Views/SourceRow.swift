import SwiftUI

struct SourceRow: View {
    @ObservedObject var config: SourceConfig
    var meter: MeterSnapshot
    var onRemove: () -> Void

    static let maxGain = 8.0
    // Magnet snap points (as gain multipliers): 50/100/200/500/600/700/800 %.
    static let snapGains: [Double] = [0.5, 1, 2, 5, 6, 7, 8]
    private static let snapWindow = 0.02   // in 0...1 slider-position space

    private var gainBinding: Binding<Double> {
        Binding(
            get: { Self.gainToPos(config.gain) },
            set: { pos in
                if let g = Self.snapGains.first(where: { abs(Self.gainToPos($0) - pos) < Self.snapWindow }) {
                    config.gain = g
                } else {
                    config.gain = Self.posToGain(pos)
                }
            })
    }
    // Piecewise: 0..0.5 → 0..100% (fine trim), 0.5..1 → 100..800% (aggressive).
    private static func posToGain(_ p: Double) -> Double {
        p <= 0.5 ? p * 2 : 1 + (p - 0.5) / 0.5 * (maxGain - 1)
    }
    private static func gainToPos(_ g: Double) -> Double {
        g <= 1 ? g / 2 : 0.5 + (min(g, maxGain) - 1) / (maxGain - 1) * 0.5
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: $config.enabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Route this source to the virtual mic")

            if let icon = config.process.icon {
                Image(nsImage: icon).resizable().frame(width: 28, height: 28)
            } else {
                Image(systemName: "app.dashed").frame(width: 28, height: 28)
            }

            VStack(alignment: .leading, spacing: 4) {
                TextField("Name", text: $config.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                Text(config.process.bundleID.isEmpty ? "pid \(config.process.pid)" : config.process.bundleID)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 150, alignment: .leading)

            // Gain — flexible width, with snap detents drawn beneath the track.
            VStack(spacing: 2) {
                Slider(value: gainBinding, in: 0...1)
                GainTicks(positions: Self.snapGains.map(Self.gainToPos))
                    .frame(height: 5)
                Text(String(format: "%.0f%%", config.gain * 100))
                    .font(.caption2).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .frame(minWidth: 160)
            .disabled(!config.enabled)

            // Equalizer
            EqualizerView(bands: meter.bands, active: config.enabled)
                .frame(width: 70, height: 34)

            Button(role: .destructive, action: onRemove) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove source")
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .opacity(config.enabled ? 1 : 0.6)
    }
}

/// Small tick marks under the gain slider showing the snap detents.
private struct GainTicks: View {
    let positions: [Double]
    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 10           // roughly the slider thumb radius
            let w = geo.size.width - inset * 2
            ForEach(positions.indices, id: \.self) { i in
                Capsule()
                    .fill(Color.secondary.opacity(0.55))
                    .frame(width: 2, height: 5)
                    .position(x: inset + CGFloat(positions[i]) * w, y: geo.size.height / 2)
            }
        }
        .allowsHitTesting(false)
    }
}
