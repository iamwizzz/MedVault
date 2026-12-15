import AVFoundation
import SwiftUI

struct TelegramOfflinePlayerView: View {
    @Environment(\.dismiss) private var dismiss
    let lecture: TelegramOfflineLecture
    @State private var player: AVPlayer?
    @State private var timeObserver: Any?
    @State private var completionObserver: NSObjectProtocol?
    @State private var hasFinished = false

    private var progressKey: String { "medvault.progress.\(lecture.id)" }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player {
                TelegramPlayerController(player: player).ignoresSafeArea()
            } else {
                ProgressView("Opening offline lecture…")
                    .tint(.white)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 16)
            .padding(.top, 12)
        }
        .onAppear {
            guard player == nil else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
            try? AVAudioSession.sharedInstance().setActive(true)
            let localPlayer = AVPlayer(url: URL(fileURLWithPath: lecture.localPath))
            player = localPlayer
            completionObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: localPlayer.currentItem,
                queue: .main
            ) { _ in
                hasFinished = true
                UserDefaults.standard.removeObject(forKey: progressKey)
            }
            let saved = UserDefaults.standard.double(forKey: progressKey)
            if saved > 0 {
                localPlayer.seek(to: CMTime(seconds: saved, preferredTimescale: 600))
            }
            timeObserver = localPlayer.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 5, preferredTimescale: 600),
                queue: .main
            ) { time in
                guard time.seconds.isFinite else { return }
                UserDefaults.standard.set(time.seconds, forKey: progressKey)
            }
            localPlayer.play()
        }
        .onDisappear {
            if let player {
                let current = player.currentTime().seconds
                if hasFinished {
                    UserDefaults.standard.removeObject(forKey: progressKey)
                } else if current.isFinite {
                    UserDefaults.standard.set(current, forKey: progressKey)
                }
                player.pause()
                if let timeObserver { player.removeTimeObserver(timeObserver) }
            }
            timeObserver = nil
            if let completionObserver { NotificationCenter.default.removeObserver(completionObserver) }
            completionObserver = nil
            player = nil
        }
        .statusBarHidden()
    }
}
