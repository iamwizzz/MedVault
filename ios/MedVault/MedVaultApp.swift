import AVFoundation
import SwiftUI

@main
struct MedVaultApp: App {
    @StateObject private var authManager = TelegramAuthManager.shared

    init() {
        configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(authManager)
                .preferredColorScheme(.dark)
                .onAppear {
                    authManager.startIfNeeded()
                }
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            // Non-fatal in Run 1 scaffold; background audio will be wired with player in Run 2.
        }
    }
}
