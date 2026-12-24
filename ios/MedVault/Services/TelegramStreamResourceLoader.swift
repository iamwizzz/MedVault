import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Bridges AVURLAsset byte-range requests to TDLib sparse file downloads
/// using `downloadFile` (offset, limit, priority) and `getFileDownloadedPrefixSize`.
final class TelegramStreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let fileId: Int
    private let expectedSize: Int64
    private let mimeType: String
    private let client: TDLibClientProtocol

    private let workQueue = DispatchQueue(label: "com.medvault.tg.stream.loader", qos: .userInitiated)
    private let lock = NSLock()
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var activeHandles: [ObjectIdentifier: TDLibRequestHandle] = [:]
    private var cachedLocalPath: String?
    private var cachedFileSize: Int64
    private var isDownloadCompleted = false
    private var floodWaitUntilMs: Int64 = 0

    init(
        fileId: Int,
        expectedSize: Int64,
        mimeType: String,
        client: TDLibClientProtocol = TelegramAuthManager.shared
    ) {
        self.fileId = fileId
        self.expectedSize = expectedSize
        self.cachedFileSize = expectedSize
        self.mimeType = mimeType
        self.client = client
        super.init()
    }

    static func makeStreamURL(fileId: Int, fileSizeBytes: Int64, mimeType: String) -> URL? {
        var components = URLComponents()
        components.scheme = "medvault-tg"
        components.host = "file"
        components.path = "/\(fileId)"
        components.queryItems = [
            URLQueryItem(name: "size", value: "\(fileSizeBytes)"),
            URLQueryItem(name: "mime", value: mimeType)
        ]
        return components.url
    }

    func makeAsset() -> AVURLAsset? {
        guard let url = Self.makeStreamURL(fileId: fileId, fileSizeBytes: expectedSize, mimeType: mimeType) else {
            return nil
        }
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: workQueue)
        return asset
    }

    func cancelAll() {
        let (tasks, handles) = withLock { () -> ([Task<Void, Never>], [TDLibRequestHandle]) in
            let t = Array(activeTasks.values)
            let h = Array(activeHandles.values)
            activeTasks.removeAll()
            activeHandles.removeAll()
            return (t, h)
        }
        for handle in handles { handle.cancel() }
        for task in tasks { task.cancel() }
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
        let (task, handle) = withLock {
            (activeTasks.removeValue(forKey: key), activeHandles.removeValue(forKey: key))
        }
        handle?.cancel()
        task?.cancel()
    }

    // MARK: - Request Handling (Testable Entry Point)

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func handle(loadingRequest: AVAssetResourceLoadingRequest) async {
        let key = ObjectIdentifier(loadingRequest)
        defer {
            withLock {
                _ = activeTasks.removeValue(forKey: key)
                _ = activeHandles.removeValue(forKey: key)
            }
        }

        do {
            try Task.checkCancellation()
            let fileInfo = try await refreshFileMetadata(requestKey: key)
            var totalSize = max(withLock { cachedFileSize }, fileInfo.size)
            withLock { cachedFileSize = totalSize }

            if let infoRequest = loadingRequest.contentInformationRequest {
                let uti = UTType(mimeType: mimeType)?.identifier ?? UTType.mpeg4Movie.identifier
                infoRequest.contentType = uti
                infoRequest.isByteRangeAccessSupported = true
                if totalSize > 0 {
                    infoRequest.contentLength = totalSize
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
                loadingRequest.finishLoading()
            }
        } catch is CancellationError {
            // Cancelled by AVPlayer during seek/teardown.
        } catch {
            if !Task.isCancelled && !loadingRequest.isCancelled {
                loadingRequest.finishLoading(with: error)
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
            // Request genuinely requires zero bytes.
            return
        }

        var currentOffset = dataRequest.currentOffset
        let explicitEndOffset: Int64 = wantsAllToEnd ? Int64.max : (dataRequest.requestedOffset + explicitLength)
        var bytesDelivered: Int64 = 0

        let readSliceSize: Int64 = 256 * 1024
        let tdlibWindowSize: Int64 = 2 * 1024 * 1024
        var lastRequestedDownloadOffset: Int64 = -1
        var consecutiveErrors = 0
        var lastProgressAt = Date()
        let stallTimeoutSeconds: TimeInterval = 45

        while true {
            try Task.checkCancellation()
            if loadingRequest.isCancelled { throw CancellationError() }

            let knownTotal = max(initialTotalSize, withLock { cachedFileSize })
            initialTotalSize = knownTotal
            let effectiveEnd: Int64 = wantsAllToEnd
                ? (knownTotal > 0 ? knownTotal : Int64.max)
                : (knownTotal > 0 ? min(explicitEndOffset, knownTotal) : explicitEndOffset)

            if currentOffset >= effectiveEnd {
                break
            }

            if Date().timeIntervalSince(lastProgressAt) > stallTimeoutSeconds {
                throw TelegramLibraryError.tdlibError(code: 408, message: "Stream stalled waiting for media bytes.")
            }

            if lastRequestedDownloadOffset < 0 || currentOffset >= lastRequestedDownloadOffset + (tdlibWindowSize / 2) {
                let remaining = (knownTotal > 0) ? max(knownTotal - currentOffset, 1) : tdlibWindowSize
                let limit = min(tdlibWindowSize, remaining)
                do {
                    let dlResp = try await sendTDLibWithRetry([
                        "@type": "downloadFile",
                        "file_id": fileId,
                        "priority": 32,
                        "offset": currentOffset,
                        "limit": limit,
                        "synchronous": false
                    ], requestKey: requestKey)
                    absorbFileObject(dlResp, infoRequest: loadingRequest.contentInformationRequest)
                    lastRequestedDownloadOffset = currentOffset
                    consecutiveErrors = 0
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    consecutiveErrors += 1
                    if consecutiveErrors >= 4 { throw error }
                    try await Task.sleep(nanoseconds: UInt64(min(1 << consecutiveErrors, 8)) * 250_000_000)
                    continue
                }
            }

            let availablePrefix: Int64
            do {
                availablePrefix = try await getDownloadedPrefixSize(at: currentOffset, requestKey: requestKey)
                consecutiveErrors = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                consecutiveErrors += 1
                if consecutiveErrors >= 5 { throw error }
                try await Task.sleep(nanoseconds: UInt64(min(1 << consecutiveErrors, 8)) * 200_000_000)
                continue
            }

            if availablePrefix <= 0 {
                // Re-query file metadata to discover unknown size or authoritative completion/EOF.
                let meta = try await refreshFileMetadata(requestKey: requestKey)
                if meta.size > 0, let infoReq = loadingRequest.contentInformationRequest {
                    infoReq.contentLength = meta.size
                }
                let updatedTotal = max(initialTotalSize, meta.size)
                initialTotalSize = updatedTotal

                if meta.completed {
                    let diskSize = meta.path.flatMap { fileSizeOnDisk(at: $0) } ?? 0
                    let authoritativeEnd = max(updatedTotal, diskSize)
                    if authoritativeEnd == 0 || currentOffset >= authoritativeEnd {
                        if bytesDelivered == 0 {
                            throw TelegramLibraryError.tdlibError(code: 404, message: "Media file is empty or unavailable.")
                        }
                        break // Clean EOF reached after delivering valid bytes.
                    }
                }

                try await Task.sleep(nanoseconds: 60_000_000)
                continue
            }

            guard let path = try await currentLocalPath(requestKey: requestKey) else {
                try await Task.sleep(nanoseconds: 60_000_000)
                continue
            }

            let latestTotal = max(initialTotalSize, withLock { cachedFileSize })
            let targetEnd = wantsAllToEnd
                ? (latestTotal > 0 ? latestTotal : Int64.max)
                : (latestTotal > 0 ? min(explicitEndOffset, latestTotal) : explicitEndOffset)

            let remainingToEnd = targetEnd - currentOffset
            guard remainingToEnd > 0 else { break }

            let toRead = Int(min(availablePrefix, min(readSliceSize, remainingToEnd)))
            guard toRead > 0 else {
                try await Task.sleep(nanoseconds: 40_000_000)
                continue
            }

            if let chunk = readFileChunk(path: path, offset: currentOffset, length: toRead), !chunk.isEmpty {
                try Task.checkCancellation()
                if loadingRequest.isCancelled { throw CancellationError() }
                dataRequest.respond(with: chunk)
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
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }

        if bytesDelivered == 0 && (wantsAllToEnd || explicitLength > 0) {
            throw TelegramLibraryError.tdlibError(code: 404, message: "No media bytes available at requested offset.")
        }
    }

    // MARK: - Metadata & File Access

    private func refreshFileMetadata(requestKey: ObjectIdentifier) async throws -> (size: Int64, path: String?, completed: Bool) {
        let resp = try await sendTDLibWithRetry([
            "@type": "getFile",
            "file_id": fileId
        ], requestKey: requestKey)
        return absorbFileObject(resp, infoRequest: nil)
    }

    @discardableResult
    private func absorbFileObject(
        _ resp: [String: Any],
        infoRequest: AVAssetResourceLoadingContentInformationRequest?
    ) -> (size: Int64, path: String?, completed: Bool) {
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
        if size > 0, let infoRequest {
            infoRequest.contentLength = size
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
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let waitUntil = withLock { floodWaitUntilMs }
            if waitUntil > nowMs {
                let waitSec = min(Int((waitUntil - nowMs) / 1000) + 1, 20)
                try await Task.sleep(nanoseconds: UInt64(waitSec) * 1_000_000_000)
            }

            do {
                return try await sendTDLibOnce(request, requestKey: requestKey, timeoutSeconds: 15.0)
            } catch is CancellationError {
                throw CancellationError()
            } catch let TelegramLibraryError.tdlibError(code, message) where code == 429 || message.uppercased().contains("FLOOD_WAIT") {
                attempt += 1
                let digits = message.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                let waitSec = min(max(Int(digits) ?? 5, 1), 30)
                withLock {
                    floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSec) * 1000
                }
                if attempt >= maxAttempts || waitSec > 20 {
                    throw TelegramLibraryError.tdlibError(code: code, message: message)
                }
                try await Task.sleep(nanoseconds: UInt64(waitSec) * 1_000_000_000)
            } catch {
                attempt += 1
                if attempt >= maxAttempts {
                    throw error
                }
                try await Task.sleep(nanoseconds: UInt64(attempt) * 300_000_000)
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
