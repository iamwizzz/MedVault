import AVFoundation
import AVKit
import SwiftUI

struct TelegramVideoPlayerView: View {
    let title: String
    let stableId: String
    let telegramFileId: Int
    let fileSizeBytes: Int64
    let mimeType: String
    let localFilePath: String?

    @StateObject private var watchHistory = WatchHistoryStore.shared
    @State private var player: AVPlayer?
    @State private var resourceLoader: TelegramStreamResourceLoader?
    @State private var timeObserverToken: Any?
    @State private var errorMessage: String?

    init(lecture: TelegramLecture, localFilePath: String? = nil) {
        self.title = lecture.title
        self.stableId = lecture.stableId
        self.telegramFileId = lecture.fileId
        self.fileSizeBytes = lecture.fileSizeBytes
        self.mimeType = lecture.mimeType
        self.localFilePath = localFilePath
    }

    init(downloaded: DownloadedLecture) {
        self.title = downloaded.name
        self.stableId = downloaded.fileId
        self.telegramFileId = downloaded.telegramFileId
        self.fileSizeBytes = 0
        self.mimeType = downloaded.mimeType
        self.localFilePath = downloaded.localPath
    }

    var body: some View {
        VStack(spacing: 16) {
            if let errorMessage {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title)
                        .foregroundStyle(MedVaultTheme.accentRed)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 240)
                .background(MedVaultTheme.bgSurfacePrimary)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else if let player {
                VideoPlayer(player: player)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                ProgressView("Preparing stream...")
                    .frame(maxWidth: .infinity)
                    .frame(height: 240)
                    .background(MedVaultTheme.bgSurfacePrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(MedVaultTheme.textPrimary)

                HStack(spacing: 12) {
                    Label(
                        localFilePath != nil ? "Playing Offline" : "Streaming via TDLib",
                        systemImage: localFilePath != nil ? "internaldrive.fill" : "dot.radiowaves.left.and.right"
                    )
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.accentPrimary)

                    if let record = watchHistory.record(for: stableId), record.durationMs > 0 {
                        let pct = Int((Double(record.positionMs) / Double(record.durationMs)) * 100)
                        Text("\(min(max(pct, 0), 100))% watched")
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            Spacer()
        }
        .padding(16)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: startPlayback)
        .onDisappear(perform: stopPlayback)
    }

    private func startPlayback() {
        configureAudioSession()

        let playerItem: AVPlayerItem
        if let localFilePath, FileManager.default.fileExists(atPath: localFilePath) {
            playerItem = AVPlayerItem(url: URL(fileURLWithPath: localFilePath))
        } else {
            let loader = TelegramStreamResourceLoader(
                fileId: telegramFileId,
                expectedSize: fileSizeBytes,
                mimeType: mimeType
            )
            guard let asset = loader.makeAsset() else {
                errorMessage = "Could not create Telegram stream URL."
                return
            }
            self.resourceLoader = loader
            playerItem = AVPlayerItem(asset: asset)
        }

        let avPlayer = AVPlayer(playerItem: playerItem)
        avPlayer.automaticallyWaitsToMinimizeStalling = true

        if let saved = watchHistory.record(for: stableId),
           !saved.completed,
           saved.positionMs > 2_000 {
            let target = CMTime(value: saved.positionMs, timescale: 1000)
            avPlayer.seek(to: target)
        }

        let interval = CMTime(seconds: 5.0, preferredTimescale: 1)
        let capturedId = stableId
        let capturedTitle = title
        let token = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak avPlayer] time in
            guard let avPlayer,
                  let duration = avPlayer.currentItem?.duration,
                  duration.isNumeric,
                  duration.seconds > 0 else { return }
            let posMs = Int64(max(0, time.seconds) * 1000)
            let durMs = Int64(duration.seconds * 1000)
            Task { @MainActor in
                WatchHistoryStore.shared.updateProgress(
                    fileId: capturedId,
                    name: capturedTitle,
                    positionMs: posMs,
                    durationMs: durMs
                )
            }
        }

        self.timeObserverToken = token
        self.player = avPlayer
        avPlayer.play()
    }

    private func stopPlayback() {
        if let player {
            if let duration = player.currentItem?.duration, duration.isNumeric, duration.seconds > 0 {
                let posMs = Int64(max(0, player.currentTime().seconds) * 1000)
                let durMs = Int64(duration.seconds * 1000)
                WatchHistoryStore.shared.updateProgress(
                    fileId: stableId,
                    name: title,
                    positionMs: posMs,
                    durationMs: durMs
                )
            }
            if let token = timeObserverToken {
                player.removeTimeObserver(token)
            }
            player.pause()
        }
        timeObserverToken = nil
        player = nil
        resourceLoader?.cancelAll()
        resourceLoader = nil
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }
}
