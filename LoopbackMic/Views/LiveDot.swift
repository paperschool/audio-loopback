import SwiftUI

/// Flashing green dot when the process is outputting audio, dim static dot when not.
struct LiveDot: View {
    var active: Bool
    @State private var animate = false

    var body: some View {
        Circle()
            .fill(active ? Color.green : Color.secondary.opacity(0.35))
            .frame(width: 9, height: 9)
            .shadow(color: active && animate ? .green.opacity(0.9) : .clear, radius: 4)
            .scaleEffect(active && animate ? 1.0 : 0.7)
            .onAppear { if active { startPulse() } }
            .onChange(of: active) { _, on in
                if on { startPulse() } else { withAnimation(.default) { animate = false } }
            }
    }

    private func startPulse() {
        animate = false
        withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { animate = true }
    }
}
