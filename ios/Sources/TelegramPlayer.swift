import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

final class TelegramResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    let service: TelegramService
    let lecture: TelegramLectureItem
    let delegateQueue = DispatchQueue(label: "com.medvault.telegram.resource-loader")

    init(service: TelegramService, lecture: TelegramLectureItem) {
        self.service = service
        self.lecture = lecture
    }

    var assetURL: URL {
        URL(string: "medvault-telegram://video/\(lecture.fileID)")!
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = UTType(mimeType: lecture.mimeType)?.identifier ?? "public.mpeg-4"
            info.contentLength = lecture.fileSize
            info.isByteRangeAccessSupported = true
        }
        guard loadingRequest.dataRequest != nil else {
            loadingRequest.finishLoading()
            return true
        }
        loadNextChunk(for: loadingRequest)
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        // TDLib range requests are bounded and complete independently.
    }

    private func loadNextChunk(for request: AVAssetResourceLoadingRequest) {
        guard !request.isCancelled, let dataRequest = request.dataRequest else { return }

        let offset = dataRequest.currentOffset > 0
            ? dataRequest.currentOffset
            : dataRequest.requestedOffset
        let endOffset = dataRequest.requestsAllDataToEndOfResource
            ? lecture.fileSize
            : min(lecture.fileSize, dataRequest.requestedOffset + Int64(dataRequest.requestedLength))
        let remaining = max(0, endOffset - offset)
        guard remaining > 0 else {
            request.finishLoading()
            return
        }

        let chunkLength = min(2 * 1024 * 1024, remaining)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.service.downloadRange(
                fileID: self.lecture.fileID,
                offset: offset,
                limit: chunkLength
            ) { result in
                guard !request.isCancelled else { return }
                switch result {
                case .success(let path):
                    do {
                        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
                        defer { try? handle.close() }
                        try handle.seek(toOffset: UInt64(offset))
                        let data = try handle.read(upToCount: Int(chunkLength)) ?? Data()
                        guard !data.isEmpty else {
                            throw NSError(domain: "MedVault.Player", code: 3, userInfo: [
                                NSLocalizedDescriptionKey: "Telegram returned an empty video segment."
                            ])
                        }
                        dataRequest.respond(with: data)
                        if dataRequest.currentOffset < endOffset {
                            self.loadNextChunk(for: request)
                        } else {
                            request.finishLoading()
                        }
                    } catch {
                        request.finishLoading(with: error)
                    }
                case .failure(let error):
                    request.finishLoading(with: error)
                }
            }
        }
    }
}

struct TelegramPlayerView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var library: MedVaultLibrary
    @Environment(\.dismiss) private var dismiss
    let lecture: TelegramLectureItem

    @State private var player: AVPlayer?
    @State private var resourceLoader: TelegramResourceLoader?
    @State private var timeObserver: Any?
    @State private var completionObserver: NSObjectProtocol?
    @State private var activeLecture: TelegramLectureItem?
    @State private var isResolvingLecture = false
    @State private var hasFinished = false

    private var progressKey: String { "medvault.progress.\(lecture.id)" }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player {
                TelegramPlayerController(player: player)
                    .ignoresSafeArea()
            } else {
                ProgressView("Preparing lecture…")
                    .tint(.white)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Button {
                dismiss()
            } label: {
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
        .overlay(alignment: .topTrailing) {
            Button {
                telegram.toggleBookmark(activeLecture ?? lecture)
            } label: {
                let current = activeLecture ?? lecture
                Image(systemName: telegram.isBookmarked(current) ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(telegram.isBookmarked(current) ? MedVaultTheme.accent : .white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 16)
            .padding(.top, 12)
        }
        .onAppear(perform: preparePlayer)
        .onDisappear(perform: stopPlayer)
        .statusBarHidden()
    }

    private func preparePlayer() {
        guard player == nil, !isResolvingLecture else { return }
        isResolvingLecture = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        telegram.resolveLecture(lecture) { resolved in
            activeLecture = resolved
            library.recordLecture(resolved)
            let loader = TelegramResourceLoader(service: telegram, lecture: resolved)
            let asset = AVURLAsset(url: loader.assetURL)
            asset.resourceLoader.setDelegate(loader, queue: loader.delegateQueue)

            let item = AVPlayerItem(asset: asset)
            let titleMetadata = AVMutableMetadataItem()
            titleMetadata.identifier = .commonIdentifierTitle
            titleMetadata.value = resolved.title as NSString
            let albumMetadata = AVMutableMetadataItem()
            albumMetadata.identifier = .commonIdentifierAlbumName
            albumMetadata.value = "MedVault" as NSString
            item.externalMetadata = [titleMetadata, albumMetadata]
            let newPlayer = AVPlayer(playerItem: item)
            newPlayer.automaticallyWaitsToMinimizeStalling = true
            completionObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { _ in
                hasFinished = true
                UserDefaults.standard.removeObject(forKey: progressKey)
            }
            resourceLoader = loader
            player = newPlayer
            isResolvingLecture = false

            let saved = UserDefaults.standard.double(forKey: progressKey)
            if saved > 0 {
                newPlayer.seek(to: CMTime(seconds: saved, preferredTimescale: 600))
            }

            timeObserver = newPlayer.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 5, preferredTimescale: 600),
                queue: .main
            ) { time in
                guard time.seconds.isFinite else { return }
                UserDefaults.standard.set(time.seconds, forKey: progressKey)
            }
            newPlayer.play()
        }
    }

    private func stopPlayer() {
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
        resourceLoader = nil
    }
}

struct TelegramPlayerController: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.updatesNowPlayingInfoCenter = true
        controller.speeds = [0.75, 1.0, 1.25, 1.5, 2.0].map { rate in
            AVPlaybackSpeed(rate: Float(rate), localizedName: String(format: "%.2gx", rate))
        }
        controller.videoGravity = .resizeAspect
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.view.backgroundColor = .black
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player {
            controller.player = player
        }
    }
}
