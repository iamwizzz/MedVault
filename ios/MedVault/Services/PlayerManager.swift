@preconcurrency import AVFoundation
import Combine
import Foundation
import UIKit

@MainActor
final class PlayerManager: ObservableObject {
    enum PlaybackState: Equatable {
        case idle
        case preparing
        case ready
        case playing
        case paused
        case buffering
        case ended
        case failed(String)
    }

    static let shared = PlayerManager()

    @Published var activeLecture: TelegramLecture?
    @Published var activeDownloaded: DownloadedLecture?
    @Published var playlist: [TelegramLecture] = []
    @Published var isPresentedFullscreen = false
    @Published var isMiniPlayerVisible = false
    @Published var isPictureInPictureActive = false

    @Published var player: AVPlayer?
    @Published var playbackState: PlaybackState = .idle
    @Published var isPlaying = false
    @Published var currentSeconds: Double = 0
    @Published var durationSeconds: Double = 0
    @Published var playbackRate: Float = AppSettingsStore.shared.playbackSpeed
    @Published var loopStartSeconds: Double?
    @Published var loopEndSeconds: Double?
    @Published var autoPlayCountdown: Int?
    @Published var audioSessionError: String?

    private var activePlayerItem: AVPlayerItem?
    private var resourceLoader: TelegramStreamResourceLoader?
    private var timeObserver: Any?
    private var timeObserverPlayer: AVPlayer?
    private var statusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var itemErrorObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var pendingSeekMs: Int64?
    private var isTempBoostActive = false
    private var userInitiatedPause = false
    private var lastLoopSeekAt: TimeInterval = 0
    private var autoPlayTask: Task<Void, Never>?

    var currentStableId: String? {
        activeLecture?.stableId ?? activeDownloaded?.fileId
    }

    var currentTitle: String {
        activeLecture?.displayTitle ?? activeDownloaded?.name ?? "Lecture"
    }

    var currentSubject: String {
        activeLecture?.subjectName ?? ""
    }

    var nextLectureInPlaylist: TelegramLecture? {
        guard let currentId = activeLecture?.stableId,
              let idx = playlist.firstIndex(where: { $0.stableId == currentId }),
              idx + 1 < playlist.count else {
            return nil
        }
        return playlist[idx + 1]
    }

    private init() {}

    func open(lecture: TelegramLecture, playlist: [TelegramLecture] = [], seekToMs: Int64? = nil) {
        cancelAutoPlayNext()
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
        cancelAutoPlayNext()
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

    func retryCurrent() {
        if let lecture = activeLecture {
            let savedPosMs = Int64(currentSeconds * 1000)
            tearDownPlayer()
            pendingSeekMs = savedPosMs > 2_000 ? savedPosMs : nil
            let localPath = DownloadStore.shared.localLecturePath(for: lecture.stableId)
            startPlayer(
                stableId: lecture.stableId,
                title: lecture.displayTitle,
                fileId: lecture.fileId,
                fileSizeBytes: lecture.fileSizeBytes,
                mimeType: lecture.mimeType,
                localPath: localPath
            )
        } else if let downloaded = activeDownloaded {
            tearDownPlayer()
            startPlayer(
                stableId: downloaded.fileId,
                title: downloaded.name,
                fileId: downloaded.telegramFileId,
                fileSizeBytes: 0,
                mimeType: downloaded.mimeType,
                localPath: downloaded.localPath
            )
        }
    }

    func minimizeToMiniPlayer() {
        isPresentedFullscreen = false
        isMiniPlayerVisible = (player != nil && !isPictureInPictureActive)
    }

    func expandFromMiniPlayer() {
        guard player != nil else { return }
        isMiniPlayerVisible = false
        isPresentedFullscreen = true
    }

    func closeCompletely() {
        cancelAutoPlayNext()
        saveProgressNow()
        tearDownPlayer()
        activeLecture = nil
        activeDownloaded = nil
        playlist = []
        isPresentedFullscreen = false
        isMiniPlayerVisible = false
        isPictureInPictureActive = false
    }

    func togglePlayPause() {
        guard let player else { return }
        cancelAutoPlayNext()
        if player.timeControlStatus == .playing || (!userInitiatedPause && player.rate > 0) {
            userInitiatedPause = true
            player.pause()
            isPlaying = false
            playbackState = .paused
            saveProgressNow()
        } else {
            userInitiatedPause = false
            if playbackState == .ended {
                seek(toSeconds: 0)
            }
            player.play()
            player.rate = isTempBoostActive ? 2.0 : playbackRate
        }
    }

    func seek(by deltaSeconds: Double) {
        seek(toSeconds: max(0, currentSeconds + deltaSeconds))
    }

    func seek(toSeconds seconds: Double) {
        guard let player, let item = activePlayerItem else { return }
        let clamped = max(0, durationSeconds > 0 ? min(seconds, durationSeconds) : seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        let wasPlaying = !userInitiatedPause && (player.timeControlStatus == .playing || playbackState == .playing || playbackState == .buffering)
        let targetRate = isTempBoostActive ? 2.0 : playbackRate

        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item, weak player] finished in
            Task { @MainActor [weak self, weak item, weak player] in
                guard let self, let player, let item,
                      finished,
                      self.player === player,
                      self.activePlayerItem === item else { return }
                if wasPlaying && !self.userInitiatedPause {
                    if player.timeControlStatus != .playing {
                        player.play()
                    }
                    player.rate = targetRate
                }
            }
        }
        currentSeconds = clamped
        saveProgressNow()
    }

    func setSpeed(_ speed: Float) {
        playbackRate = speed
        AppSettingsStore.shared.playbackSpeed = speed
        if !isTempBoostActive && !userInitiatedPause && (player?.timeControlStatus == .playing) {
            player?.rate = speed
        }
    }

    func setTemporaryBoost(_ active: Bool) {
        isTempBoostActive = active
        guard let player, !userInitiatedPause, player.timeControlStatus == .playing else { return }
        player.rate = active ? 2.0 : playbackRate
    }

    func cancelAutoPlayNext() {
        autoPlayTask?.cancel()
        autoPlayTask = nil
        autoPlayCountdown = nil
    }

    func playNextNow() {
        guard let next = nextLectureInPlaylist else {
            cancelAutoPlayNext()
            return
        }
        open(lecture: next, playlist: playlist)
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
        configureAudioSession()
        userInitiatedPause = false
        playbackState = .preparing
        isPlaying = false
        audioSessionError = nil

        let item: AVPlayerItem
        if let localPath, FileManager.default.fileExists(atPath: localPath) {
            item = AVPlayerItem(url: URL(fileURLWithPath: localPath))
        } else {
            let loader = TelegramStreamResourceLoader(
                fileId: fileId,
                expectedSize: fileSizeBytes,
                mimeType: mimeType
            )
            guard let asset = loader.makeAsset() else {
                playbackState = .failed("Unable to initialize stream.")
                return
            }
            self.resourceLoader = loader
            item = AVPlayerItem(asset: asset)
        }

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        self.activePlayerItem = item
        self.player = avPlayer
        self.playbackRate = AppSettingsStore.shared.playbackSpeed

        statusObserver = item.observe(\.status, options: [.new]) { [weak self, weak item] observedItem, _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item,
                      observedItem === item,
                      self.activePlayerItem === item else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.handleReadyToPlay(stableId: stableId, item: item)
                case .failed:
                    let msg = observedItem.error?.localizedDescription ?? "Playback failed."
                    self.playbackState = .failed(msg)
                    self.isPlaying = false
                default:
                    break
                }
            }
        }

        itemErrorObserver = item.observe(\.error, options: [.new]) { [weak self, weak item] observedItem, _ in
            guard let err = observedItem.error else { return }
            Task { @MainActor [weak self, weak item] in
                guard let self, let item,
                      observedItem === item,
                      self.activePlayerItem === item else { return }
                self.playbackState = .failed(err.localizedDescription)
                self.isPlaying = false
            }
        }

        timeControlObserver = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self, weak avPlayer] observedPlayer, _ in
            Task { @MainActor [weak self, weak avPlayer] in
                guard let self, let avPlayer,
                      observedPlayer === avPlayer,
                      self.player === avPlayer else { return }
                self.syncStateFromPlayer(avPlayer)
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        var lastSaveTime: TimeInterval = 0
        timeObserverPlayer = avPlayer
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak avPlayer] time in
            Task { @MainActor [weak self, weak avPlayer] in
                guard let self, let avPlayer, self.player === avPlayer else { return }
                let sec = max(0, time.seconds.isFinite ? time.seconds : 0)
                self.currentSeconds = sec
                if let dur = avPlayer.currentItem?.duration, dur.isNumeric, dur.seconds > 0 {
                    self.durationSeconds = dur.seconds
                }

                if let a = self.loopStartSeconds, let b = self.loopEndSeconds, b > a, sec >= b {
                    let now = Date().timeIntervalSince1970
                    if now - self.lastLoopSeekAt > 0.6 {
                        self.lastLoopSeekAt = now
                        self.seek(toSeconds: a)
                    }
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
        ) { [weak self, weak item] _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.activePlayerItem === item else { return }
                self.handlePlaybackEnded()
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let typeRaw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
            let optionsRaw = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            Task { @MainActor [weak self] in
                guard let self, let typeRaw,
                      let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                if type == .began {
                    self.player?.pause()
                    self.isPlaying = false
                    if case .failed = self.playbackState { return }
                    self.playbackState = .paused
                    self.saveProgressNow()
                } else if type == .ended {
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                    if options.contains(.shouldResume) && !self.userInitiatedPause {
                        self.player?.play()
                        self.player?.rate = self.isTempBoostActive ? 2.0 : self.playbackRate
                    }
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let reasonRaw = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
            Task { @MainActor [weak self] in
                guard let self, let reasonRaw,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
                      reason == .oldDeviceUnavailable else { return }
                self.userInitiatedPause = true
                self.player?.pause()
                self.isPlaying = false
                self.playbackState = .paused
                self.saveProgressNow()
            }
        }

        // Request playback; actual .playing state is only set once AVPlayer confirms via timeControlStatus.
        avPlayer.play()
        avPlayer.rate = playbackRate
    }

    /// Exposed for unit testing state transitions against a mock/observed AVPlayer.
    func syncStateFromPlayer(_ observedPlayer: AVPlayer) {
        guard self.player === observedPlayer else { return }
        switch observedPlayer.timeControlStatus {
        case .playing:
            isPlaying = true
            playbackState = .playing
            let desired = isTempBoostActive ? 2.0 : playbackRate
            if abs(observedPlayer.rate - desired) > 0.01 {
                observedPlayer.rate = desired
            }
        case .waitingToPlayAtSpecifiedRate:
            isPlaying = false
            if case .failed = playbackState { break }
            playbackState = .buffering
        case .paused:
            isPlaying = false
            if playbackState == .ended || playbackState == .idle { break }
            if case .failed = playbackState { break }
            playbackState = .paused
        @unknown default:
            break
        }
    }

    private func handleReadyToPlay(stableId: String, item: AVPlayerItem) {
        guard activePlayerItem === item else { return }
        if case .preparing = playbackState {
            playbackState = .ready
        }
        if item.duration.isNumeric, item.duration.seconds > 0 {
            durationSeconds = item.duration.seconds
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

    private func handlePlaybackEnded() {
        isPlaying = false
        playbackState = .ended
        if durationSeconds > 0 {
            currentSeconds = durationSeconds
        }
        saveProgressNow()

        guard AppSettingsStore.shared.autoPlayNext, nextLectureInPlaylist != nil else { return }
        cancelAutoPlayNext()
        autoPlayTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for remaining in stride(from: 5, through: 1, by: -1) {
                self.autoPlayCountdown = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            self.autoPlayCountdown = nil
            self.playNextNow()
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
        cancelAutoPlayNext()
        if let token = timeObserver {
            timeObserverPlayer?.removeTimeObserver(token)
        }
        timeObserver = nil
        timeObserverPlayer = nil
        statusObserver = nil
        timeControlObserver = nil
        itemErrorObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        interruptionObserver = nil
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
        routeChangeObserver = nil

        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        activePlayerItem = nil
        resourceLoader?.cancelAll()
        resourceLoader = nil
        isTempBoostActive = false
        userInitiatedPause = false
        isPlaying = false
        playbackState = .idle
        currentSeconds = 0
        durationSeconds = 0
        loopStartSeconds = nil
        loopEndSeconds = nil
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            audioSessionError = error.localizedDescription
        }
    }
}
