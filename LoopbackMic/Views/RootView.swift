import SwiftUI

struct RootView: View {
    enum Tab: String, CaseIterable {
        case audio = "Audio"
        case midi = "MIDI"
        var icon: String { self == .audio ? "waveform" : "pianokeys" }
    }
    @State private var tab: Tab = .audio

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            Group {
                switch tab {
                case .audio: ContentView()
                case .midi:  MidiView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 480)
    }

    private var tabBar: some View {
        HStack(spacing: 10) {
            ForEach(Tab.allCases, id: \.self) { t in
                Button { tab = t } label: {
                    HStack(spacing: 7) {
                        Image(systemName: t.icon)
                        Text(t.rawValue)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7)
                        .fill(tab == t ? Color.accentColor.opacity(0.18) : .clear))
                    .foregroundStyle(tab == t ? Color.accentColor : Color.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)   // left-aligns tabs; bar fills full width
        }
        .padding(.horizontal, 12)
        .frame(height: 46)                       // fixed height across tabs
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}
