import Foundation

/// Global TDLib safety guardrails matching Android's `TelegramTdLibGuard`:
/// - Shared FLOOD_WAIT_X / HTTP 429 exponential backoff across all modules.
/// - Minimum spacing between metadata RPCs so rapid taps never burst.
/// - Single active video stream priority (cancels stale stream downloads immediately).
/// - Single active PDF download priority.
/// - Capped concurrent thumbnail queue (max 2 in flight, priority 1, skipped while flood-waiting).
final class TelegramTdLibGuard: ObservableObject {
    static let shared = TelegramTdLibGuard()

    static let priorityStream = 32
    static let priorityPDF = 22
    static let priorityDownload = 12
    static let priorityThumbnail = 1

    private static let minMetadataSpacingMs: Int64 = 250
    private static let maxConcurrentThumbnails = 2

    private let lock = NSLock()
    private var lastMetadataRequestMs: Int64 = 0
    private var floodWaitUntilMs: Int64 = 0
    private var consecutiveFloodHits: Int = 0
    private var activeStreamFileId: Int = 0
    private var activePDFFileId: Int = 0

    private struct ThumbnailRequest {
        let fileId: Int
        let completion: (String) -> Void
    }

    private var thumbnailQueue: [ThumbnailRequest] = []
    private var thumbnailInFlight: Int = 0
    private var thumbnailActiveKeys: Set<Int> = []
    private let thumbnailQueueDispatch = DispatchQueue(label: "com.medvault.tdlib.thumbs", qos: .utility)

    @Published private(set) var floodWaitRemainingSeconds: Int = 0
    private var countdownTimer: DispatchSourceTimer?

    private init() {}

    // MARK: - Flood Wait

    static func parseFloodWaitSeconds(code: Int, message: String) -> Int? {
        if let range = message.range(of: #"(?:FLOOD_WAIT_|retry after\s+)(\d+)"#, options: [.regularExpression, .caseInsensitive]) {
            let match = String(message[range])
            let digits = match.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            if let seconds = Int(digits), seconds > 0 {
                return seconds
            }
        }
        if code == 429 || message.uppercased().contains("TOO_MANY_REQUESTS") {
            return 15
        }
        return nil
    }

    @discardableResult
    func recordErrorIfFloodWait(code: Int, message: String) -> Int? {
        guard let baseSeconds = Self.parseFloodWaitSeconds(code: code, message: message) else {
            return nil
        }
        let waitSeconds: Int
        lock.lock()
        consecutiveFloodHits = min(consecutiveFloodHits + 1, 5)
        let multiplied = baseSeconds * (1 << (consecutiveFloodHits - 1))
        waitSeconds = min(max(multiplied, baseSeconds), 300)
        let deadline = Self.nowMs() + Int64(waitSeconds) * 1000
        if deadline > floodWaitUntilMs {
            floodWaitUntilMs = deadline
        }
        lock.unlock()
        startCountdownIfNeeded()
        return waitSeconds
    }

    func recordSuccess() {
        lock.lock()
        if Self.nowMs() >= floodWaitUntilMs {
            consecutiveFloodHits = 0
        }
        lock.unlock()
    }

    func isFloodWaiting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return Self.nowMs() < floodWaitUntilMs
    }

    func remainingWaitSeconds() -> Int {
        lock.lock()
        let diff = floodWaitUntilMs - Self.nowMs()
        lock.unlock()
        return diff <= 0 ? 0 : Int((diff + 999) / 1000)
    }

    private func startCountdownIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.floodWaitRemainingSeconds = self.remainingWaitSeconds()
            guard self.countdownTimer == nil, self.floodWaitRemainingSeconds > 0 else { return }
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let rem = self.remainingWaitSeconds()
                self.floodWaitRemainingSeconds = rem
                if rem <= 0 {
                    self.countdownTimer?.cancel()
                    self.countdownTimer = nil
                }
            }
            self.countdownTimer = timer
            timer.resume()
        }
    }

    // MARK: - Metadata Spacing

    func reserveMetadataDelayMs() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let now = Self.nowMs()
        let nextAllowed = max(now, lastMetadataRequestMs + Self.minMetadataSpacingMs)
        lastMetadataRequestMs = nextAllowed
        return max(0, nextAllowed - now)
    }

    // MARK: - Priority Isolation (Single Active Stream / PDF)

    func activateStream(fileId: Int, client: TDLibClientProtocol = TelegramAuthManager.shared) {
        guard fileId > 0 else { return }
        let previous: Int
        lock.lock()
        previous = activeStreamFileId
        activeStreamFileId = fileId
        lock.unlock()
        if previous > 0 && previous != fileId {
            _ = client.sendRequest([
                "@type": "cancelDownloadFile",
                "file_id": previous,
                "only_if_pending": false
            ], timeoutSeconds: 8) { _ in }
        }
    }

    func releaseStream(fileId: Int, client: TDLibClientProtocol = TelegramAuthManager.shared) {
        guard fileId > 0 else { return }
        let shouldCancel: Bool
        lock.lock()
        if activeStreamFileId == fileId {
            activeStreamFileId = 0
            shouldCancel = true
        } else {
            shouldCancel = false
        }
        lock.unlock()
        if shouldCancel {
            _ = client.sendRequest([
                "@type": "cancelDownloadFile",
                "file_id": fileId,
                "only_if_pending": false
            ], timeoutSeconds: 8) { _ in }
        }
    }

    func activatePDF(fileId: Int, client: TDLibClientProtocol = TelegramAuthManager.shared) {
        guard fileId > 0 else { return }
        let previous: Int
        lock.lock()
        previous = activePDFFileId
        activePDFFileId = fileId
        lock.unlock()
        if previous > 0 && previous != fileId {
            _ = client.sendRequest([
                "@type": "cancelDownloadFile",
                "file_id": previous,
                "only_if_pending": false
            ], timeoutSeconds: 8) { _ in }
        }
    }

    func releasePDF(fileId: Int) {
        guard fileId > 0 else { return }
        lock.lock()
        if activePDFFileId == fileId {
            activePDFFileId = 0
        }
        lock.unlock()
    }

    // MARK: - Throttled Thumbnails (max 2 concurrent, priority 1)

    func requestThumbnail(fileId: Int, completion: @escaping (String) -> Void) {
        guard fileId > 0, !isFloodWaiting() else { return }
        lock.lock()
        guard !thumbnailActiveKeys.contains(fileId) else {
            lock.unlock()
            return
        }
        thumbnailActiveKeys.insert(fileId)
        thumbnailQueue.append(ThumbnailRequest(fileId: fileId, completion: completion))
        lock.unlock()
        pumpThumbnails()
    }

    private func pumpThumbnails() {
        while true {
            lock.lock()
            if isFloodWaitingUnsafe() {
                for dropped in thumbnailQueue {
                    thumbnailActiveKeys.remove(dropped.fileId)
                }
                thumbnailQueue.removeAll()
                lock.unlock()
                return
            }
            guard thumbnailInFlight < Self.maxConcurrentThumbnails, !thumbnailQueue.isEmpty else {
                lock.unlock()
                return
            }
            let next = thumbnailQueue.removeFirst()
            thumbnailInFlight += 1
            lock.unlock()

            let delayMs = reserveMetadataDelayMs()
            thumbnailQueueDispatch.asyncAfter(deadline: .now() + .milliseconds(Int(delayMs))) { [weak self] in
                guard let self else { return }
                if self.isFloodWaiting() {
                    self.finishThumbnail(fileId: next.fileId)
                    return
                }
                _ = TelegramAuthManager.shared.sendRequest([
                    "@type": "downloadFile",
                    "file_id": next.fileId,
                    "priority": Self.priorityThumbnail,
                    "offset": 0,
                    "limit": 0,
                    "synchronous": true
                ], timeoutSeconds: 20) { [weak self] response in
                    guard let self else { return }
                    if (response["@type"] as? String) == "error" {
                        let code = (response["code"] as? NSNumber)?.intValue ?? -1
                        let msg = response["message"] as? String ?? ""
                        self.recordErrorIfFloodWait(code: code, message: msg)
                    } else {
                        self.recordSuccess()
                        if let local = response["local"] as? [String: Any],
                           let path = local["path"] as? String,
                           !path.isEmpty,
                           FileManager.default.fileExists(atPath: path) {
                            DispatchQueue.main.async {
                                next.completion(path)
                            }
                        }
                    }
                    self.finishThumbnail(fileId: next.fileId)
                }
            }
        }
    }

    private func finishThumbnail(fileId: Int) {
        lock.lock()
        thumbnailActiveKeys.remove(fileId)
        thumbnailInFlight = max(0, thumbnailInFlight - 1)
        lock.unlock()
        pumpThumbnails()
    }

    private func isFloodWaitingUnsafe() -> Bool {
        Self.nowMs() < floodWaitUntilMs
    }

    private static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }
}
