import SwiftUI

@main
struct LoopbackMicApp: App {
    @StateObject private var loopback = LoopbackEngine()
    @StateObject private var midi = MidiEngine()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(loopback)
                .environmentObject(midi)
                .onAppear { loopback.start(); midi.start() }
                .onDisappear { loopback.shutdown(); midi.shutdown() }
        }
        .windowResizability(.contentMinSize)
    }
}
