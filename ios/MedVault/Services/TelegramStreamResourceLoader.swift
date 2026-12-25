import AVFoundation
import Foundation
import OSLog
import UniformTypeIdentifiers

/// Abstract byte-sink interface implemented by `AVResourceLoadingSink` in production
/// and by `MockStreamDataSink` in unit tests so tests exercise the real resource-loader
/// byte-range, alignment, EOF, unknown-size, overlapping-range, and cancellation engine.
protocol StreamDataSink: AnyObject {
    var hasContentInfoRequest: Bool { get }
    var hasDataRequest: Bool { get }
    var requestedOffset: Int64 { get }
    var requestedLength: Int64 { get }
    var requestsAllDataToEndOfResource: Bool { get }
    var currentOffset: Int64 { get }
    var isCancelled: Bool { get }
    var isFinished: Bool { get }

    func setContentInfo(contentType: String, isByteRangeAccessSupported: Bool, contentLength: Int64?)
    func respond(with data: Data)
    func finishLoading(with error: Error?)
}

private final class AVResourceLoadingSink: StreamDataSink {
    private let request: AVAssetResourceLoadingRequest
    private let workQueue: DispatchQueue

    init(request: AVAssetResourceLoadingRequest, workQueue: DispatchQueue) {
        self.request = request
        self.workQueue = workQueue
    }

    var hasContentInfoRequest: Bool { request.contentInformationRequest != nil }
    var hasDataRequest: Bool { request.dataRequest != nil }
    var requestedOffset: Int64 { request.dataRequest?.requestedOffset ?? 0 }
    var requestedLength: Int64 { Int64(request.dataRequest?.requestedLength ?? 0) }
    var requestsAllDataToEndOfResource: Bool { request.dataRequest?.requestsAllDataToEndOfResource ?? false }
    var currentOffset: Int64 { request.dataRequest?.currentOffset ?? 0 }
    var isCancelled: Bool { request.isCancelled }
    var isFinished: Bool { request.isFinished }

    func setContentInfo(contentType: String, isByteRangeAccessSupported: Bool, contentLength: Int64?) {
        workQueue.sync {
            guard !request.isCancelled && !request.isFinished,
                  let info = request.contentInformationRequest else { return }
            info.contentType = contentType
            info.isByteRangeAccessSupported = isByteRangeAccessSupported
            if let contentLength, contentLength > 0 {
                info.contentLength = contentLength
            }
        }
    }

    func respond(with data: Data) {
        workQueue.sync {
            guard !request.isCancelled && !request.isFinished else { return }
            request.dataRequest?.respond(with: data)
        }
    }

    func finishLoading(with error: Error?) {
        workQueue.sync {
            guard !request.isCancelled && !request.isFinished else { return }
            if let error {
                request.finishLoading(with: error)
            } else {
                request.finishLoading()
            }
        }
    }
}

/// Bridges AVURLAsset byte-range requests to TDLib sparse file downloads.
///
/// Key guarantees:
/// - Uses bounded `synchronous: true` downloadFile windows on live TDLib (matching Android's
///   proven `TelegramRangeDataSource`) with a fast 256 KB first-byte window so AVPlayer
///   receives playable bytes promptly without polling storms or `-1001` timeouts.
/// - Refreshes stale cached `file_id` via `getMessage(chat_id, message_id)` once when needed.
/// - Registers a `.stream` consumer ticket with the central `TelegramTdLibGuard` coordinator.
/// - Releases its consumer ticket idempotently on `cancelAll()` / `deinit` (cancelling the
///   underlying TDLib transfer only when no other consumer needs that `fileId`).
/// - Suppresses duplicate/overlapping in-flight `downloadFile` windows across concurrent
///   range requests on the same loader.
/// - Bounded memory: reads at most 256 KB per slice (`readSliceSize`), never buffering whole files.
/// - Accurate EOF handling for both completed and partial sparse files.
final class TelegramStreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    private static let logger = Logger(subsystem: "com.medvault.app", category: "stream-loader")

    private var fileId: Int
    private let chatId: Int64
    private let messageId: Int64
    private let expectedSize: Int64
    private let mimeType: String
    private let fileName: String
    private let client: TDLibClientProtocol
    private let coordinator: TelegramTdLibGuard
    private let useLiveGuard: Bool

    private let workQueue = DispatchQueue(label: "com.medvault.tg.stream.loader", qos: .userInitiated)
    private let lock = NSLock()
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var activeHandles: [ObjectIdentifier: TDLibRequestHandle] = [:]
    private var finishedRequests: Set<ObjectIdentifier> = []
    private var waiters: [UUID: () -> Void] = [:]
    private var activeWindows: [ObjectIdentifier: ClosedRange<Int64>] = [:]

    private var cachedLocalPath: String?
    private var cachedFileSize: Int64
    private var isDownloadCompleted = false
    private var consumerTicket: TDLibConsumerTicket?
    private var isCancelledAll = false
    private var didRefreshFileId = false
    private var lastUpdateWakeVersion: UInt64 = 0

    static let alignment: Int64 = 1024
    static let probeWindowThreshold: Int64 = 64 * 1024
    static let firstWindowSize: Int64 = 256 * 1024
    static let streamWindowSize: Int64 = 512 * 1024
    static let readSliceSize: Int64 = 256 * 1024

    init(
        fileId: Int,
        expectedSize: Int64,
        mimeType: String,
        fileName: String = "",
        chatId: Int64 = 0,
        messageId: Int64 = 0,
        client: TDLibClientProtocol = TelegramAuthManager.shared,
        coordinator: TelegramTdLibGuard = .shared
    ) {
        self.fileId = fileId
        self.chatId = chatId
        self.messageId = messageId
        self.expectedSize = max(0, expectedSize)
        self.cachedFileSize = max(0, expectedSize)
        self.mimeType = mimeType
        self.fileName = fileName
        self.client = client
        self.coordinator = coordinator
        self.useLiveGuard = (client as AnyObject) === TelegramAuthManager.shared
        super.init()

        registerStreamConsumer(for: fileId)
    }

    private func registerStreamConsumer(for targetFileId: Int) {
        let ticket = coordinator.registerConsumer(
            fileId: targetFileId,
            role: .stream,
            owner: "stream-\(targetFileId)-\(ObjectIdentifier(self).hashValue)"
        ) { [weak self] file in
            guard let self, !self.withLock({ self.isCancelledAll }) else { return }
            self.absorbFileObject(file)
            self.withLock { self.lastUpdateWakeVersion &+= 1 }
            self.wakeAllWaiters()
        }
        withLock { self.consumerTicket = ticket }
    }

    static func makeStreamURL(fileId: Int, fileSizeBytes: Int64, mimeType: String, fileName: String = "") -> URL? {
        var components = URLComponents()
        components.scheme = "medvault-tg"
        components.host = "file"
        components.path = "/\(fileId)"
        let safeExt = (fileName as NSString).pathExtension.lowercased()
        components.queryItems = [
            URLQueryItem(name: "size", value: "\(max(0, fileSizeBytes))"),
            URLQueryItem(name: "mime", value: mimeType),
            URLQueryItem(name: "ext", value: safeExt)
        ]
        return components.url
    }

    static func resolveContentType(mimeType: String, fileName: String) -> String {
        let normalizedMime = mimeType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedMime.isEmpty && normalizedMime != "application/octet-stream" && !normalizedMime.hasSuffix("/*") {
            if let ut = UTType(mimeType: normalizedMime), ut.conforms(to: .audiovisualContent) {
                return ut.identifier
            }
        }
        let ext = (fileName as NSString).pathExtension.lowercased()
        if !ext.isEmpty, let ut = UTType(filenameExtension: ext), ut.conforms(to: .audiovisualContent) {
            return ut.identifier
        }
        return UTType.mpeg4Movie.identifier
    }

    func makeAsset() -> AVURLAsset? {
        guard let url = Self.makeStreamURL(fileId: fileId, fileSizeBytes: expectedSize, mimeType: mimeType, fileName: fileName) else {
            return nil
        }
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: workQueue)
        return asset
    }

    func cancelAll(cancelIfUnused: Bool = true) {
        let (tasks, handles, ticket) = withLock { () -> ([Task<Void, Never>], [TDLibRequestHandle], TDLibConsumerTicket?) in
            isCancelledAll = true
            let t = Array(activeTasks.values)
            let h = Array(activeHandles.values)
            activeTasks.removeAll()
            activeHandles.removeAll()
            activeWindows.removeAll()
            let tok = consumerTicket
            consumerTicket = nil
            return (t, h, tok)
        }
        for handle in handles { handle.cancel() }
        for task in tasks { task.cancel() }
        if let ticket {
            _ = coordinator.releaseConsumer(ticket, cancelIfUnused: cancelIfUnused, client: client)
        }
        wakeAllWaiters()
    }

    deinit {
        cancelAll(cancelIfUnused: true)
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let key = ObjectIdentifier(loadingRequest)
        let sink = AVResourceLoadingSink(request: loadingRequest, workQueue: workQueue)

        // Register the task while holding the same lock used by cancelAll().
        // The task may start immediately, but its first state read blocks on this
        // lock until it is visible in activeTasks. This closes the race where a
        // fast request finished before registration, or teardown missed a task
        // created just before it was inserted into the dictionary.
        lock.lock()
        guard !isCancelledAll else {
            lock.unlock()
            return false
        }
        let previousTask = activeTasks[key]
        let previousHandle = activeHandles[key]
        let task = Task { [weak self] in
            guard let self else { return }
            await self.handle(sink: sink, requestKey: key)
        }
        activeTasks[key] = task
        lock.unlock()

        previousHandle?.cancel()
        previousTask?.cancel()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        let (task, handle) = withLock { () -> (Task<Void, Never>?, TDLibRequestHandle?) in
            activeWindows.removeValue(forKey: key)
            let existingTask = activeTasks.removeValue(forKey: key)
            let existingHandle = activeHandles.removeValue(forKey: key)
            if existingTask != nil {
                finishedRequests.insert(key)
            }
            return (existingTask, existingHandle)
        }
        handle?.cancel()
        task?.cancel()
        wakeAllWaiters()
    }

    /// Cancels an active sink request cleanly (used by tests and internal teardown).
    func cancelRequest(key: ObjectIdentifier) {
        let (task, handle) = withLock { () -> (Task<Void, Never>?, TDLibRequestHandle?) in
            activeWindows.removeValue(forKey: key)
            finishedRequests.insert(key)
            return (activeTasks.removeValue(forKey: key), activeHandles.removeValue(forKey: key))
        }
        handle?.cancel()
        task?.cancel()
        wakeAllWaiters()
    }

    // MARK: - Request Handling

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func wakeAllWaiters() {
        let list = withLock { () -> [() -> Void] in
            let callbacks = Array(waiters.values)
            waiters.removeAll()
            return callbacks
        }
        for cb in list { cb() }
    }

    private func waitForFileUpdate(maxSeconds: TimeInterval) async throws {
        try Task.checkCancellation()
        let waiterId = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeLock = NSLock()
                var resumed = false
                let resumeOnce: () -> Void = {
                    resumeLock.lock()
                    guard !resumed else {
                        resumeLock.unlock()
                        return
                    }
                    resumed = true
                    resumeLock.unlock()
                    continuation.resume()
                }
                withLock { waiters[waiterId] = resumeOnce }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + maxSeconds) { [weak self] in
                    _ = self?.withLock { self?.waiters.removeValue(forKey: waiterId) }
                    resumeOnce()
                }
            }
        } onCancel: { [weak self] in
            let cb = self?.withLock { self?.waiters.removeValue(forKey: waiterId) }
            cb?()
        }
        try Task.checkCancellation()
    }

    private func finishRequest(_ sink: StreamDataSink, key: ObjectIdentifier, error: Error? = nil) {
        let shouldFinish = withLock { () -> Bool in
            guard !finishedRequests.contains(key) else { return false }
            finishedRequests.insert(key)
            return true
        }
        guard shouldFinish else { return }
        if !sink.isCancelled && !sink.isFinished {
            sink.finishLoading(with: error)
        }
    }

    /// Processes a single byte-range loading request against TDLib sparse file storage.
    func handle(sink: StreamDataSink, requestKey: ObjectIdentifier = ObjectIdentifier(NSObject())) async {
        defer {
            withLock {
                _ = activeTasks.removeValue(forKey: requestKey)
                _ = activeHandles.removeValue(forKey: requestKey)
                _ = activeWindows.removeValue(forKey: requestKey)
                _ = finishedRequests.remove(requestKey)
            }
        }

        do {
            try Task.checkCancellation()
            if withLock({ isCancelledAll }) || sink.isCancelled {
                return
            }

            var fileInfo = withLock {
                (size: cachedFileSize, path: cachedLocalPath, completed: isDownloadCompleted)
            }
            if fileInfo.size == 0 || fileInfo.path == nil || (!fileInfo.completed && fileInfo.path?.isEmpty == true) {
                fileInfo = try await refreshFileMetadata(requestKey: requestKey)
            }

            var totalSize = max(withLock { cachedFileSize }, fileInfo.size)
            withLock { cachedFileSize = totalSize }

            let resolvedUTI = Self.resolveContentType(mimeType: mimeType, fileName: fileName)
            if sink.hasContentInfoRequest && !sink.isCancelled && !sink.isFinished {
                sink.setContentInfo(
                    contentType: resolvedUTI,
                    isByteRangeAccessSupported: true,
                    contentLength: totalSize > 0 ? totalSize : nil
                )
            }

            if sink.hasDataRequest {
                try await fulfill(
                    sink: sink,
                    requestKey: requestKey,
                    initialTotalSize: &totalSize
                )
            }

            if !Task.isCancelled && !sink.isCancelled && !withLock({ isCancelledAll }) {
                finishRequest(sink, key: requestKey, error: nil)
            }
        } catch is CancellationError {
            // Cancelled cleanly by AVPlayer seek/teardown.
        } catch {
            if !Task.isCancelled && !sink.isCancelled && !withLock({ isCancelledAll }) {
                finishRequest(sink, key: requestKey, error: error)
            }
        }
    }

    private func hasOverlappingActiveWindow(start: Int64, end: Int64, excluding key: ObjectIdentifier) -> Bool {
        withLock {
            for (otherKey, range) in activeWindows where otherKey != key {
                if range.lowerBound <= start && range.upperBound >= end {
                    return true
                }
            }
            return false
        }
    }

    private func fulfill(
        sink: StreamDataSink,
        requestKey: ObjectIdentifier,
        initialTotalSize: inout Int64
    ) async throws {
        let wantsAllToEnd = sink.requestsAllDataToEndOfResource
        let explicitLength = sink.requestedLength
        if !wantsAllToEnd && explicitLength <= 0 {
            return
        }

        var currentOffset = sink.currentOffset
        let explicitEndOffset: Int64 = wantsAllToEnd ? Int64.max : (sink.requestedOffset + explicitLength)
        var bytesDelivered: Int64 = 0

        let isSmallProbe = !wantsAllToEnd && explicitLength <= Self.probeWindowThreshold
        let steadyWindowSize: Int64 = isSmallProbe ? max(alignUp(explicitLength), 16 * 1024) : Self.streamWindowSize
        var isFirstWindow = (currentOffset == 0 && !isSmallProbe)

        var lastRequestedWindowStart: Int64 = -1
        var lastMetadataRefreshAt: Date = .distantPast
        var lastPrefixCheckAt: Date = .distantPast
        var observedWakeVersion = withLock { lastUpdateWakeVersion }
        var lastProgressAt = Date()
        let stallTimeoutSeconds: TimeInterval = useLiveGuard ? 45 : 3.0
        let fallbackPollSeconds: TimeInterval = useLiveGuard ? 0.6 : 0.03

        while true {
            try Task.checkCancellation()
            if sink.isCancelled || withLock({ isCancelledAll }) {
                Self.logger.debug("stream cancelled fileId=\(self.withLock { self.fileId }, privacy: .public) offset=\(currentOffset, privacy: .public)")
                throw CancellationError()
            }

            let state = withLock { (size: cachedFileSize, path: cachedLocalPath, completed: isDownloadCompleted) }
            let knownTotal = max(initialTotalSize, state.size)
            initialTotalSize = knownTotal

            let effectiveEnd: Int64 = wantsAllToEnd
                ? (knownTotal > 0 ? knownTotal : Int64.max)
                : (knownTotal > 0 ? min(explicitEndOffset, knownTotal) : explicitEndOffset)

            if currentOffset >= effectiveEnd {
                break
            }

            if Date().timeIntervalSince(lastProgressAt) > stallTimeoutSeconds {
                Self.logger.error("stream stall timeout fileId=\(self.withLock { self.fileId }, privacy: .public) offset=\(currentOffset, privacy: .public) delivered=\(bytesDelivered, privacy: .public) total=\(knownTotal, privacy: .public)")
                throw TelegramLibraryError.tdlibError(code: 408, message: "Stream stalled waiting for media data.")
            }

            // Fast path: entire file already downloaded on disk — zero TDLib RPCs needed.
            if state.completed, let path = state.path, !path.isEmpty {
                let diskSize = fileSizeOnDisk(at: path) ?? 0
                let authoritativeEnd = diskSize > 0 ? diskSize : knownTotal
                if authoritativeEnd == 0 || currentOffset >= authoritativeEnd {
                    if bytesDelivered == 0 {
                        throw TelegramLibraryError.tdlibError(code: 404, message: "Media file is empty or unavailable.")
                    }
                    break
                }
                let toRead = Int(min(Self.readSliceSize, min(effectiveEnd, authoritativeEnd) - currentOffset))
                if toRead > 0, let chunk = readFileChunk(path: path, offset: currentOffset, length: toRead), !chunk.isEmpty {
                    guard deliverChunk(chunk, to: sink, key: requestKey) else { throw CancellationError() }
                    currentOffset += Int64(chunk.count)
                    bytesDelivered += Int64(chunk.count)
                    lastProgressAt = Date()
                    continue
                } else {
                    if bytesDelivered == 0 {
                        throw TelegramLibraryError.tdlibError(code: 404, message: "Media file missing on disk.")
                    }
                    break
                }
            }

            // Request aligned byte window from TDLib unless another active request already covers it.
            let activeWindowSize: Int64 = isFirstWindow ? Self.firstWindowSize : steadyWindowSize
            let alignedStart = alignDown(currentOffset)
            if lastRequestedWindowStart < 0 || currentOffset >= lastRequestedWindowStart + max(activeWindowSize / 2, Self.alignment) {
                if coordinator.isFloodWaiting() {
                    let secs = coordinator.remainingWaitSeconds()
                    Self.logger.warning("stream blocked by flood wait secs=\(secs, privacy: .public) fileId=\(self.withLock { self.fileId }, privacy: .public)")
                    throw TelegramLibraryError.tdlibError(code: 429, message: "Rate limit cooldown. Please wait \(secs)s and retry.")
                }

                var reqLimit = wantsAllToEnd ? activeWindowSize : min(activeWindowSize, alignUp(explicitEndOffset - alignedStart))
                if knownTotal > 0 {
                    let available = knownTotal - alignedStart
                    if available <= 0 {
                        if bytesDelivered == 0 {
                            throw TelegramLibraryError.tdlibError(code: 404, message: "Requested offset is beyond end of file.")
                        }
                        break
                    }
                    reqLimit = min(reqLimit, alignUp(available))
                }
                reqLimit = max(reqLimit, Self.alignment)
                let windowEnd = alignedStart + reqLimit
                let currentFileId = withLock { self.fileId }

                let shouldSendDownload: Bool
                if let ticket = withLock({ consumerTicket }) {
                    shouldSendDownload = coordinator.claimDownloadDispatch(
                        ticket: ticket,
                        offset: alignedStart,
                        limit: reqLimit,
                        priority: TelegramTdLibGuard.priorityStream
                    )
                } else {
                    shouldSendDownload = false
                }

                if !hasOverlappingActiveWindow(start: alignedStart, end: windowEnd, excluding: requestKey) && shouldSendDownload {
                    withLock { activeWindows[requestKey] = alignedStart...windowEnd }
                    let dispatchStart = Date()
                    Self.logger.debug("stream downloadFile start fileId=\(currentFileId, privacy: .public) off=\(alignedStart, privacy: .public) lim=\(reqLimit, privacy: .public) sync=\(self.useLiveGuard, privacy: .public)")

                    let dlResp: [String: Any]
                    do {
                        dlResp = try await sendTDLibWithRetry([
                            "@type": "downloadFile",
                            "file_id": currentFileId,
                            "priority": TelegramTdLibGuard.priorityStream,
                            "offset": alignedStart,
                            "limit": reqLimit,
                            "synchronous": useLiveGuard
                        ], requestKey: requestKey, maxAttempts: useLiveGuard ? 2 : 3, timeoutSeconds: useLiveGuard ? 25.0 : 18.0)
                    } catch let TelegramLibraryError.tdlibError(code, msg) where (code == 400 || code == 404 || msg.uppercased().contains("FILE_REFERENCE")) {
                        if let ticket = withLock({ consumerTicket }) {
                            coordinator.releaseFailedDownloadRange(ticket: ticket, offset: alignedStart, limit: reqLimit)
                        }
                        if try await resolveFreshFileIdIfNeeded(requestKey: requestKey) {
                            lastRequestedWindowStart = -1
                            continue
                        }
                        throw TelegramLibraryError.tdlibError(code: code, message: msg)
                    } catch {
                        if let ticket = withLock({ consumerTicket }) {
                            coordinator.releaseFailedDownloadRange(ticket: ticket, offset: alignedStart, limit: reqLimit)
                        }
                        throw error
                    }

                    let elapsedMs = Int(Date().timeIntervalSince(dispatchStart) * 1000)
                    coordinator.recordTransferUpdate(dlResp)
                    let absorbed = absorbFileObject(dlResp)
                    Self.logger.debug("stream downloadFile done fileId=\(currentFileId, privacy: .public) off=\(alignedStart, privacy: .public) ms=\(elapsedMs, privacy: .public) size=\(absorbed.size, privacy: .public) done=\(absorbed.completed, privacy: .public)")

                    if absorbed.size > 0 {
                        initialTotalSize = max(initialTotalSize, absorbed.size)
                        if sink.hasContentInfoRequest && !sink.isCancelled && !sink.isFinished {
                            sink.setContentInfo(
                                contentType: Self.resolveContentType(mimeType: mimeType, fileName: fileName),
                                isByteRangeAccessSupported: true,
                                contentLength: initialTotalSize
                            )
                        }
                    }

                    // Fast path for live `synchronous: true`: read directly from disk only when
                    // the response proves bytes at `currentOffset` are populated (completed file
                    // or `download_offset + downloaded_prefix_size` covers `currentOffset`), so we
                    // never read sparse APFS zero-holes and skip redundant prefix RPCs.
                    if useLiveGuard, currentOffset >= alignedStart,
                       let path = absorbed.path, !path.isEmpty {
                        let localObj = dlResp["local"] as? [String: Any]
                        let dlOffset = (localObj?["download_offset"] as? NSNumber)?.int64Value ?? -1
                        let dlPrefix = (localObj?["downloaded_prefix_size"] as? NSNumber)?.int64Value ?? 0
                        let prefixEnd: Int64 = (dlOffset >= 0 && dlPrefix > 0) ? (dlOffset + dlPrefix) : -1
                        let coversOffset = absorbed.completed || (dlOffset <= currentOffset && prefixEnd > currentOffset)

                        if coversOffset, let diskSize = fileSizeOnDisk(at: path), diskSize > currentOffset {
                            let latestTotal = max(initialTotalSize, withLock { cachedFileSize })
                            let targetEnd = wantsAllToEnd
                                ? (latestTotal > 0 ? latestTotal : Int64.max)
                                : (latestTotal > 0 ? min(explicitEndOffset, latestTotal) : explicitEndOffset)
                            let safeEnd = absorbed.completed ? diskSize : min(prefixEnd, diskSize)
                            let maxReadable = min(safeEnd, targetEnd) - currentOffset
                            let toRead = Int(min(Self.readSliceSize, maxReadable))
                            if toRead > 0,
                               let chunk = readFileChunk(path: path, offset: currentOffset, length: toRead),
                               !chunk.isEmpty {
                                guard deliverChunk(chunk, to: sink, key: requestKey) else { throw CancellationError() }
                                currentOffset += Int64(chunk.count)
                                bytesDelivered += Int64(chunk.count)
                                lastProgressAt = Date()
                                isFirstWindow = false
                                lastRequestedWindowStart = alignedStart
                                lastPrefixCheckAt = .distantPast
                                continue
                            }
                        }
                    }
                }
                isFirstWindow = false
                lastRequestedWindowStart = alignedStart
                lastPrefixCheckAt = .distantPast
            }

            // Reset prefix throttle whenever an updateFile push woke us up.
            let latestWake = withLock { lastUpdateWakeVersion }
            if latestWake != observedWakeVersion {
                observedWakeVersion = latestWake
                lastPrefixCheckAt = .distantPast
            }

            // Check downloaded prefix size (throttled on live TDLib to prevent polling floods).
            var availablePrefix: Int64 = 0
            let now = Date()
            if now.timeIntervalSince(lastPrefixCheckAt) >= (useLiveGuard ? 0.35 : 0.0) {
                availablePrefix = try await getDownloadedPrefixSize(at: currentOffset, requestKey: requestKey)
                lastPrefixCheckAt = Date()
            }

            if availablePrefix <= 0 {
                if now.timeIntervalSince(lastMetadataRefreshAt) >= (useLiveGuard ? 1.5 : 0.05) {
                    let meta = try await refreshFileMetadata(requestKey: requestKey)
                    lastMetadataRefreshAt = Date()
                    if meta.size > 0 {
                        initialTotalSize = max(initialTotalSize, meta.size)
                        if sink.hasContentInfoRequest && !sink.isCancelled && !sink.isFinished {
                            sink.setContentInfo(
                                contentType: Self.resolveContentType(mimeType: mimeType, fileName: fileName),
                                isByteRangeAccessSupported: true,
                                contentLength: initialTotalSize
                            )
                        }
                    }
                    if meta.completed {
                        let diskSize = meta.path.flatMap { fileSizeOnDisk(at: $0) } ?? 0
                        let authoritativeEnd = diskSize > 0 ? diskSize : initialTotalSize
                        if authoritativeEnd == 0 || currentOffset >= authoritativeEnd {
                            if bytesDelivered == 0 {
                                throw TelegramLibraryError.tdlibError(code: 404, message: "Media file is empty or unavailable.")
                            }
                            break
                        }
                        continue
                    }
                }

                try await waitForFileUpdate(maxSeconds: fallbackPollSeconds)
                continue
            }

            guard let path = try await currentLocalPath(requestKey: requestKey) else {
                try await waitForFileUpdate(maxSeconds: fallbackPollSeconds)
                continue
            }

            let latestTotal = max(initialTotalSize, withLock { cachedFileSize })
            let targetEnd = wantsAllToEnd
                ? (latestTotal > 0 ? latestTotal : Int64.max)
                : (latestTotal > 0 ? min(explicitEndOffset, latestTotal) : explicitEndOffset)

            let remainingToEnd = targetEnd - currentOffset
            guard remainingToEnd > 0 else { break }

            let toRead = Int(min(availablePrefix, min(Self.readSliceSize, remainingToEnd)))
            guard toRead > 0 else {
                try await waitForFileUpdate(maxSeconds: fallbackPollSeconds)
                continue
            }

            if let chunk = readFileChunk(path: path, offset: currentOffset, length: toRead), !chunk.isEmpty {
                guard deliverChunk(chunk, to: sink, key: requestKey) else { throw CancellationError() }
                currentOffset += Int64(chunk.count)
                bytesDelivered += Int64(chunk.count)
                lastProgressAt = Date()
            } else {
                let completed = withLock { isDownloadCompleted }
                if completed {
                    if bytesDelivered == 0 {
                        throw TelegramLibraryError.tdlibError(code: 404, message: "Media file missing on disk.")
                    }
                    break
                }
                try await waitForFileUpdate(maxSeconds: fallbackPollSeconds)
            }
        }

        if bytesDelivered == 0 && (wantsAllToEnd || explicitLength > 0) {
            throw TelegramLibraryError.tdlibError(code: 404, message: "No media bytes available at requested offset.")
        }
    }

    private func deliverChunk(_ chunk: Data, to sink: StreamDataSink, key: ObjectIdentifier) -> Bool {
        let alreadyFinished = withLock { finishedRequests.contains(key) || isCancelledAll }
        if alreadyFinished || Task.isCancelled || sink.isCancelled || sink.isFinished { return false }
        sink.respond(with: chunk)
        return true
    }

    // MARK: - Alignment

    private func alignDown(_ value: Int64) -> Int64 {
        value - (value % Self.alignment)
    }

    private func alignUp(_ value: Int64) -> Int64 {
        ((value + Self.alignment - 1) / Self.alignment) * Self.alignment
    }

    // MARK: - Metadata & File Access

    private func resolveFreshFileIdIfNeeded(requestKey: ObjectIdentifier) async throws -> Bool {
        guard chatId != 0, messageId != 0 else { return false }
        let alreadyRefreshed = withLock { () -> Bool in
            if didRefreshFileId { return true }
            didRefreshFileId = true
            return false
        }
        guard !alreadyRefreshed else { return false }

        Self.logger.notice("stream refreshing stale fileId via getMessage chatId=\(self.chatId, privacy: .public) msgId=\(self.messageId, privacy: .public)")
        guard let msg = try? await sendTDLibWithRetry([
            "@type": "getMessage",
            "chat_id": chatId,
            "message_id": messageId
        ], requestKey: requestKey, maxAttempts: 2, timeoutSeconds: 15.0),
              let content = msg["content"] as? [String: Any] else {
            return false
        }

        let fileObj: [String: Any]?
        switch content["@type"] as? String {
        case "messageVideo":
            fileObj = (content["video"] as? [String: Any])?["video"] as? [String: Any]
        case "messageDocument":
            fileObj = (content["document"] as? [String: Any])?["document"] as? [String: Any]
        case "messageAnimation":
            fileObj = (content["animation"] as? [String: Any])?["animation"] as? [String: Any]
        case "messageVideoNote":
            fileObj = (content["video_note"] as? [String: Any])?["video"] as? [String: Any]
        default:
            fileObj = nil
        }

        guard let fileObj,
              let freshId = (fileObj["id"] as? NSNumber)?.intValue,
              freshId > 0 else {
            return false
        }

        let oldTicket = withLock { () -> TDLibConsumerTicket? in
            let old = consumerTicket
            self.fileId = freshId
            return old
        }
        if let oldTicket, oldTicket.fileId != freshId {
            _ = coordinator.releaseConsumer(oldTicket, cancelIfUnused: false, client: client)
            registerStreamConsumer(for: freshId)
        }
        absorbFileObject(fileObj)
        return true
    }

    private func refreshFileMetadata(requestKey: ObjectIdentifier) async throws -> (size: Int64, path: String?, completed: Bool) {
        let currentId = withLock { fileId }
        do {
            let resp = try await sendTDLibWithRetry([
                "@type": "getFile",
                "file_id": currentId
            ], requestKey: requestKey)
            coordinator.recordTransferUpdate(resp)
            return absorbFileObject(resp)
        } catch let TelegramLibraryError.tdlibError(code, msg) where (code == 400 || code == 404 || msg.uppercased().contains("FILE_REFERENCE")) {
            if try await resolveFreshFileIdIfNeeded(requestKey: requestKey) {
                let refreshedId = withLock { fileId }
                let resp = try await sendTDLibWithRetry([
                    "@type": "getFile",
                    "file_id": refreshedId
                ], requestKey: requestKey)
                coordinator.recordTransferUpdate(resp)
                return absorbFileObject(resp)
            }
            throw TelegramLibraryError.tdlibError(code: code, message: msg)
        }
    }

    @discardableResult
    private func absorbFileObject(_ resp: [String: Any]) -> (size: Int64, path: String?, completed: Bool) {
        let size = max(
            (resp["size"] as? NSNumber)?.int64Value ?? 0,
            (resp["expected_size"] as? NSNumber)?.int64Value ?? 0
        )
        let local = resp["local"] as? [String: Any]
        let path = local?["path"] as? String
        let completed = local?["is_downloading_completed"] as? Bool ?? false

        withLock {
            if size > cachedFileSize {
                cachedFileSize = size
            }
            if let path, !path.isEmpty {
                cachedLocalPath = path
            }
            if completed {
                isDownloadCompleted = true
            }
        }
        return (size, path, completed)
    }

    private func currentLocalPath(requestKey: ObjectIdentifier) async throws -> String? {
        if let existing = withLock({ cachedLocalPath }), !existing.isEmpty, FileManager.default.fileExists(atPath: existing) {
            return existing
        }
        let meta = try await refreshFileMetadata(requestKey: requestKey)
        if let path = meta.path, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            return path
        }
        return nil
    }

    private func getDownloadedPrefixSize(at offset: Int64, requestKey: ObjectIdentifier) async throws -> Int64 {
        let currentId = withLock { fileId }
        let resp = try await sendTDLibWithRetry([
            "@type": "getFileDownloadedPrefixSize",
            "file_id": currentId,
            "offset": offset
        ], requestKey: requestKey)
        return (resp["size"] as? NSNumber)?.int64Value ?? 0
    }

    private func fileSizeOnDisk(at path: String) -> Int64? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
    }

    private func readFileChunk(path: String, offset: Int64, length: Int) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: length)
        } catch {
            return nil
        }
    }

    // MARK: - Bounded Retry, Cancellation & Exact-Once Continuation

    private func sendTDLibWithRetry(
        _ request: [String: Any],
        requestKey: ObjectIdentifier,
        maxAttempts: Int = 3,
        timeoutSeconds: TimeInterval = 20.0
    ) async throws -> [String: Any] {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            if coordinator.isFloodWaiting() {
                let waitSec = coordinator.remainingWaitSeconds()
                if waitSec > 15 {
                    throw TelegramLibraryError.tdlibError(code: 429, message: "Server cooling down. Please wait \(waitSec)s and retry.")
                }
                try await Task.sleep(nanoseconds: UInt64(max(waitSec, 1)) * 1_000_000_000)
            }

            do {
                let result = try await sendTDLibOnce(request, requestKey: requestKey, timeoutSeconds: timeoutSeconds)
                coordinator.recordSuccess()
                return result
            } catch is CancellationError {
                throw CancellationError()
            } catch let TelegramLibraryError.tdlibError(code, message) where code == 429 || message.uppercased().contains("FLOOD_WAIT") {
                attempt += 1
                let waitSec = coordinator.recordErrorIfFloodWait(code: code, message: message) ?? 5
                if attempt >= maxAttempts || waitSec > 15 {
                    throw TelegramLibraryError.tdlibError(code: 429, message: "Server cooling down. Please wait \(waitSec)s and retry.")
                }
                try await Task.sleep(nanoseconds: UInt64(waitSec) * 1_000_000_000)
            } catch let TelegramLibraryError.tdlibError(code, message) where code == 400 || code == 404 {
                throw TelegramLibraryError.tdlibError(code: code, message: message)
            } catch {
                attempt += 1
                if attempt >= maxAttempts {
                    throw error
                }
                try await Task.sleep(nanoseconds: UInt64(attempt) * 400_000_000)
            }
        }
    }

    private func sendTDLibOnce(
        _ request: [String: Any],
        requestKey: ObjectIdentifier,
        timeoutSeconds: TimeInterval
    ) async throws -> [String: Any] {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let stateLock = NSLock()
                var resumed = false

                func finish(_ result: Result<[String: Any], Error>) {
                    stateLock.lock()
                    guard !resumed else {
                        stateLock.unlock()
                        return
                    }
                    resumed = true
                    stateLock.unlock()
                    continuation.resume(with: result)
                }

                let handle = self.client.sendRequest(request, timeoutSeconds: timeoutSeconds) { [weak self] response in
                    self?.withLock { _ = self?.activeHandles.removeValue(forKey: requestKey) }
                    if (response["@type"] as? String) == "error" {
                        let code = (response["code"] as? NSNumber)?.intValue ?? -1
                        let msg = response["message"] as? String ?? "Stream error"
                        if code == 499 {
                            finish(.failure(CancellationError()))
                        } else {
                            finish(.failure(TelegramLibraryError.tdlibError(code: code, message: msg)))
                        }
                    } else {
                        finish(.success(response))
                    }
                }
                stateLock.lock()
                let alreadyDone = resumed
                stateLock.unlock()
                if let handle {
                    let shouldCancel = self.withLock { () -> Bool in
                        if alreadyDone { return false }
                        if Task.isCancelled || self.isCancelledAll || self.finishedRequests.contains(requestKey) {
                            return true
                        }
                        self.activeHandles[requestKey] = handle
                        return false
                    }
                    if shouldCancel {
                        handle.cancel()
                    }
                }
            }
        } onCancel: { [weak self] in
            let handle = self?.withLock { self?.activeHandles.removeValue(forKey: requestKey) }
            handle?.cancel()
        }
    }
}
