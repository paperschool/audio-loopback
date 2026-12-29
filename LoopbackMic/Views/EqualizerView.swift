import SwiftUI

/// Compact 8-bar spectrum that shows a source is "firing".
struct EqualizerView: View {
    var bands: [Float]
    var active: Bool

    var body: some View {
        GeometryReader { geo in
            let count = max(bands.count, 1)
            let spacing: CGFloat = 2
            let barW = (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count)
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(0..<count, id: \.self) { i in
                    let v = CGFloat(min(max(bands[safe: i] ?? 0, 0), 1))
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(barColor(v))
                        .frame(width: barW, height: max(2, v * geo.size.height))
                        .animation(.linear(duration: 0.05), value: v)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .opacity(active ? 1 : 0.3)
        }
    }

    private func barColor(_ v: CGFloat) -> Color {
        active ? Color(hue: 0.33 - 0.33 * Double(v), saturation: 0.85, brightness: 0.95)
               : Color.gray
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
