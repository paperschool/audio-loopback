import SwiftUI

/// Left panel: "Add Source" title over a scrollable list of tappable audio
/// processes, each with a live (flashing) / stale (dim) dot.
struct SourcePickerPanel: View {
    @EnvironmentObject var engine: LoopbackEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Add Source").font(.headline)
                Spacer()
                Button { engine.refreshProcesses() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh list")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                LazyVStack(spacing: 2) {
                    if engine.available.isEmpty {
                        Text("No audio apps found")
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    }
                    ForEach(engine.available) { proc in
                        Button { engine.addSource(proc) } label: {
                            HStack(spacing: 8) {
                                if let icon = proc.icon {
                                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                                } else {
                                    Image(systemName: "app.dashed").frame(width: 18, height: 18)
                                }
                                Text(proc.name).font(.system(size: 12)).lineLimit(1)
                                Spacer(minLength: 6)
                                LiveDot(active: proc.isPlaying)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(HoverRowStyle())
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .frame(width: 240)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Subtle hover highlight for list rows.
private struct HoverRowStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(hovering ? Color.primary.opacity(0.08) : .clear)
                .padding(.horizontal, 6))
            .onHover { hovering = $0 }
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
