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
            LaunchFlowView {
                RootTabView()
            }
            .environmentObject(authManager)
            .preferredColorScheme(.dark)
            .task {
                authManager.startIfNeeded()
                await ContentFeedService.shared.syncIfNeeded(force: false)
            }
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            // Audio session will be re-activated when playback starts.
        }
    }
}
