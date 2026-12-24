import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Bridges AVURLAsset byte-range requests to TDLib sparse file downloads
/// using `downloadFile` (offset, limit, priority) and `getFileDownloadedPrefixSize`.
final class TelegramStreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let fileId: Int
    private let expectedSize: Int64
    private let mimeType: String

    private let workQueue = DispatchQueue(label: "com.medvault.tg.stream.loader", qos: .userInitiated)
    private let lock = NSLock()
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var cachedLocalPath: String?
    private var cachedFileSize: Int64

    init(fileId: Int, expectedSize: Int64, mimeType: String) {
        self.fileId = fileId
        self.expectedSize = expectedSize
        self.cachedFileSize = expectedSize
        self.mimeType = mimeType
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
        lock.lock()
        let tasks = Array(activeTasks.values)
        activeTasks.removeAll()
        lock.unlock()
        for task in tasks {
            task.cancel()
        }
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
            self.lock.lock()
            self.activeTasks.removeValue(forKey: key)
            self.lock.unlock()
        }
        lock.lock()
        activeTasks[key] = task
        lock.unlock()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        lock.lock()
        let task = activeTasks.removeValue(forKey: key)
        lock.unlock()
        task?.cancel()
    }

    // MARK: - Request Handling

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func handle(loadingRequest: AVAssetResourceLoadingRequest) async {
        let key = ObjectIdentifier(loadingRequest)
        defer {
            withLock { _ = activeTasks.removeValue(forKey: key) }
        }

        do {
            let fileInfo = try await ensureFileMetadata()
            let totalSize = max(cachedFileSize, fileInfo.size)
            cachedFileSize = totalSize

            if let infoRequest = loadingRequest.contentInformationRequest {
                let uti = UTType(mimeType: mimeType)?.identifier ?? UTType.mpeg4Movie.identifier
                infoRequest.contentType = uti
                infoRequest.isByteRangeAccessSupported = true
                if totalSize > 0 {
                    infoRequest.contentLength = totalSize
                }
            }

            if let dataRequest = loadingRequest.dataRequest {
                try await fulfill(dataRequest: dataRequest, totalSize: totalSize)
            }

            if !Task.isCancelled {
                loadingRequest.finishLoading()
            }
        } catch is CancellationError {
            // Cancelled by AVPlayer during seek/teardown.
        } catch {
            if !Task.isCancelled {
                loadingRequest.finishLoading(with: error)
            }
        }
    }

    private func fulfill(dataRequest: AVAssetResourceLoadingDataRequest, totalSize: Int64) async throws {
        var currentOffset = dataRequest.currentOffset
        let endOffset: Int64
        if dataRequest.requestsAllDataToEndOfResource, totalSize > 0 {
            endOffset = totalSize
        } else if dataRequest.requestedLength > 0 {
            endOffset = dataRequest.requestedOffset + Int64(dataRequest.requestedLength)
        } else {
            return
        }

        let readSliceSize: Int64 = 256 * 1024
        let tdlibWindowSize: Int64 = 2 * 1024 * 1024
        var lastRequestedDownloadOffset: Int64 = -1

        while currentOffset < endOffset {
            try Task.checkCancellation()

            if lastRequestedDownloadOffset < 0 || currentOffset >= lastRequestedDownloadOffset + (tdlibWindowSize / 2) {
                let limit = totalSize > 0 ? min(tdlibWindowSize, totalSize - currentOffset) : tdlibWindowSize
                _ = try? await sendTDLib([
                    "@type": "downloadFile",
                    "file_id": fileId,
                    "priority": 32,
                    "offset": currentOffset,
                    "limit": max(limit, 1),
                    "synchronous": false
                ])
                lastRequestedDownloadOffset = currentOffset
            }

            let availablePrefix = try await getDownloadedPrefixSize(at: currentOffset)
            guard availablePrefix > 0, let path = await currentLocalPath() else {
                try await Task.sleep(nanoseconds: 60_000_000)
                continue
            }

            let toRead = Int(min(availablePrefix, min(readSliceSize, endOffset - currentOffset)))
            guard toRead > 0 else {
                try await Task.sleep(nanoseconds: 40_000_000)
                continue
            }

            if let chunk = readFileChunk(path: path, offset: currentOffset, length: toRead), !chunk.isEmpty {
                dataRequest.respond(with: chunk)
                currentOffset += Int64(chunk.count)
            } else {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    private func ensureFileMetadata() async throws -> (size: Int64, path: String?) {
        if cachedFileSize > 0, let path = withLock({ cachedLocalPath }), !path.isEmpty {
            return (cachedFileSize, path)
        }
        let resp = try await sendTDLib([
            "@type": "getFile",
            "file_id": fileId
        ])
        let size = max(
            (resp["size"] as? NSNumber)?.int64Value ?? 0,
            (resp["expected_size"] as? NSNumber)?.int64Value ?? 0
        )
        let path = (resp["local"] as? [String: Any])?["path"] as? String
        if let path, !path.isEmpty {
            withLock { cachedLocalPath = path }
        }
        return (size, path)
    }

    private func currentLocalPath() async -> String? {
        if let existing = withLock({ cachedLocalPath }), !existing.isEmpty, FileManager.default.fileExists(atPath: existing) {
            return existing
        }
        let resp = try? await sendTDLib(["@type": "getFile", "file_id": fileId])
        if let path = (resp?["local"] as? [String: Any])?["path"] as? String, !path.isEmpty {
            withLock { cachedLocalPath = path }
            return path
        }
        return nil
    }

    private func getDownloadedPrefixSize(at offset: Int64) async throws -> Int64 {
        let resp = try await sendTDLib([
            "@type": "getFileDownloadedPrefixSize",
            "file_id": fileId,
            "offset": offset
        ])
        return (resp["size"] as? NSNumber)?.int64Value ?? 0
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

    private func sendTDLib(_ request: [String: Any]) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            TelegramAuthManager.shared.sendRequest(request) { response in
                if (response["@type"] as? String) == "error" {
                    let code = (response["code"] as? NSNumber)?.intValue ?? -1
                    let msg = response["message"] as? String ?? "Telegram stream error"
                    continuation.resume(throwing: TelegramLibraryError.tdlibError(code: code, message: msg))
                } else {
                    continuation.resume(returning: response)
                }
            }
        }
    }
}
