import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Bridges AVURLAsset byte-range requests to TDLib sparse file downloads.
///
/// Anti-flood design:
/// - Event-driven via TDLib `updateFile` push notifications instead of rapid polling.
/// - 1024-byte aligned `downloadFile` windows (small probe window for 2-byte probes, 1MB for playback).
/// - Reads directly from disk once `is_downloading_completed == true` (zero extra RPCs).
/// - Shares global `TelegramTdLibGuard` flood-wait backoff and single active stream priority.
/// - Serializes all `AVAssetResourceLoadingRequest` mutations onto `workQueue`.
final class TelegramStreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let fileId: Int
    private let expectedSize: Int64
    private let mimeType: String
    private let fileName: String
    private let client: TDLibClientProtocol
    private let useLiveGuard: Bool

    private let workQueue = DispatchQueue(label: "com.medvault.tg.stream.loader", qos: .userInitiated)
    private let lock = NSLock()
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var activeHandles: [ObjectIdentifier: TDLibRequestHandle] = [:]
    private var finishedRequests: Set<ObjectIdentifier> = []
    private var waiters: [UUID: () -> Void] = [:]

    private var cachedLocalPath: String?
    private var cachedFileSize: Int64
    private var isDownloadCompleted = false
    private var updateObserverToken: UUID?
    private var isCancelledAll = false

    private static let alignment: Int64 = 1024
    private static let probeWindowThreshold: Int64 = 64 * 1024
    private static let streamWindowSize: Int64 = 1024 * 1024
    private static let readSliceSize: Int64 = 256 * 1024

    init(
        fileId: Int,
        expectedSize: Int64,
        mimeType: String,
        fileName: String = "",
        client: TDLibClientProtocol = TelegramAuthManager.shared
    ) {
        self.fileId = fileId
        self.expectedSize = max(0, expectedSize)
        self.cachedFileSize = max(0, expectedSize)
        self.mimeType = mimeType
        self.fileName = fileName
        self.client = client
        self.useLiveGuard = (client as AnyObject) === TelegramAuthManager.shared
        super.init()

        if useLiveGuard {
            TelegramTdLibGuard.shared.activateStream(fileId: fileId, client: client)
            updateObserverToken = TelegramAuthManager.shared.addUpdateObserver { [weak self] update in
                guard let self,
                      (update["@type"] as? String) == "updateFile",
                      let file = update["file"] as? [String: Any],
                      (file["id"] as? NSNumber)?.intValue == self.fileId else {
                    return
                }
                self.absorbFileObject(file)
                self.wakeAllWaiters()
            }
        }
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

    func cancelAll() {
        let (tasks, handles, token) = withLock { () -> ([Task<Void, Never>], [TDLibRequestHandle], UUID?) in
            isCancelledAll = true
            let t = Array(activeTasks.values)
            let h = Array(activeHandles.values)
            activeTasks.removeAll()
            activeHandles.removeAll()
            let tok = updateObserverToken
            updateObserverToken = nil
            return (t, h, tok)
        }
        if let token {
            TelegramAuthManager.shared.removeUpdateObserver(token)
        }
        for handle in handles { handle.cancel() }
        for task in tasks { task.cancel() }
        wakeAllWaiters()
    }

    deinit {
        cancelAll()
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let key = ObjectIdentifier(loadingRequest)
        if withLock({ isCancelledAll }) {
            return false
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.handle(loadingRequest: loadingRequest)
        }
        withLock {
            activeTasks[key]?.cancel()
            activeHandles[key]?.cancel()
            activeTasks[key] = task
        }
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        let (task, handle) = withLock { () -> (Task<Void, Never>?, TDLibRequestHandle?) in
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

    private func onWorkQueue(_ block: () -> Void) {
        workQueue.sync(execute: block)
    }

    private func finishRequest(_ loadingRequest: AVAssetResourceLoadingRequest, key: ObjectIdentifier, error: Error? = nil) {
        let shouldFinish = withLock { () -> Bool in
            guard !finishedRequests.contains(key) else { return false }
            finishedRequests.insert(key)
            return true
        }
        guard shouldFinish else { return }
        onWorkQueue {
            guard !loadingRequest.isCancelled && !loadingRequest.isFinished else { return }
            if let error {
                loadingRequest.finishLoading(with: error)
            } else {
                loadingRequest.finishLoading()
            }
        }
    }

    func handle(loadingRequest: AVAssetResourceLoadingRequest) async {
        let key = ObjectIdentifier(loadingRequest)
        defer {
            withLock {
                _ = activeTasks.removeValue(forKey: key)
                _ = activeHandles.removeValue(forKey: key)
                _ = finishedRequests.remove(key)
            }
        }

        do {
            try Task.checkCancellation()
            var fileInfo = withLock {
                (size: cachedFileSize, path: cachedLocalPath, completed: isDownloadCompleted)
            }
            if fileInfo.size == 0 || fileInfo.path == nil || (!fileInfo.completed && fileInfo.path?.isEmpty == true) {
                fileInfo = try await refreshFileMetadata(requestKey: key)
            }

            var totalSize = max(withLock { cachedFileSize }, fileInfo.size)
            withLock { cachedFileSize = totalSize }

            let resolvedUTI = Self.resolveContentType(mimeType: mimeType, fileName: fileName)
            onWorkQueue {
                guard !loadingRequest.isCancelled && !loadingRequest.isFinished else { return }
                if let infoRequest = loadingRequest.contentInformationRequest {
                    infoRequest.contentType = resolvedUTI
                    infoRequest.isByteRangeAccessSupported = true
                    if totalSize > 0 {
                        infoRequest.contentLength = totalSize
                    }
                }
            }

            if let dataRequest = loadingRequest.dataRequest {
                try await fulfill(
                    dataRequest: dataRequest,
                    loadingRequest: loadingRequest,
                    requestKey: key,
                    initialTotalSize: &totalSize
                )
            }

            if !Task.isCancelled && !loadingRequest.isCancelled {
                finishRequest(loadingRequest, key: key, error: nil)
            }
        } catch is CancellationError {
            // Cancelled cleanly by AVPlayer seek/teardown.
        } catch {
            if !Task.isCancelled && !loadingRequest.isCancelled {
                finishRequest(loadingRequest, key: key, error: error)
            }
        }
    }

    private func fulfill(
        dataRequest: AVAssetResourceLoadingDataRequest,
        loadingRequest: AVAssetResourceLoadingRequest,
        requestKey: ObjectIdentifier,
        initialTotalSize: inout Int64
    ) async throws {
        let wantsAllToEnd = dataRequest.requestsAllDataToEndOfResource
        let explicitLength = Int64(dataRequest.requestedLength)
        if !wantsAllToEnd && explicitLength <= 0 {
            return
        }

        var currentOffset = dataRequest.currentOffset
        let explicitEndOffset: Int64 = wantsAllToEnd ? Int64.max : (dataRequest.requestedOffset + explicitLength)
        var bytesDelivered: Int64 = 0

        let isSmallProbe = !wantsAllToEnd && explicitLength <= Self.probeWindowThreshold
        let windowSize: Int64 = isSmallProbe ? max(alignUp(explicitLength), 16 * 1024) : Self.streamWindowSize

        var lastRequestedWindowStart: Int64 = -1
        var lastMetadataRefreshAt: Date = .distantPast
        var lastPrefixCheckAt: Date = .distantPast
        var lastProgressAt = Date()
        let stallTimeoutSeconds: TimeInterval = 45
        let fallbackPollSeconds: TimeInterval = useLiveGuard ? 0.75 : 0.05

        while true {
            try Task.checkCancellation()
            if loadingRequest.isCancelled || withLock({ isCancelledAll }) {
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
                throw TelegramLibraryError.tdlibError(code: 408, message: "Stream stalled waiting for media data.")
            }

            // Fast path: entire file already downloaded on disk — zero TDLib RPCs needed.
            if state.completed, let path = state.path, !path.isEmpty {
                let diskSize = fileSizeOnDisk(at: path) ?? 0
                let authoritativeEnd = max(knownTotal, diskSize)
                if authoritativeEnd == 0 || currentOffset >= authoritativeEnd {
                    if bytesDelivered == 0 {
                        throw TelegramLibraryError.tdlibError(code: 404, message: "Media file is empty or unavailable.")
                    }
                    break
                }
                let toRead = Int(min(Self.readSliceSize, min(effectiveEnd, authoritativeEnd) - currentOffset))
                if toRead > 0, let chunk = readFileChunk(path: path, offset: currentOffset, length: toRead), !chunk.isEmpty {
                    let delivered = deliverChunk(chunk, to: dataRequest, loadingRequest: loadingRequest, key: requestKey)
                    if !delivered { throw CancellationError() }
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

            // Request aligned byte window from TDLib when advancing past half the previous window.
            let alignedStart = alignDown(currentOffset)
            if lastRequestedWindowStart < 0 || currentOffset >= lastRequestedWindowStart + max(windowSize / 2, Self.alignment) {
                if useLiveGuard && TelegramTdLibGuard.shared.isFloodWaiting() {
                    let secs = TelegramTdLibGuard.shared.remainingWaitSeconds()
                    throw TelegramLibraryError.tdlibError(code: 429, message: "Rate limit cooldown. Please wait \(secs)s and retry.")
                }

                var reqLimit = wantsAllToEnd ? windowSize : min(windowSize, alignUp(explicitEndOffset - alignedStart))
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

                let dlResp = try await sendTDLibWithRetry([
                    "@type": "downloadFile",
                    "file_id": fileId,
                    "priority": TelegramTdLibGuard.priorityStream,
                    "offset": alignedStart,
                    "limit": reqLimit,
                    "synchronous": false
                ], requestKey: requestKey)

                let absorbed = absorbFileObject(dlResp)
                if absorbed.size > 0 {
                    initialTotalSize = max(initialTotalSize, absorbed.size)
                    let discoveredSize = initialTotalSize
                    onWorkQueue {
                        guard !loadingRequest.isCancelled && !loadingRequest.isFinished else { return }
                        loadingRequest.contentInformationRequest?.contentLength = discoveredSize
                    }
                }
                lastRequestedWindowStart = alignedStart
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
                // Periodically refresh metadata (at most once per 1.5s on live TDLib) to discover size or EOF.
                if now.timeIntervalSince(lastMetadataRefreshAt) >= (useLiveGuard ? 1.5 : 0.05) {
                    let meta = try await refreshFileMetadata(requestKey: requestKey)
                    lastMetadataRefreshAt = Date()
                    if meta.size > 0 {
                        initialTotalSize = max(initialTotalSize, meta.size)
                        let discoveredSize = initialTotalSize
                        onWorkQueue {
                            guard !loadingRequest.isCancelled && !loadingRequest.isFinished else { return }
                            loadingRequest.contentInformationRequest?.contentLength = discoveredSize
                        }
                    }
                    if meta.completed {
                        let diskSize = meta.path.flatMap { fileSizeOnDisk(at: $0) } ?? 0
                        let authoritativeEnd = max(initialTotalSize, diskSize)
                        if authoritativeEnd == 0 || currentOffset >= authoritativeEnd {
                            if bytesDelivered == 0 {
                                throw TelegramLibraryError.tdlibError(code: 404, message: "Media file is empty or unavailable.")
                            }
                            break
                        }
                        continue
                    }
                }

                // Wait for TDLib `updateFile` push notification (or fallback timeout).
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
                let delivered = deliverChunk(chunk, to: dataRequest, loadingRequest: loadingRequest, key: requestKey)
                if !delivered { throw CancellationError() }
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

    private func deliverChunk(
        _ chunk: Data,
        to dataRequest: AVAssetResourceLoadingDataRequest,
        loadingRequest: AVAssetResourceLoadingRequest,
        key: ObjectIdentifier
    ) -> Bool {
        var delivered = false
        let alreadyFinished = withLock { finishedRequests.contains(key) || isCancelledAll }
        if alreadyFinished || Task.isCancelled { return false }
        onWorkQueue {
            guard !loadingRequest.isCancelled && !loadingRequest.isFinished else { return }
            dataRequest.respond(with: chunk)
            delivered = true
        }
        return delivered
    }

    // MARK: - Alignment

    private func alignDown(_ value: Int64) -> Int64 {
        value - (value % Self.alignment)
    }

    private func alignUp(_ value: Int64) -> Int64 {
        ((value + Self.alignment - 1) / Self.alignment) * Self.alignment
    }

    // MARK: - Metadata & File Access

    private func refreshFileMetadata(requestKey: ObjectIdentifier) async throws -> (size: Int64, path: String?, completed: Bool) {
        let resp = try await sendTDLibWithRetry([
            "@type": "getFile",
            "file_id": fileId
        ], requestKey: requestKey)
        return absorbFileObject(resp)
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
        let resp = try await sendTDLibWithRetry([
            "@type": "getFileDownloadedPrefixSize",
            "file_id": fileId,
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
        maxAttempts: Int = 3
    ) async throws -> [String: Any] {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            if useLiveGuard && TelegramTdLibGuard.shared.isFloodWaiting() {
                let waitSec = TelegramTdLibGuard.shared.remainingWaitSeconds()
                if waitSec > 15 {
                    throw TelegramLibraryError.tdlibError(code: 429, message: "Server cooling down. Please wait \(waitSec)s and retry.")
                }
                try await Task.sleep(nanoseconds: UInt64(max(waitSec, 1)) * 1_000_000_000)
            }

            do {
                let result = try await sendTDLibOnce(request, requestKey: requestKey, timeoutSeconds: 18.0)
                if useLiveGuard { TelegramTdLibGuard.shared.recordSuccess() }
                return result
            } catch is CancellationError {
                throw CancellationError()
            } catch let TelegramLibraryError.tdlibError(code, message) where code == 429 || message.uppercased().contains("FLOOD_WAIT") {
                attempt += 1
                let waitSec = useLiveGuard
                    ? (TelegramTdLibGuard.shared.recordErrorIfFloodWait(code: code, message: message) ?? 5)
                    : 5
                if attempt >= maxAttempts || waitSec > 15 {
                    throw TelegramLibraryError.tdlibError(code: 429, message: "Server cooling down. Please wait \(waitSec)s and retry.")
                }
                try await Task.sleep(nanoseconds: UInt64(waitSec) * 1_000_000_000)
            } catch let TelegramLibraryError.tdlibError(code, message) where code == 400 || code == 404 {
                // Non-retryable file/request error (e.g., deleted message or invalid file ID).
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
                if let handle {
                    self.withLock { self.activeHandles[requestKey] = handle }
                }
            }
        } onCancel: { [weak self] in
            let handle = self?.withLock { self?.activeHandles.removeValue(forKey: requestKey) }
            handle?.cancel()
        }
    }
}
