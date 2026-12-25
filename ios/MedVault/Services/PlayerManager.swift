@preconcurrency import AVFoundation
import AVKit
import Combine
import CoreImage
import Foundation
import MediaPlayer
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
    @Published var isPictureInPicturePossible = false
    @Published var isLandscapeFullscreen = false
    @Published var isFillMode = false

    @Published var player: AVPlayer?
    @Published var playbackState: PlaybackState = .idle
    @Published var isPlaying = false
    @Published var currentSeconds: Double = 0
    @Published var bufferedSeconds: Double = 0
    @Published var durationSeconds: Double = 0
    @Published var playbackRate: Float = AppSettingsStore.shared.playbackSpeed
    @Published var loopStartSeconds: Double?
    @Published var loopEndSeconds: Double?
    @Published var autoPlayCountdown: Int?
    @Published var audioSessionError: String?

    private weak var pipController: AVPictureInPictureController?
    private var pipPossibleObserver: NSKeyValueObservation?

    private var activePlayerItem: AVPlayerItem?
    private var activeVideoOutput: AVPlayerItemVideoOutput?
    private var activeStreamFileId: Int = 0
    private var playbackGeneration: UInt64 = 0
    private var resourceLoader: TelegramStreamResourceLoader?
    private var timeObserver: Any?
    private var timeObserverPlayer: AVPlayer?
    private var statusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var itemErrorObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var resignActiveObserver: NSObjectProtocol?
    private var remoteCommandsConfigured = false
    private var pendingSeekMs: Int64?
    private var seekGeneration: UInt64 = 0
    private var pendingSeekTarget: Double?
    private var isTempBoostActive = false
    private var userInitiatedPause = false
    private var lastLoopSeekAt: TimeInterval = 0
    private var lastNowPlayingUpdateAt: TimeInterval = 0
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

    var previousLectureInPlaylist: TelegramLecture? {
        guard let currentId = activeLecture?.stableId,
              let idx = playlist.firstIndex(where: { $0.stableId == currentId }),
              idx - 1 >= 0 else {
            return nil
        }
        return playlist[idx - 1]
    }

    var nextLectureInPlaylist: TelegramLecture? {
        guard let currentId = activeLecture?.stableId,
              let idx = playlist.firstIndex(where: { $0.stableId == currentId }),
              idx + 1 < playlist.count else {
            return nil
        }
        return playlist[idx + 1]
    }

    private init() {
        configureRemoteCommandsIfNeeded()
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.saveProgressNow()
            }
        }
    }

    // MARK: - PiP Registration

    func attachPictureInPictureController(_ controller: AVPictureInPictureController?) {
        pipPossibleObserver = nil
        pipController = controller
        guard let controller else {
            isPictureInPicturePossible = false
            return
        }
        isPictureInPicturePossible = controller.isPictureInPicturePossible
        pipPossibleObserver = controller.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] ctrl, _ in
            let possible = ctrl.isPictureInPicturePossible
            Task { @MainActor [weak self] in
                self?.isPictureInPicturePossible = possible
            }
        }
    }

    func togglePictureInPicture() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else if pipController.isPictureInPicturePossible {
            pipController.startPictureInPicture()
        }
    }

    func setLandscapeFullscreen(_ enabled: Bool) {
        isLandscapeFullscreen = enabled
        updateIdleTimer()
        if #available(iOS 16.0, *) {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
            let mask: UIInterfaceOrientationMask = enabled ? .landscape : .portrait
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }

    // MARK: - Open / Retry / Close

    func open(lecture: TelegramLecture, playlist: [TelegramLecture] = [], seekToMs: Int64? = nil) {
        cancelAutoPlayNext()
        if currentStableId == lecture.stableId, player != nil {
            if let seekToMs {
                seek(toSeconds: Double(seekToMs) / 1000.0)
            }
            isMiniPlayerVisible = false
            isPresentedFullscreen = true
            updateIdleTimer()
            return
        }

        let previousFileId = activeStreamFileId
        tearDownPlayer(releaseStream: previousFileId != lecture.fileId)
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
            fileName: lecture.fileName,
            localPath: localPath,
            chatId: lecture.chatId,
            messageId: lecture.messageId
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
            updateIdleTimer()
            return
        }

        tearDownPlayer(releaseStream: true)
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
            fileName: (downloaded.localPath as NSString).lastPathComponent,
            localPath: downloaded.localPath,
            chatId: downloaded.chatId,
            messageId: downloaded.messageId
        )
    }

    func retryCurrent() {
        if let lecture = activeLecture {
            let savedPosMs = Int64(currentSeconds * 1000)
            tearDownPlayer(releaseStream: true)
            pendingSeekMs = savedPosMs > 2_000 ? savedPosMs : nil
            let localPath = DownloadStore.shared.localLecturePath(for: lecture.stableId)
            startPlayer(
                stableId: lecture.stableId,
                title: lecture.displayTitle,
                fileId: lecture.fileId,
                fileSizeBytes: lecture.fileSizeBytes,
                mimeType: lecture.mimeType,
                fileName: lecture.fileName,
                localPath: localPath,
                chatId: lecture.chatId,
                messageId: lecture.messageId
            )
        } else if let downloaded = activeDownloaded {
            let savedPosMs = Int64(currentSeconds * 1000)
            tearDownPlayer(releaseStream: true)
            pendingSeekMs = savedPosMs > 2_000 ? savedPosMs : nil
            startPlayer(
                stableId: downloaded.fileId,
                title: downloaded.name,
                fileId: downloaded.telegramFileId,
                fileSizeBytes: 0,
                mimeType: downloaded.mimeType,
                fileName: (downloaded.localPath as NSString).lastPathComponent,
                localPath: downloaded.localPath,
                chatId: downloaded.chatId,
                messageId: downloaded.messageId
            )
        }
    }

    func minimizeToMiniPlayer() {
        if isLandscapeFullscreen {
            setLandscapeFullscreen(false)
        }
        isPresentedFullscreen = false
        isMiniPlayerVisible = (player != nil && !isPictureInPictureActive)
        updateIdleTimer()
    }

    func expandFromMiniPlayer() {
        guard player != nil else { return }
        isMiniPlayerVisible = false
        isPresentedFullscreen = true
        updateIdleTimer()
    }

    func closeCompletely() {
        if isLandscapeFullscreen {
            setLandscapeFullscreen(false)
        }
        if let pipController, pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        }
        cancelAutoPlayNext()
        saveProgressNow()
        tearDownPlayer(releaseStream: true)
        activeLecture = nil
        activeDownloaded = nil
        playlist = []
        isPresentedFullscreen = false
        isMiniPlayerVisible = false
        isPictureInPictureActive = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        updateIdleTimer()
    }

    // MARK: - Controls

    func togglePlayPause() {
        guard let player else { return }
        cancelAutoPlayNext()
        if player.timeControlStatus == .playing || player.timeControlStatus == .waitingToPlayAtSpecifiedRate || (!userInitiatedPause && player.rate > 0) {
            pause()
        } else {
            play()
        }
    }

    func play() {
        guard let player else { return }
        cancelAutoPlayNext()
        userInitiatedPause = false
        if playbackState == .ended {
            seek(toSeconds: 0)
        }
        configureAudioSession()
        let desired = isTempBoostActive ? 2.0 : playbackRate
        if #available(iOS 16.0, *) {
            player.defaultRate = desired
            player.play()
        } else {
            player.play()
            player.rate = desired
        }
        updateNowPlayingInfo(force: true)
        updateIdleTimer()
    }

    func pause() {
        guard let player else { return }
        userInitiatedPause = true
        player.pause()
        isPlaying = false
        playbackState = .paused
        saveProgressNow()
        updateNowPlayingInfo(force: true)
        updateIdleTimer()
    }

    func seek(by deltaSeconds: Double) {
        seek(toSeconds: max(0, currentSeconds + deltaSeconds))
    }

    func seek(toSeconds seconds: Double) {
        guard let player, let item = activePlayerItem else { return }
        let knownDuration = durationSeconds > 0 ? durationSeconds : Double(activeLecture?.durationSeconds ?? 0)
        let maxSeek = knownDuration > 1 ? max(0, knownDuration - 0.5) : max(0, seconds)
        let clamped = max(0, knownDuration > 0 ? min(seconds, maxSeek) : seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        let wasPlaying = !userInitiatedPause && (player.timeControlStatus == .playing || playbackState == .playing || playbackState == .buffering || playbackState == .preparing)
        let targetRate = isTempBoostActive ? 2.0 : playbackRate

        let expectedGen = playbackGeneration
        seekGeneration &+= 1
        let expectedSeekGen = seekGeneration
        pendingSeekTarget = clamped
        currentSeconds = clamped

        // Use a small tolerance on remote streams to avoid fetching redundant GOP keyframes across TDLib.
        let tolerance = (resourceLoader == nil) ? CMTime.zero : CMTime(seconds: 0.5, preferredTimescale: 600)
        item.cancelPendingSeeks()
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self, weak item, weak player] finished in
            Task { @MainActor [weak self, weak item, weak player] in
                guard let self, let player, let item,
                      self.playbackGeneration == expectedGen,
                      self.seekGeneration == expectedSeekGen,
                      self.player === player,
                      self.activePlayerItem === item else { return }

                // Ignore stale periodic time samples until this seek has completed.
                self.pendingSeekTarget = nil
                let actualSeconds = player.currentTime().seconds
                self.currentSeconds = actualSeconds.isFinite && actualSeconds >= 0 ? actualSeconds : clamped

                if finished && wasPlaying && !self.userInitiatedPause {
                    if #available(iOS 16.0, *) {
                        player.defaultRate = targetRate
                    }
                    if player.timeControlStatus != .playing {
                        player.play()
                    } else {
                        player.rate = targetRate
                    }
                }
                self.updateNowPlayingInfo(force: true)
                if finished {
                    self.saveProgressNow()
                }
            }
        }
        updateNowPlayingInfo(force: true)
    }

    func setSpeed(_ speed: Float) {
        let clamped = min(max(speed, 0.5), 3.0)
        playbackRate = clamped
        AppSettingsStore.shared.playbackSpeed = clamped
        if !isTempBoostActive && !userInitiatedPause && (player?.timeControlStatus == .playing) {
            player?.rate = clamped
        }
        updateNowPlayingInfo(force: true)
    }

    func setTemporaryBoost(_ active: Bool) {
        isTempBoostActive = active
        guard let player, !userInitiatedPause, player.timeControlStatus == .playing else { return }
        player.rate = active ? 2.0 : playbackRate
    }

    /// Cycles A–B loop state identically to Android: Set A -> Set B -> Clear.
    func cycleABLoop() {
        let cur = max(0, currentSeconds)
        if loopStartSeconds == nil {
            loopStartSeconds = cur
            loopEndSeconds = nil
        } else if loopEndSeconds == nil {
            if let start = loopStartSeconds, cur > start + 0.5 {
                loopEndSeconds = cur
            } else {
                clearABLoop()
            }
        } else {
            clearABLoop()
        }
    }

    func clearABLoop() {
        loopStartSeconds = nil
        loopEndSeconds = nil
    }

    func cancelAutoPlayNext() {
        autoPlayTask?.cancel()
        autoPlayTask = nil
        autoPlayCountdown = nil
    }

    func playPreviousNow() {
        if currentSeconds > 5.0 {
            seek(toSeconds: 0)
            return
        }
        guard let prev = previousLectureInPlaylist else {
            seek(toSeconds: 0)
            return
        }
        open(lecture: prev, playlist: playlist)
    }

    func playNextNow() {
        guard let next = nextLectureInPlaylist else {
            cancelAutoPlayNext()
            return
        }
        open(lecture: next, playlist: playlist)
    }

    /// Captures the currently displayed video frame using AVPlayerItemVideoOutput
    /// (zero extra TDLib network requests), falling back to AVAssetImageGenerator for local files.
    func captureCurrentFrame(completion: @escaping (UIImage?) -> Void) {
        if let output = activeVideoOutput, let player {
            let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
            if itemTime.isValid, output.hasNewPixelBuffer(forItemTime: itemTime),
               let pixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                let context = CIContext()
                if let cgImage = context.createCGImage(ciImage, from: ciImage.extent) {
                    completion(UIImage(cgImage: cgImage))
                    return
                }
            } else if let pixelBuffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) {
                let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                let context = CIContext()
                if let cgImage = context.createCGImage(ciImage, from: ciImage.extent) {
                    completion(UIImage(cgImage: cgImage))
                    return
                }
            }
        }

        // Fallback only for local file assets (avoid triggering extra TDLib stream requests).
        guard let urlAsset = player?.currentItem?.asset as? AVURLAsset, urlAsset.url.isFileURL else {
            completion(nil)
            return
        }
        let time = player?.currentTime() ?? .zero
        let generator = AVAssetImageGenerator(asset: urlAsset)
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
        fileName: String,
        localPath: String?,
        chatId: Int64 = 0,
        messageId: Int64 = 0
    ) {
        configureAudioSession()
        userInitiatedPause = false
        playbackState = .preparing
        isPlaying = false
        audioSessionError = nil

        let item: AVPlayerItem
        if let localPath, FileManager.default.fileExists(atPath: localPath) {
            activeStreamFileId = 0
            item = AVPlayerItem(url: URL(fileURLWithPath: localPath))
        } else {
            let loader = TelegramStreamResourceLoader(
                fileId: fileId,
                expectedSize: fileSizeBytes,
                mimeType: mimeType,
                fileName: fileName,
                chatId: chatId,
                messageId: messageId
            )
            guard let asset = loader.makeAsset() else {
                playbackState = .failed("Unable to initialize stream.")
                return
            }
            self.activeStreamFileId = fileId
            self.resourceLoader = loader
            item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 4.0
        }

        let videoOutput = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(videoOutput)
        self.activeVideoOutput = videoOutput

        playbackGeneration &+= 1
        let expectedGen = playbackGeneration

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        avPlayer.allowsExternalPlayback = true
        self.activePlayerItem = item
        self.player = avPlayer
        self.playbackRate = AppSettingsStore.shared.playbackSpeed

        statusObserver = item.observe(\.status, options: [.new]) { [weak self, weak item] observedItem, _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item,
                      self.playbackGeneration == expectedGen,
                      observedItem === item,
                      self.activePlayerItem === item else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.handleReadyToPlay(stableId: stableId, item: item)
                case .failed:
                    let msg = self.friendlyPlaybackError(observedItem.error, fileName: fileName)
                    self.playbackState = .failed(msg)
                    self.isPlaying = false
                    self.updateIdleTimer()
                default:
                    break
                }
            }
        }

        itemErrorObserver = item.observe(\.error, options: [.new]) { [weak self, weak item] observedItem, _ in
            guard let err = observedItem.error else { return }
            Task { @MainActor [weak self, weak item] in
                guard let self, let item,
                      self.playbackGeneration == expectedGen,
                      observedItem === item,
                      self.activePlayerItem === item else { return }
                self.playbackState = .failed(self.friendlyPlaybackError(err, fileName: fileName))
                self.isPlaying = false
                self.updateIdleTimer()
            }
        }

        timeControlObserver = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self, weak avPlayer] observedPlayer, _ in
            Task { @MainActor [weak self, weak avPlayer] in
                guard let self, let avPlayer,
                      self.playbackGeneration == expectedGen,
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
                guard let self, let avPlayer,
                      self.playbackGeneration == expectedGen,
                      self.player === avPlayer else { return }
                let sec = max(0, time.seconds.isFinite ? time.seconds : 0)
                if self.pendingSeekTarget == nil {
                    self.currentSeconds = sec
                }
                if let dur = avPlayer.currentItem?.duration, dur.isNumeric, dur.seconds > 0 {
                    self.durationSeconds = dur.seconds
                }
                if let ranges = avPlayer.currentItem?.loadedTimeRanges, !ranges.isEmpty {
                    var bestEnd: Double = 0
                    for value in ranges {
                        let range = value.timeRangeValue
                        let start = range.start.seconds
                        let dur = range.duration.seconds
                        guard start.isFinite, dur.isFinite, dur >= 0 else { continue }
                        let end = start + dur
                        if sec >= start - 0.5 && sec <= end {
                            bestEnd = end
                            break
                        }
                        if end > bestEnd {
                            bestEnd = end
                        }
                    }
                    self.bufferedSeconds = max(0, bestEnd)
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
                self.updateNowPlayingInfo(force: false)
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item,
                      self.playbackGeneration == expectedGen,
                      self.activePlayerItem === item else { return }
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
                guard let self,
                      self.playbackGeneration == expectedGen,
                      let typeRaw,
                      let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                if type == .began {
                    self.player?.pause()
                    self.isPlaying = false
                    if case .failed = self.playbackState { return }
                    self.playbackState = .paused
                    self.saveProgressNow()
                    self.updateIdleTimer()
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
                guard let self,
                      self.playbackGeneration == expectedGen,
                      let reasonRaw,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
                      reason == .oldDeviceUnavailable else { return }
                self.pause()
            }
        }

        // Request playback; actual .playing state is only set once AVPlayer confirms via timeControlStatus.
        if #available(iOS 16.0, *) {
            avPlayer.defaultRate = playbackRate
            avPlayer.play()
        } else {
            avPlayer.play()
            avPlayer.rate = playbackRate
        }
        updateNowPlayingInfo(force: true)
        updateIdleTimer()
    }

    private func friendlyPlaybackError(_ error: Error?, fileName: String) -> String {
        guard let error else { return "Playback failed." }
        let ext = (fileName as NSString).pathExtension.lowercased()
        let unsupportedContainers = ["mkv", "avi", "flv", "wmv", "webm"]
        let nsErr = error as NSError
        if unsupportedContainers.contains(ext) && (nsErr.domain == AVFoundationErrorDomain || nsErr.domain == NSOSStatusErrorDomain) {
            return "Format (.\(ext)) is not natively supported by iOS AVPlayer."
        }
        return error.localizedDescription
    }

    /// Exposed for unit testing state transitions against a mock/observed AVPlayer.
    func syncStateFromPlayer(_ observedPlayer: AVPlayer) {
        guard self.player === observedPlayer else { return }
        switch observedPlayer.timeControlStatus {
        case .playing:
            isPlaying = true
            playbackState = .playing
        case .waitingToPlayAtSpecifiedRate:
            isPlaying = false
            if case .failed = playbackState { break }
            playbackState = .buffering
        case .paused:
            isPlaying = false
            if playbackState == .ended || playbackState == .idle { break }
            if !userInitiatedPause && playbackState == .preparing { break }
            if case .failed = playbackState { break }
            playbackState = .paused
        @unknown default:
            break
        }
        updateNowPlayingInfo(force: true)
        updateIdleTimer()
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
            if overrideMs > 0 {
                seek(toSeconds: Double(overrideMs) / 1000.0)
            } else {
                // Explicit start from beginning (e.g. from homepage Continue Playing)
                // without immediately erasing saved watched progress on disk.
                currentSeconds = 0
                updateNowPlayingInfo(force: true)
            }
            return
        }
        if let saved = WatchHistoryStore.shared.record(for: stableId),
           saved.durationMs > 0,
           Double(saved.positionMs) / Double(saved.durationMs) < 0.96,
           saved.positionMs > 2_000 {
            seek(toSeconds: Double(saved.positionMs) / 1000.0)
        }
        updateNowPlayingInfo(force: true)
    }

    private func handlePlaybackEnded() {
        isPlaying = false
        playbackState = .ended
        if durationSeconds > 0 {
            currentSeconds = durationSeconds
        }
        saveProgressNow()
        updateNowPlayingInfo(force: true)
        updateIdleTimer()

        guard AppSettingsStore.shared.autoPlayNext, nextLectureInPlaylist != nil else { return }
        cancelAutoPlayNext()
        let expectedGen = playbackGeneration
        autoPlayTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for remaining in stride(from: 5, through: 1, by: -1) {
                if Task.isCancelled || self.playbackGeneration != expectedGen { return }
                self.autoPlayCountdown = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled || self.playbackGeneration != expectedGen { return }
            }
            self.autoPlayCountdown = nil
            self.playNextNow()
        }
    }

    private func saveProgressNow() {
        let effectiveDuration = durationSeconds > 0 ? durationSeconds : Double(activeLecture?.durationSeconds ?? 0)
        guard let stableId = currentStableId, effectiveDuration > 0 else { return }
        let clampedPos = min(max(currentSeconds, 0), effectiveDuration)
        WatchHistoryStore.shared.updateProgress(
            fileId: stableId,
            name: currentTitle,
            positionMs: Int64(clampedPos * 1000),
            durationMs: Int64(effectiveDuration * 1000)
        )
    }

    private func tearDownPlayer(releaseStream: Bool) {
        playbackGeneration &+= 1
        seekGeneration &+= 1
        pendingSeekTarget = nil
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

        if let output = activeVideoOutput {
            activePlayerItem?.remove(output)
        }
        activeVideoOutput = nil

        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        activePlayerItem = nil

        // Resource loader owns and releases its coordinator stream ticket idempotently.
        resourceLoader?.cancelAll(cancelIfUnused: releaseStream)
        resourceLoader = nil
        activeStreamFileId = 0

        isTempBoostActive = false
        userInitiatedPause = false
        isPlaying = false
        playbackState = .idle
        currentSeconds = 0
        bufferedSeconds = 0
        durationSeconds = 0
        loopStartSeconds = nil
        loopEndSeconds = nil
        updateIdleTimer()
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

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = (isPresentedFullscreen && isPlaying)
    }

    // MARK: - Lock Screen / Control Center

    private func configureRemoteCommandsIfNeeded() {
        guard !remoteCommandsConfigured else { return }
        remoteCommandsConfigured = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.play()
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pause()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.togglePlayPause()
            }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.seek(by: 10)
            }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.seek(by: -10)
            }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor [weak self] in
                self?.seek(toSeconds: posEvent.positionTime)
            }
            return .success
        }
    }

    private func updateNowPlayingInfo(force: Bool) {
        let now = Date().timeIntervalSince1970
        if !force && now - lastNowPlayingUpdateAt < 2.0 { return }
        lastNowPlayingUpdateAt = now

        guard player != nil else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentTitle,
            MPMediaItemPropertyArtist: currentSubject.isEmpty ? "MedVault" : currentSubject,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? (isTempBoostActive ? 2.0 : playbackRate) : 0.0
        ]
        if durationSeconds > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = durationSeconds
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
