import AVFoundation
import SwiftUI

@main
struct LilaSGalApp: App {
    @StateObject private var store = GameLibraryStore()

    init() {
        LaunchDiagnostics.installCrashHandlersIfNeeded()
        configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(store: store)
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
    }
}
