import AVFoundation
import Combine
import Foundation
import UIKit

@MainActor
final class PlayerManager: ObservableObject {
    static let shared = PlayerManager()

    @Published var activeLecture: TelegramLecture?
    @Published var activeDownloaded: DownloadedLecture?
    @Published var playlist: [TelegramLecture] = []
    @Published var isPresentedFullscreen = false
    @Published var isMiniPlayerVisible = false

    @Published var player: AVPlayer?
    @Published var isPlaying = false
    @Published var currentSeconds: Double = 0
    @Published var durationSeconds: Double = 0
    @Published var playbackRate: Float = AppSettingsStore.shared.playbackSpeed
    @Published var loopStartSeconds: Double?
    @Published var loopEndSeconds: Double?

    private var resourceLoader: TelegramStreamResourceLoader?
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var pendingSeekMs: Int64?

    var currentStableId: String? {
        activeLecture?.stableId ?? activeDownloaded?.fileId
    }

    var currentTitle: String {
        activeLecture?.displayTitle ?? activeDownloaded?.name ?? "Lecture"
    }

    var currentSubject: String {
        activeLecture?.subjectName ?? ""
    }

    private init() {}

    func open(lecture: TelegramLecture, playlist: [TelegramLecture] = [], seekToMs: Int64? = nil) {
        if currentStableId == lecture.stableId, player != nil {
            if let seekToMs {
                seek(toSeconds: Double(seekToMs) / 1000.0)
            }
            isMiniPlayerVisible = false
            isPresentedFullscreen = true
            return
        }

        tearDownPlayer()
        self.activeLecture = lecture
        self.activeDownloaded = nil
        self.playlist = playlist
        self.pendingSeekMs = seekToMs
        self.isMiniPlayerVisible = false
        self.isPresentedFullscreen = true

        let localPath = DownloadStore.shared.localLecturePath(for: lecture.stableId)
        startPlayer(
            stableId: lecture.stableId,
            title: lecture.displayTitle,
            fileId: lecture.fileId,
            fileSizeBytes: lecture.fileSizeBytes,
            mimeType: lecture.mimeType,
            localPath: localPath
        )
    }

    func open(downloaded: DownloadedLecture, seekToMs: Int64? = nil) {
        if currentStableId == downloaded.fileId, player != nil {
            if let seekToMs {
                seek(toSeconds: Double(seekToMs) / 1000.0)
            }
            isMiniPlayerVisible = false
            isPresentedFullscreen = true
            return
        }

        tearDownPlayer()
        self.activeLecture = nil
        self.activeDownloaded = downloaded
        self.playlist = []
        self.pendingSeekMs = seekToMs
        self.isMiniPlayerVisible = false
        self.isPresentedFullscreen = true

        startPlayer(
            stableId: downloaded.fileId,
            title: downloaded.name,
            fileId: downloaded.telegramFileId,
            fileSizeBytes: 0,
            mimeType: downloaded.mimeType,
            localPath: downloaded.localPath
        )
    }

    func minimizeToMiniPlayer() {
        isPresentedFullscreen = false
        isMiniPlayerVisible = (player != nil)
    }

    func expandFromMiniPlayer() {
        guard player != nil else { return }
        isMiniPlayerVisible = false
        isPresentedFullscreen = true
    }

    func closeCompletely() {
        saveProgressNow()
        tearDownPlayer()
        activeLecture = nil
        activeDownloaded = nil
        playlist = []
        isPresentedFullscreen = false
        isMiniPlayerVisible = false
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
            isPlaying = false
            saveProgressNow()
        } else {
            player.play()
            player.rate = playbackRate
            isPlaying = true
        }
    }

    func seek(by deltaSeconds: Double) {
        seek(toSeconds: max(0, currentSeconds + deltaSeconds))
    }

    func seek(toSeconds seconds: Double) {
        guard let player else { return }
        let clamped = max(0, durationSeconds > 0 ? min(seconds, durationSeconds) : seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentSeconds = clamped
        saveProgressNow()
    }

    func setSpeed(_ speed: Float) {
        playbackRate = speed
        AppSettingsStore.shared.playbackSpeed = speed
        if isPlaying {
            player?.rate = speed
        }
    }

    func captureCurrentFrame(completion: @escaping (UIImage?) -> Void) {
        guard let asset = player?.currentItem?.asset else {
            completion(nil)
            return
        }
        let time = player?.currentTime() ?? .zero
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

        DispatchQueue.global(qos: .userInitiated).async {
            let cgImage = try? generator.copyCGImage(at: time, actualTime: nil)
            let uiImage = cgImage.map { UIImage(cgImage: $0) }
            DispatchQueue.main.async {
                completion(uiImage)
            }
        }
    }

    // MARK: - Internal

    private func startPlayer(
        stableId: String,
        title: String,
        fileId: Int,
        fileSizeBytes: Int64,
        mimeType: String,
        localPath: String?
    ) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)

        let item: AVPlayerItem
        if let localPath, FileManager.default.fileExists(atPath: localPath) {
            item = AVPlayerItem(url: URL(fileURLWithPath: localPath))
        } else {
            let loader = TelegramStreamResourceLoader(
                fileId: fileId,
                expectedSize: fileSizeBytes,
                mimeType: mimeType
            )
            guard let asset = loader.makeAsset() else { return }
            self.resourceLoader = loader
            item = AVPlayerItem(asset: asset)
        }

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        self.player = avPlayer
        self.playbackRate = AppSettingsStore.shared.playbackSpeed

        statusObserver = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            guard observedItem.status == .readyToPlay else { return }
            Task { @MainActor [weak self] in
                self?.handleReadyToPlay(stableId: stableId)
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        var lastSaveTime: TimeInterval = 0
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player else { return }
                let sec = max(0, time.seconds.isFinite ? time.seconds : 0)
                self.currentSeconds = sec
                if let dur = player.currentItem?.duration, dur.isNumeric, dur.seconds > 0 {
                    self.durationSeconds = dur.seconds
                }
                self.isPlaying = (player.timeControlStatus == .playing)

                if let a = self.loopStartSeconds, let b = self.loopEndSeconds, b > a, sec >= b {
                    self.seek(toSeconds: a)
                }

                let now = Date().timeIntervalSince1970
                if now - lastSaveTime >= 5.0 {
                    lastSaveTime = now
                    self.saveProgressNow()
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isPlaying = false
                self?.saveProgressNow()
            }
        }

        avPlayer.play()
        avPlayer.rate = playbackRate
        isPlaying = true
    }

    private func handleReadyToPlay(stableId: String) {
        if let dur = player?.currentItem?.duration, dur.isNumeric, dur.seconds > 0 {
            durationSeconds = dur.seconds
        }
        if let overrideMs = pendingSeekMs {
            pendingSeekMs = nil
            seek(toSeconds: Double(overrideMs) / 1000.0)
            return
        }
        if let saved = WatchHistoryStore.shared.record(for: stableId),
           saved.durationMs > 0,
           Double(saved.positionMs) / Double(saved.durationMs) < 0.96,
           saved.positionMs > 2_000 {
            seek(toSeconds: Double(saved.positionMs) / 1000.0)
        }
    }

    private func saveProgressNow() {
        guard let stableId = currentStableId, durationSeconds > 0 else { return }
        WatchHistoryStore.shared.updateProgress(
            fileId: stableId,
            name: currentTitle,
            positionMs: Int64(currentSeconds * 1000),
            durationMs: Int64(durationSeconds * 1000)
        )
    }

    private func tearDownPlayer() {
        if let token = timeObserver {
            player?.removeTimeObserver(token)
        }
        timeObserver = nil
        statusObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
        resourceLoader?.cancelAll()
        resourceLoader = nil
        isPlaying = false
        currentSeconds = 0
        durationSeconds = 0
        loopStartSeconds = nil
        loopEndSeconds = nil
    }
}
