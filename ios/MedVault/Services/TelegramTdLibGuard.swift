import Foundation

/// Role and base priority for coordinated TDLib file transfers.
enum TDLibTransferRole: Int, Comparable, CaseIterable, Sendable {
    case thumbnail = 1
    case download = 12
    case pdf = 22
    case stream = 32

    static func < (lhs: TDLibTransferRole, rhs: TDLibTransferRole) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var isForeground: Bool {
        self == .stream || self == .pdf
    }
}

/// Ownership token issued when a consumer subscribes to a TDLib file transfer.
struct TDLibConsumerTicket: Hashable, Sendable {
    let token: UUID
    let fileId: Int
    let role: TDLibTransferRole
    let generation: UInt64
}

/// Read-only snapshot of a coordinated transfer's observable state.
struct TDLibTransferSnapshot: Equatable, Sendable {
    let fileId: Int
    let generation: UInt64
    let consumerCount: Int
    let activePriority: Int
    let isDispatched: Bool
    let isCompleted: Bool
    let lastKnownSize: Int64
    let lastKnownDownloadedSize: Int64
    let lastKnownPath: String?
}

/// Authoritative coordinator for TDLib transfers, flood-wait backoff, metadata
/// spacing, priority scheduling, fairness aging, and refcounted file ownership.
///
/// Key guarantees:
/// - Multiple consumers requesting the same `fileId` share a single transfer record.
/// - Releasing one consumer never cancels the underlying TDLib file download while
///   another valid consumer still holds a ticket for that `fileId`.
/// - `cancelDownloadFile` is sent only when the final consumer releases an
///   active, non-completed, dispatched transfer.
/// - TDLib `updateFile` does not carry client-defined generations, so updates are
///   reconciled locally against the coordinator's active transfer record and fanned
///   out only to currently registered consumers.
/// - No callbacks, `client.sendRequest`, or `handle.cancel()` calls are ever
///   invoked while holding `lock`.
final class TelegramTdLibGuard: ObservableObject {
    static let shared = TelegramTdLibGuard()

    static let priorityStream = TDLibTransferRole.stream.rawValue
    static let priorityPDF = TDLibTransferRole.pdf.rawValue
    static let priorityDownload = TDLibTransferRole.download.rawValue
    static let priorityThumbnail = TDLibTransferRole.thumbnail.rawValue

    private static let defaultMinMetadataSpacingMs: Int64 = 250
    private static let defaultMaxConcurrentThumbnails = 2
    private static let defaultMaxConcurrentDownloads = 1
    private static let maxConcurrentForegroundStreams = 1
    private static let maxConcurrentForegroundPDFs = 1
    private static let agingBonusPerSecond: Int = 1
    private static let maxAgingBonus: Int = 12

    private struct ConsumerRecord {
        let token: UUID
        let role: TDLibTransferRole
        let generation: UInt64
        let owner: String
        let enqueuedAtMs: Int64
        let onUpdate: (([String: Any]) -> Void)?
        let onNeedsFullDownload: (() -> Void)?
    }

    private struct ByteRange: Equatable {
        let start: Int64
        let end: Int64 // exclusive; Int64.max for full file
        func covers(start reqStart: Int64, end reqEnd: Int64) -> Bool {
            self.start <= reqStart && self.end >= reqEnd
        }
    }

    private struct TransferRecord {
        let fileId: Int
        var generation: UInt64
        var consumers: [UUID: ConsumerRecord] = [:]
        var activePriority: Int = 0
        var activeOffset: Int64 = 0
        var activeLimit: Int64 = 0
        var lastKnownSize: Int64 = 0
        var lastKnownDownloadedSize: Int64 = 0
        var lastKnownPath: String?
        var isDispatched: Bool = false
        var activeFullDownloadDispatched: Bool = false
        var dispatchedRanges: [ByteRange] = []
        var activeDispatchedPriority: Int = 0
        var isCompleted: Bool = false
        var inFlightHandles: [UUID: TDLibRequestHandle] = [:]
    }

    private struct ScheduledOperation {
        let id: UUID
        let ticket: TDLibConsumerTicket
        let enqueuedAtMs: Int64
        let client: TDLibClientProtocol?
        let operation: (TDLibConsumerTicket) -> Void
    }

    private let lock = NSLock()
    private let defaultClientProvider: () -> TDLibClientProtocol
    private let minMetadataSpacingMs: Int64
    private let maxConcurrentThumbnails: Int
    private let maxConcurrentDownloads: Int
    private let nowProviderMs: () -> Int64

    private var lastMetadataRequestMs: Int64 = 0
    private var floodWaitUntilMs: Int64 = 0
    private var consecutiveFloodHits: Int = 0

    private var nextGeneration: UInt64 = 1
    private var transfers: [Int: TransferRecord] = [:]
    private var latestGenerationByFile: [Int: UInt64] = [:]
    private var activeSlotOwners: [TDLibTransferRole: Set<Int>] = [:]
    private var scheduledOperations: [ScheduledOperation] = []

    // Legacy ticket storage for backward-compatible activate/release helpers.
    private var legacyStreamTicket: TDLibConsumerTicket?
    private var legacyPDFTicket: TDLibConsumerTicket?

    private var thumbnailQueueDispatch = DispatchQueue(label: "com.medvault.tdlib.thumbs", qos: .utility)
    private var schedulerWakeWorkItem: DispatchWorkItem?

    @Published private(set) var floodWaitRemainingSeconds: Int = 0
    private var countdownTimer: DispatchSourceTimer?

    init(
        client: TDLibClientProtocol? = nil,
        minMetadataSpacingMs: Int64 = defaultMinMetadataSpacingMs,
        maxConcurrentThumbnails: Int = defaultMaxConcurrentThumbnails,
        maxConcurrentDownloads: Int = defaultMaxConcurrentDownloads,
        nowProviderMs: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        if let client {
            self.defaultClientProvider = { client }
        } else {
            self.defaultClientProvider = { TelegramAuthManager.shared }
        }
        self.minMetadataSpacingMs = max(0, minMetadataSpacingMs)
        self.maxConcurrentThumbnails = max(1, maxConcurrentThumbnails)
        self.maxConcurrentDownloads = max(1, maxConcurrentDownloads)
        self.nowProviderMs = nowProviderMs
    }

    deinit {
        countdownTimer?.cancel()
        schedulerWakeWorkItem?.cancel()
    }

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
        // TDLib provides the exact server FLOOD_WAIT duration; clamp safely without overflow or inflation.
        let waitSeconds = min(max(baseSeconds, 1), 300)
        lock.lock()
        consecutiveFloodHits = min(consecutiveFloodHits + 1, 5)
        let deadline = nowProviderMs() + Int64(waitSeconds) * 1000
        if deadline > floodWaitUntilMs {
            floodWaitUntilMs = deadline
        }
        lock.unlock()
        scheduleWakeAfterFloodWait()
        startCountdownIfNeeded()
        return waitSeconds
    }

    func recordSuccess() {
        var shouldPump = false
        lock.lock()
        if nowProviderMs() >= floodWaitUntilMs {
            consecutiveFloodHits = 0
            shouldPump = !scheduledOperations.isEmpty
        }
        lock.unlock()
        if shouldPump {
            pumpScheduledOperations()
        }
    }

    func isFloodWaiting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return nowProviderMs() < floodWaitUntilMs
    }

    func remainingWaitSeconds() -> Int {
        lock.lock()
        let diff = floodWaitUntilMs - nowProviderMs()
        lock.unlock()
        return diff <= 0 ? 0 : Int((diff + 999) / 1000)
    }

    /// Sets an explicit flood-wait deadline (used for deterministic tests and global sync).
    func setFloodWait(seconds: TimeInterval) {
        lock.lock()
        if seconds <= 0 {
            floodWaitUntilMs = 0
            consecutiveFloodHits = 0
            schedulerWakeWorkItem?.cancel()
            schedulerWakeWorkItem = nil
        } else {
            floodWaitUntilMs = nowProviderMs() + Int64(ceil(seconds * 1000))
        }
        lock.unlock()
        if seconds > 0 {
            scheduleWakeAfterFloodWait()
            startCountdownIfNeeded()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.floodWaitRemainingSeconds = 0
                self?.countdownTimer?.cancel()
                self?.countdownTimer = nil
            }
            pumpScheduledOperations()
        }
    }

    private func scheduleWakeAfterFloodWait() {
        let waitMs: Int64
        lock.lock()
        waitMs = max(0, floodWaitUntilMs - nowProviderMs())
        schedulerWakeWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pumpScheduledOperations()
        }
        schedulerWakeWorkItem = work
        lock.unlock()

        let delay = Double(waitMs) / 1000.0 + 0.05
        thumbnailQueueDispatch.asyncAfter(deadline: .now() + min(max(delay, 0.05), 300.0), execute: work)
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
                    self.pumpScheduledOperations()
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
        let now = nowProviderMs()
        let nextAllowed = max(now, lastMetadataRequestMs + minMetadataSpacingMs)
        lastMetadataRequestMs = nextAllowed
        return max(0, nextAllowed - now)
    }

    // MARK: - Coordinated Transfer Ownership & Refcounted Consumers

    @discardableResult
    func registerConsumer(
        fileId: Int,
        role: TDLibTransferRole,
        owner: String,
        onUpdate: (([String: Any]) -> Void)? = nil,
        onNeedsFullDownload: (() -> Void)? = nil
    ) -> TDLibConsumerTicket {
        lock.lock()
        let now = nowProviderMs()
        let token = UUID()

        var record: TransferRecord
        if let existing = transfers[fileId], !existing.consumers.isEmpty {
            record = existing
        } else {
            let gen = nextGeneration
            nextGeneration += 1
            latestGenerationByFile[fileId] = gen
            record = TransferRecord(fileId: fileId, generation: gen)
        }

        let consumer = ConsumerRecord(
            token: token,
            role: role,
            generation: record.generation,
            owner: owner,
            enqueuedAtMs: now,
            onUpdate: onUpdate,
            onNeedsFullDownload: onNeedsFullDownload
        )
        record.consumers[token] = consumer
        record.activePriority = record.consumers.values.map { $0.role.rawValue }.max() ?? role.rawValue
        transfers[fileId] = record

        let cachedFile: [String: Any]? = {
            if record.lastKnownSize > 0 || (record.lastKnownPath?.isEmpty == false) || record.isCompleted {
                return [
                    "@type": "file",
                    "id": fileId,
                    "size": record.lastKnownSize,
                    "expected_size": record.lastKnownSize,
                    "local": [
                        "path": record.lastKnownPath ?? "",
                        "downloaded_size": record.lastKnownDownloadedSize,
                        "is_downloading_completed": record.isCompleted
                    ]
                ]
            }
            return nil
        }()
        let ticket = TDLibConsumerTicket(token: token, fileId: fileId, role: role, generation: record.generation)
        lock.unlock()

        if let cachedFile, let onUpdate {
            onUpdate(cachedFile)
        }
        return ticket
    }

    /// Releases a consumer ticket. Sends `cancelDownloadFile` if and only if
    /// no valid consumers remain for that file, the transfer was dispatched,
    /// it has not completed, and `cancelIfUnused` is true.
    /// If a partial-range consumer departs while a full-file consumer (PDF/download)
    /// still remains, triggers the remaining consumer's `onNeedsFullDownload` callback
    /// outside the lock so the transfer finishes seamlessly.
    /// Returns `true` if `cancelDownloadFile` was issued to the TDLib client.
    @discardableResult
    func releaseConsumer(
        _ ticket: TDLibConsumerTicket,
        cancelIfUnused: Bool = true,
        client: TDLibClientProtocol? = nil
    ) -> Bool {
        var handlesToCancel: [TDLibRequestHandle] = []
        var shouldSendCancelDownload = false
        var shouldPump = false
        var promoteCallback: (() -> Void)?

        lock.lock()
        // Drop any queued operation owned by this departed consumer.
        let beforeCount = scheduledOperations.count
        scheduledOperations.removeAll { $0.ticket.token == ticket.token }
        if scheduledOperations.count != beforeCount {
            shouldPump = true
        }

        // Reject stale generation tickets so an old consumer cannot cancel a newer transfer.
        guard var record = transfers[ticket.fileId], record.generation == ticket.generation else {
            lock.unlock()
            if shouldPump { pumpScheduledOperations() }
            return false
        }

        guard let removed = record.consumers.removeValue(forKey: ticket.token) else {
            lock.unlock()
            if shouldPump { pumpScheduledOperations() }
            return false
        }

        // Release role-specific slot if no remaining consumer shares that role on this fileId.
        let roleStillPresent = record.consumers.values.contains { $0.role == removed.role }
        if !roleStillPresent {
            if var set = activeSlotOwners[removed.role] {
                set.remove(ticket.fileId)
                activeSlotOwners[removed.role] = set.isEmpty ? nil : set
                shouldPump = true
            }
        }

        if record.consumers.isEmpty {
            handlesToCancel = Array(record.inFlightHandles.values)
            record.inFlightHandles.removeAll()
            shouldSendCancelDownload = cancelIfUnused && record.isDispatched && !record.isCompleted
            transfers.removeValue(forKey: ticket.fileId)
            // Keep latestGenerationByFile bounded if needed, retaining monotonic IDs safely.
            if latestGenerationByFile.count > 512 {
                latestGenerationByFile.removeValue(forKey: ticket.fileId)
            }
            shouldPump = true
        } else {
            record.activePriority = record.consumers.values.map { $0.role.rawValue }.max() ?? 0
            // If a stream holding only a partial range departs while a PDF/download still needs
            // the full file, reset range-only state so the remaining full-file consumer can continue.
            if removed.role == .stream && !roleStillPresent && !record.activeFullDownloadDispatched && !record.isCompleted {
                if let candidate = record.consumers.values
                    .filter({ $0.role == .pdf || $0.role == .download })
                    .sorted(by: { $0.role > $1.role })
                    .first {
                    record.isDispatched = false
                    record.dispatchedRanges.removeAll()
                    promoteCallback = candidate.onNeedsFullDownload
                }
            }
            transfers[ticket.fileId] = record
        }
        lock.unlock()

        for handle in handlesToCancel {
            handle.cancel()
        }

        if shouldSendCancelDownload {
            let activeClient = client ?? defaultClientProvider()
            _ = activeClient.sendRequest([
                "@type": "cancelDownloadFile",
                "file_id": ticket.fileId,
                "only_if_pending": false
            ], timeoutSeconds: 8) { _ in }
        }

        if let promoteCallback {
            promoteCallback()
        }

        if shouldPump {
            pumpScheduledOperations()
        }
        return shouldSendCancelDownload
    }

    /// Atomically claims the right to send an underlying TDLib `downloadFile` RPC.
    /// Guarantees that while a transfer is active for `fileId`, multiple shared
    /// consumers (stream, PDF, download, thumbnail) produce at most ONE active
    /// `downloadFile` dispatch, while allowing a foreground stream to advance to
    /// new uncovered sparse byte ranges when no full-file download is active.
    func claimDownloadDispatch(
        ticket: TDLibConsumerTicket,
        offset: Int64 = 0,
        limit: Int64 = 0,
        priority: Int? = nil
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard !isFloodWaitingUnsafe(),
              var record = transfers[ticket.fileId],
              record.generation == ticket.generation,
              record.consumers[ticket.token] != nil,
              !record.isCompleted else {
            return false
        }

        let isFullFile = (offset == 0 && limit == 0)
        let reqStart = max(0, offset)
        let reqEnd: Int64 = (limit <= 0) ? Int64.max : (reqStart + limit)

        // If a full-file download is already dispatched, never send a duplicate.
        if record.activeFullDownloadDispatched {
            return false
        }

        if record.isDispatched {
            // Non-stream consumers share the already-active transfer instead of duplicating RPCs.
            if ticket.role != .stream {
                return false
            }
            // Stream consumers suppress duplicate/covered sparse range windows.
            if record.dispatchedRanges.contains(where: { $0.covers(start: reqStart, end: reqEnd) }) {
                return false
            }
        }

        record.isDispatched = true
        record.activeOffset = reqStart
        record.activeLimit = max(0, limit)
        if isFullFile {
            record.activeFullDownloadDispatched = true
            record.dispatchedRanges = [ByteRange(start: 0, end: Int64.max)]
        } else {
            record.dispatchedRanges.append(ByteRange(start: reqStart, end: reqEnd))
            if record.dispatchedRanges.count > 64 {
                record.dispatchedRanges.removeFirst(record.dispatchedRanges.count - 64)
            }
        }
        let effPriority = priority ?? ticket.role.rawValue
        record.activeDispatchedPriority = max(record.activeDispatchedPriority, effPriority)
        record.activePriority = max(record.activePriority, effPriority)
        transfers[ticket.fileId] = record
        return true
    }

    /// Removes a specific failed or cancelled sparse range window from `dispatchedRanges`
    /// so a subsequent retry or seek-back can re-dispatch it instead of stalling forever.
    func releaseFailedDownloadRange(
        ticket: TDLibConsumerTicket,
        offset: Int64,
        limit: Int64
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard var record = transfers[ticket.fileId],
              record.generation == ticket.generation,
              !record.activeFullDownloadDispatched,
              limit > 0 else {
            return
        }
        let target = ByteRange(start: max(0, offset), end: max(0, offset) + limit)
        record.dispatchedRanges.removeAll { $0 == target }
        if record.dispatchedRanges.isEmpty {
            record.isDispatched = false
        }
        transfers[ticket.fileId] = record
    }

    func markTransferDispatched(
        fileId: Int,
        generation: UInt64,
        offset: Int64 = 0,
        limit: Int64 = 0,
        priority: Int? = nil
    ) {
        lock.lock()
        guard var record = transfers[fileId], record.generation == generation else {
            lock.unlock()
            return
        }
        let isFullFile = (offset == 0 && limit == 0)
        let reqStart = max(0, offset)
        let reqEnd: Int64 = (limit <= 0) ? Int64.max : (reqStart + limit)
        record.isDispatched = true
        record.activeOffset = reqStart
        record.activeLimit = max(0, limit)
        if isFullFile {
            record.activeFullDownloadDispatched = true
            record.dispatchedRanges = [ByteRange(start: 0, end: Int64.max)]
        } else {
            record.dispatchedRanges.append(ByteRange(start: reqStart, end: reqEnd))
            if record.dispatchedRanges.count > 64 {
                record.dispatchedRanges.removeFirst(record.dispatchedRanges.count - 64)
            }
        }
        if let priority, priority > record.activePriority {
            record.activePriority = priority
            record.activeDispatchedPriority = max(record.activeDispatchedPriority, priority)
        }
        transfers[fileId] = record
        lock.unlock()
    }

    func attachTransferHandle(fileId: Int, generation: UInt64, consumerToken: UUID, handle: TDLibRequestHandle) {
        var cancelImmediately = false
        lock.lock()
        if var record = transfers[fileId],
           record.generation == generation,
           record.consumers[consumerToken] != nil {
            record.inFlightHandles[consumerToken] = handle
            transfers[fileId] = record
        } else {
            cancelImmediately = true
        }
        lock.unlock()

        if cancelImmediately {
            handle.cancel()
        }
    }

    func clearTransferHandle(fileId: Int, generation: UInt64, consumerToken: UUID) {
        lock.lock()
        if var record = transfers[fileId], record.generation == generation {
            record.inFlightHandles.removeValue(forKey: consumerToken)
            transfers[fileId] = record
        }
        lock.unlock()
    }

    // MARK: - Unified Priority + Fairness Scheduler

    /// Schedules a file transfer operation under global concurrency limits,
    /// explicit role priority, aging fairness, and shared flood-wait gating.
    func scheduleTransferOperation(
        ticket: TDLibConsumerTicket,
        client: TDLibClientProtocol? = nil,
        operation: @escaping (TDLibConsumerTicket) -> Void
    ) {
        var shouldRunNow = false
        lock.lock()
        guard let record = transfers[ticket.fileId],
              record.generation == ticket.generation,
              record.consumers[ticket.token] != nil else {
            lock.unlock()
            return
        }

        if !isFloodWaitingUnsafe() && canAcquireSlotUnsafe(role: ticket.role, fileId: ticket.fileId) {
            markSlotAcquiredUnsafe(role: ticket.role, fileId: ticket.fileId)
            shouldRunNow = true
        } else {
            scheduledOperations.append(
                ScheduledOperation(
                    id: UUID(),
                    ticket: ticket,
                    enqueuedAtMs: nowProviderMs(),
                    client: client,
                    operation: operation
                )
            )
            // Keep queue bounded and release the evicted consumer cleanly so it never leaks.
            if scheduledOperations.count > 128 {
                if let dropIdx = scheduledOperations.firstIndex(where: { $0.ticket.role == .thumbnail }) {
                    let evicted = scheduledOperations.remove(at: dropIdx)
                    lock.unlock()
                    _ = releaseConsumer(evicted.ticket, cancelIfUnused: false, client: evicted.client)
                    return
                }
            }
        }
        lock.unlock()

        if shouldRunNow {
            operation(ticket)
        }
    }

    /// Explicitly pumps queued transfer operations obeying priority, fairness aging,
    /// concurrency caps, and flood-wait state.
    func pumpScheduledOperations() {
        var toDispatch: [ScheduledOperation] = []

        lock.lock()
        if isFloodWaitingUnsafe() {
            lock.unlock()
            return
        }

        let now = nowProviderMs()
        // Drop orphaned operations whose consumer ticket was already released.
        scheduledOperations.removeAll { op in
            guard let rec = transfers[op.ticket.fileId] else { return true }
            return rec.generation != op.ticket.generation || rec.consumers[op.ticket.token] == nil
        }

        while !scheduledOperations.isEmpty {
            // Pick highest effective priority among currently eligible operations.
            var bestIndex: Int?
            var bestScore = Int.min

            for (idx, op) in scheduledOperations.enumerated() {
                guard canAcquireSlotUnsafe(role: op.ticket.role, fileId: op.ticket.fileId) else {
                    continue
                }
                let waitSeconds = max(0, Int((now - op.enqueuedAtMs) / 1000))
                let aging = op.ticket.role.isForeground ? 0 : min(waitSeconds * Self.agingBonusPerSecond, Self.maxAgingBonus)
                let score = op.ticket.role.rawValue + aging
                if score > bestScore {
                    bestScore = score
                    bestIndex = idx
                }
            }

            guard let chosen = bestIndex else { break }
            let op = scheduledOperations.remove(at: chosen)
            markSlotAcquiredUnsafe(role: op.ticket.role, fileId: op.ticket.fileId)
            toDispatch.append(op)
        }
        lock.unlock()

        for op in toDispatch {
            op.operation(op.ticket)
        }
    }

    private func canAcquireSlotUnsafe(role: TDLibTransferRole, fileId: Int) -> Bool {
        let current = activeSlotOwners[role] ?? []
        if current.contains(fileId) { return true }

        switch role {
        case .stream:
            return current.count < Self.maxConcurrentForegroundStreams
        case .pdf:
            return current.count < Self.maxConcurrentForegroundPDFs
        case .download:
            return current.count < maxConcurrentDownloads
        case .thumbnail:
            let streamActive = !(activeSlotOwners[.stream]?.isEmpty ?? true)
            let allowed = streamActive ? 1 : maxConcurrentThumbnails
            return current.count < allowed
        }
    }

    private func markSlotAcquiredUnsafe(role: TDLibTransferRole, fileId: Int) {
        var current = activeSlotOwners[role] ?? []
        current.insert(fileId)
        activeSlotOwners[role] = current
    }

    private func releaseAllSlotsForFileUnsafe(fileId: Int) {
        for role in TDLibTransferRole.allCases {
            if var set = activeSlotOwners[role] {
                set.remove(fileId)
                activeSlotOwners[role] = set.isEmpty ? nil : set
            }
        }
    }

    // MARK: - Transfer Updates & Failures

    /// Reconciles a TDLib `file` object (from `updateFile` or RPC response) against
    /// the coordinator's active transfer record and notifies only active consumers.
    func recordTransferUpdate(_ fileObject: [String: Any]) {
        guard let fileId = (fileObject["id"] as? NSNumber)?.intValue else { return }

        var callbacks: [([String: Any]) -> Void] = []
        var shouldPump = false

        lock.lock()
        guard var record = transfers[fileId], !record.consumers.isEmpty else {
            lock.unlock()
            return
        }

        let size = max(
            (fileObject["size"] as? NSNumber)?.int64Value ?? 0,
            (fileObject["expected_size"] as? NSNumber)?.int64Value ?? 0
        )
        if size > record.lastKnownSize {
            record.lastKnownSize = size
        }

        if let local = fileObject["local"] as? [String: Any] {
            if let path = local["path"] as? String, !path.isEmpty {
                record.lastKnownPath = path
            }
            let downloaded = (local["downloaded_size"] as? NSNumber)?.int64Value ?? 0
            if downloaded > record.lastKnownDownloadedSize {
                record.lastKnownDownloadedSize = downloaded
            }
            if let completed = local["is_downloading_completed"] as? Bool, completed {
                record.isCompleted = true
                record.inFlightHandles.removeAll()
                releaseAllSlotsForFileUnsafe(fileId: fileId)
                shouldPump = true
            }
        }

        transfers[fileId] = record
        callbacks = record.consumers.values.compactMap { $0.onUpdate }
        lock.unlock()

        for cb in callbacks {
            cb(fileObject)
        }
        if shouldPump {
            pumpScheduledOperations()
        }
    }

    @discardableResult
    func recordTransferFailure(fileId: Int, generation: UInt64, code: Int, message: String) -> Int? {
        let waitSeconds = recordErrorIfFloodWait(code: code, message: message)

        var shouldPump = false
        lock.lock()
        if var record = transfers[fileId], record.generation == generation {
            record.isDispatched = false
            record.activeFullDownloadDispatched = false
            record.dispatchedRanges.removeAll()
            transfers[fileId] = record
            releaseAllSlotsForFileUnsafe(fileId: fileId)
            shouldPump = true
        }
        lock.unlock()

        if shouldPump {
            pumpScheduledOperations()
        }
        return waitSeconds
    }

    // MARK: - Legacy Facade Methods (Backward Compatible)

    func activateStream(fileId: Int, client: TDLibClientProtocol = TelegramAuthManager.shared) {
        guard fileId > 0 else { return }
        lock.lock()
        let prev = legacyStreamTicket
        lock.unlock()
        if let prev, prev.fileId != fileId {
            _ = releaseConsumer(prev, cancelIfUnused: true, client: client)
        }
        let ticket = registerConsumer(fileId: fileId, role: .stream, owner: "legacy-stream")
        lock.lock()
        legacyStreamTicket = ticket
        lock.unlock()
    }

    func releaseStream(fileId: Int, client: TDLibClientProtocol = TelegramAuthManager.shared) {
        guard fileId > 0 else { return }
        lock.lock()
        let prev = legacyStreamTicket
        if prev?.fileId == fileId {
            legacyStreamTicket = nil
        }
        lock.unlock()
        if let prev, prev.fileId == fileId {
            _ = releaseConsumer(prev, cancelIfUnused: true, client: client)
        }
    }

    func activatePDF(fileId: Int, client: TDLibClientProtocol = TelegramAuthManager.shared) {
        guard fileId > 0 else { return }
        lock.lock()
        let prev = legacyPDFTicket
        lock.unlock()
        if let prev, prev.fileId != fileId {
            _ = releaseConsumer(prev, cancelIfUnused: true, client: client)
        }
        let ticket = registerConsumer(fileId: fileId, role: .pdf, owner: "legacy-pdf")
        lock.lock()
        legacyPDFTicket = ticket
        lock.unlock()
    }

    func releasePDF(fileId: Int, client: TDLibClientProtocol = TelegramAuthManager.shared) {
        guard fileId > 0 else { return }
        lock.lock()
        let prev = legacyPDFTicket
        if prev?.fileId == fileId {
            legacyPDFTicket = nil
        }
        lock.unlock()
        if let prev, prev.fileId == fileId {
            _ = releaseConsumer(prev, cancelIfUnused: true, client: client)
        }
    }

    // MARK: - Throttled Thumbnails (coordinated through shared scheduler)

    func requestThumbnail(fileId: Int, client: TDLibClientProtocol? = nil, completion: @escaping (String) -> Void) {
        guard fileId > 0, !isFloodWaiting() else { return }
        let activeClient = client ?? defaultClientProvider()

        lock.lock()
        let alreadyActiveForThumb = transfers[fileId]?.consumers.values.contains(where: { $0.role == .thumbnail }) ?? false
        lock.unlock()
        if alreadyActiveForThumb { return }

        let ticket = registerConsumer(fileId: fileId, role: .thumbnail, owner: "thumbnail-\(fileId)")
        scheduleTransferOperation(ticket: ticket, client: activeClient) { [weak self] activeTicket in
            guard let self else { return }
            let delayMs = self.reserveMetadataDelayMs()
            self.thumbnailQueueDispatch.asyncAfter(deadline: .now() + .milliseconds(Int(delayMs))) { [weak self] in
                guard let self else { return }
                if self.isFloodWaiting() {
                    _ = self.releaseConsumer(activeTicket, cancelIfUnused: false, client: activeClient)
                    return
                }
                guard self.claimDownloadDispatch(
                    ticket: activeTicket,
                    offset: 0,
                    limit: 0,
                    priority: Self.priorityThumbnail
                ) else {
                    _ = self.releaseConsumer(activeTicket, cancelIfUnused: false, client: activeClient)
                    return
                }
                let handle = activeClient.sendRequest([
                    "@type": "downloadFile",
                    "file_id": activeTicket.fileId,
                    "priority": Self.priorityThumbnail,
                    "offset": 0,
                    "limit": 0,
                    "synchronous": true
                ], timeoutSeconds: 20) { [weak self] response in
                    guard let self else { return }
                    self.clearTransferHandle(fileId: activeTicket.fileId, generation: activeTicket.generation, consumerToken: activeTicket.token)
                    if (response["@type"] as? String) == "error" {
                        let code = (response["code"] as? NSNumber)?.intValue ?? -1
                        let msg = response["message"] as? String ?? ""
                        self.recordTransferFailure(fileId: activeTicket.fileId, generation: activeTicket.generation, code: code, message: msg)
                    } else {
                        self.recordSuccess()
                        self.recordTransferUpdate(response)
                        if let local = response["local"] as? [String: Any],
                           let path = local["path"] as? String,
                           !path.isEmpty,
                           FileManager.default.fileExists(atPath: path) {
                            DispatchQueue.main.async {
                                completion(path)
                            }
                        }
                    }
                    _ = self.releaseConsumer(activeTicket, cancelIfUnused: false, client: activeClient)
                }
                if let handle {
                    self.attachTransferHandle(fileId: activeTicket.fileId, generation: activeTicket.generation, consumerToken: activeTicket.token, handle: handle)
                }
            }
        }
    }

    // MARK: - Inspection Helpers (Logging / Tests)

    func activeConsumerCount(fileId: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return transfers[fileId]?.consumers.count ?? 0
    }

    func consumerRoles(fileId: Int) -> [TDLibTransferRole] {
        lock.lock()
        defer { lock.unlock() }
        return transfers[fileId]?.consumers.values.map { $0.role } ?? []
    }

    func activePriority(fileId: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return transfers[fileId]?.activePriority ?? 0
    }

    func currentGeneration(fileId: Int) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return transfers[fileId]?.generation ?? latestGenerationByFile[fileId] ?? 0
    }

    func activeTransferCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return transfers.count
    }

    func queuedOperationCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return scheduledOperations.count
    }

    func transferSnapshot(fileId: Int) -> TDLibTransferSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let record = transfers[fileId] else { return nil }
        return TDLibTransferSnapshot(
            fileId: record.fileId,
            generation: record.generation,
            consumerCount: record.consumers.count,
            activePriority: record.activePriority,
            isDispatched: record.isDispatched,
            isCompleted: record.isCompleted,
            lastKnownSize: record.lastKnownSize,
            lastKnownDownloadedSize: record.lastKnownDownloadedSize,
            lastKnownPath: record.lastKnownPath
        )
    }

    private func isFloodWaitingUnsafe() -> Bool {
        nowProviderMs() < floodWaitUntilMs
    }
}
