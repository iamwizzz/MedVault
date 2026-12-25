import Combine
import Foundation

struct DownloadedPDF: Identifiable, Codable, Hashable {
    var id: String { stableId }
    let stableId: String
    let title: String
    let fileName: String
    let localPath: String
    let downloadedAt: Int64
    let subjectName: String
}

struct ActiveDownloadItem: Identifiable, Equatable {
    enum Status: String, Codable {
        case queued
        case downloading
        case paused
        case failed
    }

    var id: String { stableId }
    let stableId: String
    let fileId: Int
    let title: String
    let isPDF: Bool
    var progress: Double
    var downloadedBytes: Int64
    var totalBytes: Int64
    var status: Status = .queued
    var errorMessage: String?
}

@MainActor
final class DownloadStore: ObservableObject {
    static let shared = DownloadStore()

    @Published private(set) var downloadedLectures: [DownloadedLecture] = []
    @Published private(set) var downloadedPDFs: [DownloadedPDF] = []
    @Published private(set) var activeDownloads: [String: ActiveDownloadItem] = [:]
    @Published private(set) var lastPersistenceError: String?

    private struct Snapshot: Codable {
        var lectures: [DownloadedLecture]
        var pdfs: [DownloadedPDF]
    }

    private struct QueuedEntry: Codable {
        let stableId: String
        let fileId: Int
        let isPDF: Bool
        var lecture: TelegramLecture?
        var pdf: TelegramStudyDocument?
        var status: ActiveDownloadItem.Status
        var retryCount: Int
        var downloadedBytes: Int64
        var totalBytes: Int64
        var errorMessage: String?
    }

    private let maxConcurrentDownloads = 1
    private let maxRetries = 3

    private let metadataURL: URL
    private let queueURL: URL
    private let offlineDir: URL
    private let client: TDLibClientProtocol
    private let coordinator: TelegramTdLibGuard
    private let isClientReady: () -> Bool

    private var queue: [String: QueuedEntry] = [:]
    private var transferGenerations: [String: Int] = [:]
    private var nextGeneration: Int = 1
    private var activeTickets: [String: TDLibConsumerTicket] = [:]
    private var inflightHandles: [String: TDLibRequestHandle] = [:]
    private var authCancellable: AnyCancellable?
    private var floodWaitUntilMs: Int64 = 0
    private var floodWaitWakeTask: Task<Void, Never>?

    convenience init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        self.init(
            baseDirectory: dir,
            client: TelegramAuthManager.shared,
            coordinator: .shared,
            isClientReady: { TelegramAuthManager.shared.state.isReady },
            observeUpdates: true
        )
    }

    init(
        baseDirectory: URL,
        client: TDLibClientProtocol,
        coordinator: TelegramTdLibGuard = .shared,
        isClientReady: @escaping () -> Bool = { TelegramAuthManager.shared.state.isReady },
        observeUpdates: Bool = false
    ) {
        self.client = client
        self.coordinator = coordinator
        self.isClientReady = isClientReady
        self.offlineDir = baseDirectory.appendingPathComponent("OfflineMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: offlineDir, withIntermediateDirectories: true)
        self.metadataURL = baseDirectory.appendingPathComponent("downloads.json")
        self.queueURL = baseDirectory.appendingPathComponent("download_queue.json")

        load()
        loadQueueAndRecover()
        if observeUpdates {
            observeAuthForRecovery()
        }
    }

    func totalVideoBytes() -> Int64 {
        downloadedLectures.reduce(0) { sum, item in
            let size = (try? FileManager.default.attributesOfItem(atPath: item.localPath)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }

    func totalPDFBytes() -> Int64 {
        downloadedPDFs.reduce(0) { sum, item in
            let size = (try? FileManager.default.attributesOfItem(atPath: item.localPath)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }

    func localLecturePath(for stableId: String) -> String? {
        guard let item = downloadedLectures.first(where: { $0.fileId == stableId }),
              FileManager.default.fileExists(atPath: item.localPath) else {
            return nil
        }
        return item.localPath
    }

    func localPDFPath(for stableId: String) -> String? {
        guard let item = downloadedPDFs.first(where: { $0.stableId == stableId }),
              FileManager.default.fileExists(atPath: item.localPath) else {
            return nil
        }
        return item.localPath
    }

    // MARK: - Start / Pause / Resume / Cancel / Import

    func downloadLecture(_ lecture: TelegramLecture) {
        guard localLecturePath(for: lecture.stableId) == nil,
              queue[lecture.stableId] == nil,
              !queue.values.contains(where: { $0.fileId == lecture.fileId }) else { return }

        let entry = QueuedEntry(
            stableId: lecture.stableId,
            fileId: lecture.fileId,
            isPDF: false,
            lecture: lecture,
            pdf: nil,
            status: .queued,
            retryCount: 0,
            downloadedBytes: 0,
            totalBytes: lecture.fileSizeBytes,
            errorMessage: nil
        )
        queue[lecture.stableId] = entry
        syncActiveItem(from: entry)
        saveQueue()
        pumpQueue()
    }

    func downloadPDF(_ doc: TelegramStudyDocument) {
        guard localPDFPath(for: doc.stableId) == nil,
              queue[doc.stableId] == nil,
              !queue.values.contains(where: { $0.fileId == doc.fileId }) else { return }

        let entry = QueuedEntry(
            stableId: doc.stableId,
            fileId: doc.fileId,
            isPDF: true,
            lecture: nil,
            pdf: doc,
            status: .queued,
            retryCount: 0,
            downloadedBytes: 0,
            totalBytes: doc.fileSizeBytes,
            errorMessage: nil
        )
        queue[doc.stableId] = entry
        syncActiveItem(from: entry)
        saveQueue()
        pumpQueue()
    }

    func pauseDownload(stableId: String) {
        guard var entry = queue[stableId] else { return }
        entry.status = .paused
        queue[stableId] = entry
        transferGenerations.removeValue(forKey: stableId)
        inflightHandles.removeValue(forKey: stableId)?.cancel()
        if let ticket = activeTickets.removeValue(forKey: stableId) {
            _ = coordinator.releaseConsumer(ticket, cancelIfUnused: true, client: client)
        }
        syncActiveItem(from: entry)
        saveQueue()
        pumpQueue()
    }

    func resumeDownload(stableId: String) {
        guard var entry = queue[stableId] else { return }
        entry.status = .queued
        entry.errorMessage = nil
        entry.retryCount = 0
        queue[stableId] = entry
        syncActiveItem(from: entry)
        saveQueue()
        pumpQueue()
    }

    func cancelDownload(stableId: String) {
        guard queue.removeValue(forKey: stableId) != nil else { return }
        transferGenerations.removeValue(forKey: stableId)
        inflightHandles.removeValue(forKey: stableId)?.cancel()
        if let ticket = activeTickets.removeValue(forKey: stableId) {
            _ = coordinator.releaseConsumer(ticket, cancelIfUnused: true, client: client)
        }
        activeDownloads.removeValue(forKey: stableId)
        saveQueue()
        pumpQueue()
    }

    func importLocalFile(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let ext = url.pathExtension.lowercased()
        let fileName = url.lastPathComponent
        let title = (fileName as NSString).deletingPathExtension
        let stableId = "local:\(UUID().uuidString)"
        let destURL = offlineDir.appendingPathComponent("local_\(UUID().uuidString.prefix(8))_\(fileName)")

        do {
            try FileManager.default.copyItem(at: url, to: destURL)
        } catch {
            lastPersistenceError = "Failed to import file: \(error.localizedDescription)"
            return
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if ext == "pdf" {
            let record = DownloadedPDF(
                stableId: stableId,
                title: title,
                fileName: fileName,
                localPath: destURL.path,
                downloadedAt: nowMs,
                subjectName: "Imported"
            )
            downloadedPDFs.insert(record, at: 0)
        } else {
            let record = DownloadedLecture(
                fileId: stableId,
                name: title,
                localPath: destURL.path,
                downloadId: nowMs,
                downloadedAt: nowMs,
                source: "local",
                mimeType: "video/\(ext.isEmpty ? "mp4" : ext)"
            )
            downloadedLectures.insert(record, at: 0)
        }
        save()
    }

    func clearWatchedLectures(completedIds: Set<String>) -> Int {
        let toDelete = downloadedLectures.filter { completedIds.contains($0.fileId) }
        for item in toDelete {
            try? FileManager.default.removeItem(atPath: item.localPath)
        }
        downloadedLectures.removeAll { completedIds.contains($0.fileId) }
        save()
        return toDelete.count
    }

    func deleteLecture(_ lecture: DownloadedLecture) {
        try? FileManager.default.removeItem(atPath: lecture.localPath)
        downloadedLectures.removeAll { $0.fileId == lecture.fileId }
        save()
    }

    func deletePDF(_ pdf: DownloadedPDF) {
        try? FileManager.default.removeItem(atPath: pdf.localPath)
        downloadedPDFs.removeAll { $0.stableId == pdf.stableId }
        save()
    }

    // MARK: - Queue & Concurrency

    func pumpQueue() {
        guard isClientReady() else { return }

        if coordinator.isFloodWaiting() {
            let delaySec = Double(max(coordinator.remainingWaitSeconds(), 1)) + 0.2
            scheduleFloodWaitWake(delaySeconds: min(delaySec, 30.0))
            return
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if floodWaitUntilMs > nowMs {
            let delaySec = min(Double(floodWaitUntilMs - nowMs) / 1000.0 + 0.2, 30.0)
            scheduleFloodWaitWake(delaySeconds: delaySec)
            return
        }
        floodWaitWakeTask?.cancel()
        floodWaitWakeTask = nil

        let activeCount = queue.values.filter { $0.status == .downloading }.count
        guard activeCount < maxConcurrentDownloads else { return }

        let slots = maxConcurrentDownloads - activeCount
        let candidates = queue.values
            .filter { $0.status == .queued }
            .sorted { $0.stableId < $1.stableId }
            .prefix(slots)

        for var entry in candidates {
            entry.status = .downloading
            queue[entry.stableId] = entry
            syncActiveItem(from: entry)
            saveQueue()
            requestTDLibDownload(for: entry)
        }
    }

    private func scheduleFloodWaitWake(delaySeconds: TimeInterval) {
        floodWaitWakeTask?.cancel()
        floodWaitWakeTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(max(delaySeconds, 0.2) * 1_000_000_000))
            } catch {
                return
            }
            guard let self else { return }
            self.floodWaitWakeTask = nil
            self.pumpQueue()
        }
    }

    private func requestTDLibDownload(for entry: QueuedEntry) {
        let generation = nextGeneration
        nextGeneration += 1
        transferGenerations[entry.stableId] = generation

        // Release any stale ticket for this stableId before registering the new attempt.
        if let oldTicket = activeTickets.removeValue(forKey: entry.stableId) {
            _ = coordinator.releaseConsumer(oldTicket, cancelIfUnused: false, client: client)
        }

        let stableId = entry.stableId
        let role: TDLibTransferRole = entry.isPDF ? .pdf : .download
        let ticket = coordinator.registerConsumer(
            fileId: entry.fileId,
            role: role,
            owner: "download-\(stableId)-g\(generation)",
            onUpdate: { [weak self] file in
                Task { @MainActor [weak self] in
                    self?.processFileObject(file, expectedStableId: stableId, expectedGeneration: generation)
                }
            },
            onNeedsFullDownload: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.transferGenerations[stableId] == generation,
                          self.queue[stableId]?.status == .downloading,
                          let currentTicket = self.activeTickets[stableId] else {
                        return
                    }
                    self.dispatchTDLibDownload(for: entry, ticket: currentTicket, generation: generation)
                }
            }
        )
        activeTickets[stableId] = ticket

        coordinator.scheduleTransferOperation(ticket: ticket, client: client) { [weak self] activeTicket in
            Task { @MainActor [weak self] in
                guard let self,
                      self.transferGenerations[stableId] == generation,
                      self.queue[stableId]?.status == .downloading else {
                    return
                }
                self.dispatchTDLibDownload(for: entry, ticket: activeTicket, generation: generation)
            }
        }
    }

    private func dispatchTDLibDownload(for entry: QueuedEntry, ticket: TDLibConsumerTicket, generation: Int) {
        let priority = entry.isPDF ? TelegramTdLibGuard.priorityPDF : TelegramTdLibGuard.priorityDownload
        // Single-dispatch guarantee: share any already-active transfer for this fileId.
        guard coordinator.claimDownloadDispatch(
            ticket: ticket,
            offset: 0,
            limit: 0,
            priority: priority
        ) else {
            // If flood-wait began between scheduling and dispatch, re-queue so the single slot never deadlocks.
            if coordinator.isFloodWaiting(), var current = queue[entry.stableId], current.status == .downloading {
                current.status = .queued
                queue[entry.stableId] = current
                syncActiveItem(from: current)
                if let active = activeTickets.removeValue(forKey: entry.stableId) {
                    _ = coordinator.releaseConsumer(active, cancelIfUnused: false, client: client)
                }
                transferGenerations.removeValue(forKey: entry.stableId)
                saveQueue()
                pumpQueue()
            }
            return
        }

        let handle = client.sendRequest([
            "@type": "downloadFile",
            "file_id": entry.fileId,
            "priority": priority,
            "offset": 0,
            "limit": 0,
            "synchronous": false
        ], timeoutSeconds: 30) { [weak self] response in
            guard let self else { return }
            self.coordinator.clearTransferHandle(fileId: entry.fileId, generation: ticket.generation, consumerToken: ticket.token)
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.transferGenerations[entry.stableId] == generation else { return }
                self.inflightHandles.removeValue(forKey: entry.stableId)
                guard self.queue[entry.stableId]?.status == .downloading else { return }
                if (response["@type"] as? String) == "error" {
                    let code = (response["code"] as? NSNumber)?.intValue ?? -1
                    let msg = response["message"] as? String ?? "Download failed."
                    self.handleDownloadError(stableId: entry.stableId, generation: generation, code: code, message: msg)
                } else {
                    self.coordinator.recordSuccess()
                    self.coordinator.recordTransferUpdate(response)
                    self.processFileObject(response, expectedStableId: entry.stableId, expectedGeneration: generation)
                }
            }
        }
        if let handle {
            if transferGenerations[entry.stableId] == generation, queue[entry.stableId]?.status == .downloading {
                inflightHandles[entry.stableId] = handle
                coordinator.attachTransferHandle(fileId: entry.fileId, generation: ticket.generation, consumerToken: ticket.token, handle: handle)
            } else {
                handle.cancel()
            }
        }
    }

    private func handleDownloadError(stableId: String, generation: Int, code: Int, message: String) {
        guard transferGenerations[stableId] == generation,
              var entry = queue[stableId],
              entry.status == .downloading else {
            return
        }

        if let ticket = activeTickets.removeValue(forKey: stableId) {
            if code == 499 {
                // Client-side cancel: release ticket and re-queue cleanly so the single-slot queue never deadlocks.
                _ = coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: client)
                transferGenerations.removeValue(forKey: stableId)
                entry.status = .queued
                queue[stableId] = entry
                syncActiveItem(from: entry)
                saveQueue()
                pumpQueue()
                return
            }
            let waitSec = coordinator.recordTransferFailure(fileId: ticket.fileId, generation: ticket.generation, code: code, message: message)
            _ = coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: client)
            transferGenerations.removeValue(forKey: stableId)

            if let waitSec {
                floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSec) * 1000
                entry.status = .queued
                entry.errorMessage = "Rate limited (\(waitSec)s)"
                queue[stableId] = entry
                syncActiveItem(from: entry)
                saveQueue()
                pumpQueue()
                return
            }
        } else {
            transferGenerations.removeValue(forKey: stableId)
            if code == 499 {
                entry.status = .queued
                queue[stableId] = entry
                syncActiveItem(from: entry)
                saveQueue()
                pumpQueue()
                return
            }
            if let waitSec = coordinator.recordErrorIfFloodWait(code: code, message: message) {
                floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSec) * 1000
                entry.status = .queued
                entry.errorMessage = "Rate limited (\(waitSec)s)"
                queue[stableId] = entry
                syncActiveItem(from: entry)
                saveQueue()
                pumpQueue()
                return
            }
        }

        if entry.retryCount < maxRetries {
            entry.retryCount += 1
            entry.status = .queued
            entry.errorMessage = nil
            queue[stableId] = entry
            syncActiveItem(from: entry)
            saveQueue()
            let backoffNs = UInt64(entry.retryCount) * 1_000_000_000
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: backoffNs)
                self?.pumpQueue()
            }
        } else {
            entry.status = .failed
            entry.errorMessage = message
            queue[stableId] = entry
            syncActiveItem(from: entry)
            saveQueue()
            pumpQueue()
        }
    }

    private func observeAuthForRecovery() {
        authCancellable = TelegramAuthManager.shared.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                if state.isReady {
                    self?.pumpQueue()
                }
            }
    }

    /// Processes a TDLib `file` object for a specific active attempt (rejecting stale generations).
    func processFileObject(_ file: [String: Any], expectedStableId: String? = nil, expectedGeneration: Int? = nil) {
        guard let fileId = (file["id"] as? NSNumber)?.intValue,
              let local = file["local"] as? [String: Any] else {
            return
        }

        let matchingEntries: [QueuedEntry]
        if let expectedStableId {
            guard let expectedGeneration,
                  transferGenerations[expectedStableId] == expectedGeneration,
                  let entry = queue[expectedStableId],
                  entry.fileId == fileId,
                  entry.status == .downloading else {
                return
            }
            matchingEntries = [entry]
        } else {
            matchingEntries = queue.values.filter { $0.fileId == fileId && $0.status == .downloading }
        }
        guard !matchingEntries.isEmpty else { return }

        let size = max(
            (file["size"] as? NSNumber)?.int64Value ?? 0,
            (file["expected_size"] as? NSNumber)?.int64Value ?? 0
        )
        let downloaded = (local["downloaded_size"] as? NSNumber)?.int64Value ?? 0
        let completed = local["is_downloading_completed"] as? Bool ?? false
        let tdlibPath = local["path"] as? String ?? ""

        for var entry in matchingEntries {
            let gen = expectedGeneration ?? transferGenerations[entry.stableId]
            entry.downloadedBytes = downloaded
            if size > 0 { entry.totalBytes = size }
            queue[entry.stableId] = entry
            syncActiveItem(from: entry)

            if completed, !tdlibPath.isEmpty {
                if let lecture = entry.lecture {
                    finalizeLecture(lecture, expectedSize: entry.totalBytes, expectedGeneration: gen, from: tdlibPath)
                } else if let pdf = entry.pdf {
                    finalizePDF(pdf, expectedSize: entry.totalBytes, expectedGeneration: gen, from: tdlibPath)
                }
            }
        }
    }

    private func finalizeLecture(_ lecture: TelegramLecture, expectedSize: Int64, expectedGeneration: Int?, from sourcePath: String) {
        guard let expectedGeneration,
              transferGenerations[lecture.stableId] == expectedGeneration,
              queue[lecture.stableId]?.status == .downloading else {
            return
        }

        guard verifySourceFile(at: sourcePath, expectedSize: expectedSize) else {
            markFailed(stableId: lecture.stableId, expectedGeneration: expectedGeneration, message: "Downloaded file is incomplete.")
            return
        }

        let ext = (lecture.fileName as NSString).pathExtension
        let safeExt = ext.isEmpty ? "mp4" : ext
        let destURL = offlineDir.appendingPathComponent("lecture_\(lecture.chatId)_\(lecture.topicId)_\(lecture.messageId).\(safeExt)")

        do {
            try atomicCopyVerified(from: sourcePath, to: destURL)
        } catch {
            markFailed(stableId: lecture.stableId, expectedGeneration: expectedGeneration, message: error.localizedDescription)
            return
        }

        let record = DownloadedLecture(
            fileId: lecture.stableId,
            name: lecture.title,
            localPath: destURL.path,
            downloadId: Int64(lecture.fileId),
            downloadedAt: Int64(Date().timeIntervalSince1970 * 1000),
            source: "telegram",
            chatId: lecture.chatId,
            topicId: lecture.topicId,
            messageId: lecture.messageId,
            telegramFileId: lecture.fileId,
            mimeType: lecture.mimeType,
            durationSeconds: lecture.durationSeconds
        )
        let prevLectures = downloadedLectures
        downloadedLectures.removeAll { $0.fileId == lecture.stableId }
        downloadedLectures.insert(record, at: 0)
        guard save() else {
            downloadedLectures = prevLectures
            markFailed(stableId: lecture.stableId, expectedGeneration: expectedGeneration, message: lastPersistenceError ?? "Failed to save offline index.")
            return
        }

        transferGenerations.removeValue(forKey: lecture.stableId)
        inflightHandles.removeValue(forKey: lecture.stableId)
        if let ticket = activeTickets.removeValue(forKey: lecture.stableId) {
            _ = coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: client)
        }
        queue.removeValue(forKey: lecture.stableId)
        activeDownloads.removeValue(forKey: lecture.stableId)
        saveQueue()
        pumpQueue()
    }

    private func finalizePDF(_ pdf: TelegramStudyDocument, expectedSize: Int64, expectedGeneration: Int?, from sourcePath: String) {
        guard let expectedGeneration,
              transferGenerations[pdf.stableId] == expectedGeneration,
              queue[pdf.stableId]?.status == .downloading else {
            return
        }

        guard verifySourceFile(at: sourcePath, expectedSize: expectedSize) else {
            markFailed(stableId: pdf.stableId, expectedGeneration: expectedGeneration, message: "Downloaded PDF is incomplete.")
            return
        }

        let destURL = offlineDir.appendingPathComponent("notes_\(pdf.chatId)_\(pdf.topicId)_\(pdf.messageId).pdf")

        do {
            try atomicCopyVerified(from: sourcePath, to: destURL)
        } catch {
            markFailed(stableId: pdf.stableId, expectedGeneration: expectedGeneration, message: error.localizedDescription)
            return
        }

        let record = DownloadedPDF(
            stableId: pdf.stableId,
            title: pdf.title,
            fileName: pdf.fileName,
            localPath: destURL.path,
            downloadedAt: Int64(Date().timeIntervalSince1970 * 1000),
            subjectName: pdf.subjectName
        )
        let prevPDFs = downloadedPDFs
        downloadedPDFs.removeAll { $0.stableId == pdf.stableId }
        downloadedPDFs.insert(record, at: 0)
        guard save() else {
            downloadedPDFs = prevPDFs
            markFailed(stableId: pdf.stableId, expectedGeneration: expectedGeneration, message: lastPersistenceError ?? "Failed to save offline index.")
            return
        }

        transferGenerations.removeValue(forKey: pdf.stableId)
        inflightHandles.removeValue(forKey: pdf.stableId)
        if let ticket = activeTickets.removeValue(forKey: pdf.stableId) {
            _ = coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: client)
        }
        queue.removeValue(forKey: pdf.stableId)
        activeDownloads.removeValue(forKey: pdf.stableId)
        saveQueue()
        pumpQueue()
    }

    private func atomicCopyVerified(from sourcePath: String, to destURL: URL) throws {
        let fm = FileManager.default
        let tempURL = destURL.deletingLastPathComponent()
            .appendingPathComponent(".\(destURL.lastPathComponent).tmp-\(UUID().uuidString)")
        defer {
            if fm.fileExists(atPath: tempURL.path) {
                try? fm.removeItem(at: tempURL)
            }
        }
        try fm.copyItem(at: URL(fileURLWithPath: sourcePath), to: tempURL)
        let srcSize = fileSize(at: sourcePath)
        let tmpSize = fileSize(at: tempURL.path)
        guard tmpSize > 0, (srcSize == 0 || tmpSize == srcSize) else {
            throw NSError(
                domain: "MedVaultDownload",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "File copy verification failed."]
            )
        }
        if fm.fileExists(atPath: destURL.path) {
            _ = try fm.replaceItemAt(destURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destURL)
        }
    }

    private func verifySourceFile(at path: String, expectedSize: Int64) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let actual = fileSize(at: path)
        guard actual > 0 else { return false }
        if expectedSize > 0 {
            return actual >= expectedSize
        }
        return true
    }

    private func fileSize(at path: String) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func markFailed(stableId: String, expectedGeneration: Int?, message: String) {
        if let expectedGeneration, transferGenerations[stableId] != expectedGeneration { return }
        guard var entry = queue[stableId] else { return }
        transferGenerations.removeValue(forKey: stableId)
        if let ticket = activeTickets.removeValue(forKey: stableId) {
            _ = coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: client)
        }
        entry.status = .failed
        entry.errorMessage = message
        queue[stableId] = entry
        syncActiveItem(from: entry)
        saveQueue()
        pumpQueue()
    }

    private func syncActiveItem(from entry: QueuedEntry) {
        let title = entry.lecture?.displayTitle ?? entry.pdf?.title ?? "Download"
        let progress: Double = entry.totalBytes > 0
            ? min(max(Double(entry.downloadedBytes) / Double(entry.totalBytes), 0), 1)
            : 0
        activeDownloads[entry.stableId] = ActiveDownloadItem(
            stableId: entry.stableId,
            fileId: entry.fileId,
            title: title,
            isPDF: entry.isPDF,
            progress: progress,
            downloadedBytes: entry.downloadedBytes,
            totalBytes: entry.totalBytes,
            status: entry.status,
            errorMessage: entry.errorMessage
        )
    }

    // MARK: - Persistence & Relaunch Recovery

    private func load() {
        guard FileManager.default.fileExists(atPath: metadataURL.path) else { return }
        do {
            let data = try Data(contentsOf: metadataURL)
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            downloadedLectures = snapshot.lectures.filter {
                FileManager.default.fileExists(atPath: $0.localPath) && fileSize(at: $0.localPath) > 0
            }
            downloadedPDFs = snapshot.pdfs.filter {
                FileManager.default.fileExists(atPath: $0.localPath) && fileSize(at: $0.localPath) > 0
            }
        } catch {
            lastPersistenceError = "Failed to load offline index: \(error.localizedDescription)"
        }
    }

    @discardableResult
    private func save() -> Bool {
        let snapshot = Snapshot(lectures: downloadedLectures, pdfs: downloadedPDFs)
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: metadataURL, options: .atomic)
            lastPersistenceError = nil
            return true
        } catch {
            lastPersistenceError = "Failed to save offline index: \(error.localizedDescription)"
            return false
        }
    }

    private func loadQueueAndRecover() {
        guard FileManager.default.fileExists(atPath: queueURL.path) else { return }
        do {
            let data = try Data(contentsOf: queueURL)
            let saved = try JSONDecoder().decode([String: QueuedEntry].self, from: data)
            for (key, var entry) in saved {
                // Re-queue any in-flight downloads from previous session.
                if entry.status == .downloading {
                    entry.status = .queued
                }
                queue[key] = entry
                syncActiveItem(from: entry)
            }
        } catch {
            lastPersistenceError = "Failed to recover download queue: \(error.localizedDescription)"
        }
    }

    private func saveQueue() {
        do {
            let data = try JSONEncoder().encode(queue)
            try data.write(to: queueURL, options: .atomic)
            lastPersistenceError = nil
        } catch {
            lastPersistenceError = "Failed to save download queue: \(error.localizedDescription)"
        }
    }
}

private extension FileManager {
    func removeItemIfExists(at url: URL) throws {
        if fileExists(atPath: url.path) {
            try removeItem(at: url)
        }
    }
}
