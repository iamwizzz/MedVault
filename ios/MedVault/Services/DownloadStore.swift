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
    private var queue: [String: QueuedEntry] = [:]
    private var transferGenerations: [String: Int] = [:]
    private var nextGeneration: Int = 1
    private var inflightHandles: [String: TDLibRequestHandle] = [:]
    private var updateObserverToken: UUID?
    private var authCancellable: AnyCancellable?
    private var floodWaitUntilMs: Int64 = 0

    convenience init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        self.init(baseDirectory: dir, client: TelegramAuthManager.shared, observeUpdates: true)
    }

    init(baseDirectory: URL, client: TDLibClientProtocol, observeUpdates: Bool = false) {
        self.client = client
        self.offlineDir = baseDirectory.appendingPathComponent("OfflineMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: offlineDir, withIntermediateDirectories: true)
        self.metadataURL = baseDirectory.appendingPathComponent("downloads.json")
        self.queueURL = baseDirectory.appendingPathComponent("download_queue.json")

        load()
        loadQueueAndRecover()
        if observeUpdates {
            startObservingTDLibUpdates()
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
        inflightHandles.removeValue(forKey: stableId)?.cancel()
        syncActiveItem(from: entry)
        saveQueue()

        _ = client.sendRequest([
            "@type": "cancelDownloadFile",
            "file_id": entry.fileId,
            "only_if_pending": false
        ], timeoutSeconds: 10) { _ in }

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
        guard let entry = queue.removeValue(forKey: stableId) else { return }
        inflightHandles.removeValue(forKey: stableId)?.cancel()
        activeDownloads.removeValue(forKey: stableId)
        saveQueue()

        if !queue.values.contains(where: { $0.fileId == entry.fileId }) {
            _ = client.sendRequest([
                "@type": "cancelDownloadFile",
                "file_id": entry.fileId,
                "only_if_pending": false
            ], timeoutSeconds: 10) { _ in }
        }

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

    private func pumpQueue() {
        guard TelegramAuthManager.shared.state.isReady else { return }

        if TelegramTdLibGuard.shared.isFloodWaiting() {
            let delaySec = Double(max(TelegramTdLibGuard.shared.remainingWaitSeconds(), 1)) + 0.2
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(min(delaySec, 30.0) * 1_000_000_000))
                self?.pumpQueue()
            }
            return
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if floodWaitUntilMs > nowMs {
            let delaySec = min(Double(floodWaitUntilMs - nowMs) / 1000.0 + 0.2, 30.0)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
                self?.pumpQueue()
            }
            return
        }

        let activeCount = queue.values.filter { $0.status == .downloading }.count
        guard activeCount < maxConcurrentDownloads else { return }

        let slots = maxConcurrentDownloads - activeCount
        let candidates = queue.values.filter { $0.status == .queued }.prefix(slots)

        for var entry in candidates {
            entry.status = .downloading
            queue[entry.stableId] = entry
            syncActiveItem(from: entry)
            saveQueue()
            requestTDLibDownload(for: entry)
        }
    }

    private func requestTDLibDownload(for entry: QueuedEntry) {
        let generation = nextGeneration
        nextGeneration += 1
        transferGenerations[entry.stableId] = generation

        let priority = entry.isPDF ? TelegramTdLibGuard.priorityPDF : TelegramTdLibGuard.priorityDownload
        let handle = client.sendRequest([
            "@type": "downloadFile",
            "file_id": entry.fileId,
            "priority": priority,
            "offset": 0,
            "limit": 0,
            "synchronous": false
        ], timeoutSeconds: 30) { [weak self] response in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.transferGenerations[entry.stableId] == generation else { return }
                self.inflightHandles.removeValue(forKey: entry.stableId)
                guard self.queue[entry.stableId]?.status == .downloading else { return }
                if (response["@type"] as? String) == "error" {
                    let code = (response["code"] as? NSNumber)?.intValue ?? -1
                    let msg = response["message"] as? String ?? "Download failed."
                    self.handleDownloadError(stableId: entry.stableId, code: code, message: msg)
                } else {
                    TelegramTdLibGuard.shared.recordSuccess()
                    self.processFileObject(response)
                }
            }
        }
        if let handle {
            inflightHandles[entry.stableId] = handle
        }
    }

    private func handleDownloadError(stableId: String, code: Int, message: String) {
        guard var entry = queue[stableId], entry.status == .downloading else { return }
        if code == 499 { return } // Explicitly cancelled.

        if let waitSec = TelegramTdLibGuard.shared.recordErrorIfFloodWait(code: code, message: message) {
            floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSec) * 1000
            entry.status = .queued
            entry.errorMessage = "Rate limited (\(waitSec)s)"
            queue[stableId] = entry
            syncActiveItem(from: entry)
            saveQueue()
            pumpQueue()
            return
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

    private func startObservingTDLibUpdates() {
        updateObserverToken = TelegramAuthManager.shared.addUpdateObserver { [weak self] update in
            guard (update["@type"] as? String) == "updateFile",
                  let file = update["file"] as? [String: Any] else {
                return
            }
            Task { @MainActor [weak self] in
                self?.processFileObject(file)
            }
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

    func processFileObject(_ file: [String: Any]) {
        guard let fileId = (file["id"] as? NSNumber)?.intValue,
              let local = file["local"] as? [String: Any] else {
            return
        }

        let matchingEntries = queue.values.filter { $0.fileId == fileId && $0.status == .downloading }
        guard !matchingEntries.isEmpty else { return }

        let size = max(
            (file["size"] as? NSNumber)?.int64Value ?? 0,
            (file["expected_size"] as? NSNumber)?.int64Value ?? 0
        )
        let downloaded = (local["downloaded_size"] as? NSNumber)?.int64Value ?? 0
        let completed = local["is_downloading_completed"] as? Bool ?? false
        let tdlibPath = local["path"] as? String ?? ""

        for var entry in matchingEntries {
            entry.downloadedBytes = downloaded
            if size > 0 { entry.totalBytes = size }
            queue[entry.stableId] = entry
            syncActiveItem(from: entry)

            if completed, !tdlibPath.isEmpty {
                if let lecture = entry.lecture {
                    finalizeLecture(lecture, expectedSize: entry.totalBytes, from: tdlibPath)
                } else if let pdf = entry.pdf {
                    finalizePDF(pdf, expectedSize: entry.totalBytes, from: tdlibPath)
                }
            }
        }
    }

    private func finalizeLecture(_ lecture: TelegramLecture, expectedSize: Int64, from sourcePath: String) {
        guard verifySourceFile(at: sourcePath, expectedSize: expectedSize) else {
            markFailed(stableId: lecture.stableId, message: "Downloaded file is incomplete.")
            return
        }

        let ext = (lecture.fileName as NSString).pathExtension
        let safeExt = ext.isEmpty ? "mp4" : ext
        let destURL = offlineDir.appendingPathComponent("lecture_\(lecture.chatId)_\(lecture.topicId)_\(lecture.messageId).\(safeExt)")

        do {
            try FileManager.default.removeItemIfExists(at: destURL)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: destURL)
            let srcSize = fileSize(at: sourcePath)
            let dstSize = fileSize(at: destURL.path)
            guard dstSize > 0, (srcSize == 0 || dstSize == srcSize) else {
                try? FileManager.default.removeItem(at: destURL)
                markFailed(stableId: lecture.stableId, message: "File copy verification failed.")
                return
            }
        } catch {
            markFailed(stableId: lecture.stableId, message: error.localizedDescription)
            return
        }

        queue.removeValue(forKey: lecture.stableId)
        activeDownloads.removeValue(forKey: lecture.stableId)
        saveQueue()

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
        downloadedLectures.removeAll { $0.fileId == lecture.stableId }
        downloadedLectures.insert(record, at: 0)
        save()
        pumpQueue()
    }

    private func finalizePDF(_ pdf: TelegramStudyDocument, expectedSize: Int64, from sourcePath: String) {
        guard verifySourceFile(at: sourcePath, expectedSize: expectedSize) else {
            markFailed(stableId: pdf.stableId, message: "Downloaded PDF is incomplete.")
            return
        }

        let destURL = offlineDir.appendingPathComponent("notes_\(pdf.chatId)_\(pdf.topicId)_\(pdf.messageId).pdf")

        do {
            try FileManager.default.removeItemIfExists(at: destURL)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: destURL)
            let srcSize = fileSize(at: sourcePath)
            let dstSize = fileSize(at: destURL.path)
            guard dstSize > 0, (srcSize == 0 || dstSize == srcSize) else {
                try? FileManager.default.removeItem(at: destURL)
                markFailed(stableId: pdf.stableId, message: "PDF copy verification failed.")
                return
            }
        } catch {
            markFailed(stableId: pdf.stableId, message: error.localizedDescription)
            return
        }

        queue.removeValue(forKey: pdf.stableId)
        activeDownloads.removeValue(forKey: pdf.stableId)
        saveQueue()

        let record = DownloadedPDF(
            stableId: pdf.stableId,
            title: pdf.title,
            fileName: pdf.fileName,
            localPath: destURL.path,
            downloadedAt: Int64(Date().timeIntervalSince1970 * 1000),
            subjectName: pdf.subjectName
        )
        downloadedPDFs.removeAll { $0.stableId == pdf.stableId }
        downloadedPDFs.insert(record, at: 0)
        save()
        pumpQueue()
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

    private func markFailed(stableId: String, message: String) {
        guard var entry = queue[stableId] else { return }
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
            downloadedLectures = snapshot.lectures.filter { FileManager.default.fileExists(atPath: $0.localPath) }
            downloadedPDFs = snapshot.pdfs.filter { FileManager.default.fileExists(atPath: $0.localPath) }
        } catch {
            lastPersistenceError = "Failed to load offline index: \(error.localizedDescription)"
        }
    }

    private func save() {
        let snapshot = Snapshot(lectures: downloadedLectures, pdfs: downloadedPDFs)
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: metadataURL, options: .atomic)
            lastPersistenceError = nil
        } catch {
            lastPersistenceError = "Failed to save offline index: \(error.localizedDescription)"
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
