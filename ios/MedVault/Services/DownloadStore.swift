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
    enum Status: String {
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
    var status: Status = .downloading
    var errorMessage: String?
}

@MainActor
final class DownloadStore: ObservableObject {
    static let shared = DownloadStore()

    @Published private(set) var downloadedLectures: [DownloadedLecture] = []
    @Published private(set) var downloadedPDFs: [DownloadedPDF] = []
    @Published private(set) var activeDownloads: [String: ActiveDownloadItem] = [:]

    private struct Snapshot: Codable {
        var lectures: [DownloadedLecture]
        var pdfs: [DownloadedPDF]
    }

    private let metadataURL: URL
    private let offlineDir: URL
    private var updateObserverToken: UUID?

    private init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        self.offlineDir = dir.appendingPathComponent("OfflineMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: offlineDir, withIntermediateDirectories: true)
        self.metadataURL = dir.appendingPathComponent("downloads.json")

        load()
        startObservingTDLibUpdates()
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
              activeDownloads[lecture.stableId] == nil else { return }

        activeDownloads[lecture.stableId] = ActiveDownloadItem(
            stableId: lecture.stableId,
            fileId: lecture.fileId,
            title: lecture.displayTitle,
            isPDF: false,
            progress: 0,
            downloadedBytes: 0,
            totalBytes: lecture.fileSizeBytes
        )

        pendingLectureMeta[lecture.fileId] = lecture
        requestTDLibDownload(fileId: lecture.fileId, priority: 12)
    }

    func downloadPDF(_ doc: TelegramStudyDocument) {
        guard localPDFPath(for: doc.stableId) == nil,
              activeDownloads[doc.stableId] == nil else { return }

        activeDownloads[doc.stableId] = ActiveDownloadItem(
            stableId: doc.stableId,
            fileId: doc.fileId,
            title: doc.title,
            isPDF: true,
            progress: 0,
            downloadedBytes: 0,
            totalBytes: doc.fileSizeBytes
        )

        pendingPDFMeta[doc.fileId] = doc
        requestTDLibDownload(fileId: doc.fileId, priority: 22)
    }

    func pauseDownload(stableId: String) {
        guard var item = activeDownloads[stableId] else { return }
        item.status = .paused
        activeDownloads[stableId] = item
        TelegramAuthManager.shared.sendRequest([
            "@type": "cancelDownloadFile",
            "file_id": item.fileId,
            "only_if_pending": false
        ]) { _ in }
    }

    func resumeDownload(stableId: String) {
        guard var item = activeDownloads[stableId] else { return }
        item.status = .downloading
        item.errorMessage = nil
        activeDownloads[stableId] = item
        requestTDLibDownload(fileId: item.fileId, priority: item.isPDF ? 22 : 12)
    }

    func cancelDownload(stableId: String) {
        guard let item = activeDownloads.removeValue(forKey: stableId) else { return }
        pendingLectureMeta.removeValue(forKey: item.fileId)
        pendingPDFMeta.removeValue(forKey: item.fileId)

        TelegramAuthManager.shared.sendRequest([
            "@type": "cancelDownloadFile",
            "file_id": item.fileId,
            "only_if_pending": false
        ]) { _ in }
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

    // MARK: - TDLib Integration

    private var pendingLectureMeta: [Int: TelegramLecture] = [:]
    private var pendingPDFMeta: [Int: TelegramStudyDocument] = [:]

    private func requestTDLibDownload(fileId: Int, priority: Int) {
        TelegramAuthManager.shared.sendRequest([
            "@type": "downloadFile",
            "file_id": fileId,
            "priority": priority,
            "offset": 0,
            "limit": 0,
            "synchronous": false
        ]) { [weak self] response in
            Task { @MainActor in
                self?.processFileObject(response)
            }
        }
    }

    private func startObservingTDLibUpdates() {
        updateObserverToken = TelegramAuthManager.shared.addUpdateObserver { [weak self] update in
            guard (update["@type"] as? String) == "updateFile",
                  let file = update["file"] as? [String: Any] else {
                return
            }
            Task { @MainActor in
                self?.processFileObject(file)
            }
        }
    }

    private func processFileObject(_ file: [String: Any]) {
        guard let fileId = (file["id"] as? NSNumber)?.intValue,
              let local = file["local"] as? [String: Any] else {
            return
        }

        let size = max(
            (file["size"] as? NSNumber)?.int64Value ?? 0,
            (file["expected_size"] as? NSNumber)?.int64Value ?? 0
        )
        let downloaded = (local["downloaded_size"] as? NSNumber)?.int64Value ?? 0
        let completed = local["is_downloading_completed"] as? Bool ?? false
        let tdlibPath = local["path"] as? String ?? ""

        if let lecture = pendingLectureMeta[fileId] {
            updateActiveItem(stableId: lecture.stableId, downloaded: downloaded, total: size)
            if completed, !tdlibPath.isEmpty, FileManager.default.fileExists(atPath: tdlibPath) {
                finalizeLecture(lecture, from: tdlibPath)
            }
        } else if let pdf = pendingPDFMeta[fileId] {
            updateActiveItem(stableId: pdf.stableId, downloaded: downloaded, total: size)
            if completed, !tdlibPath.isEmpty, FileManager.default.fileExists(atPath: tdlibPath) {
                finalizePDF(pdf, from: tdlibPath)
            }
        }
    }

    private func updateActiveItem(stableId: String, downloaded: Int64, total: Int64) {
        guard var item = activeDownloads[stableId] else { return }
        item.downloadedBytes = downloaded
        if total > 0 {
            item.totalBytes = total
            item.progress = min(max(Double(downloaded) / Double(total), 0), 1)
        }
        activeDownloads[stableId] = item
    }

    private func finalizeLecture(_ lecture: TelegramLecture, from sourcePath: String) {
        pendingLectureMeta.removeValue(forKey: lecture.fileId)
        activeDownloads.removeValue(forKey: lecture.stableId)

        let ext = (lecture.fileName as NSString).pathExtension
        let safeExt = ext.isEmpty ? "mp4" : ext
        let destURL = offlineDir.appendingPathComponent("lecture_\(lecture.chatId)_\(lecture.topicId)_\(lecture.messageId).\(safeExt)")
        try? FileManager.default.removeItem(at: destURL)
        try? FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: destURL)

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
    }

    private func finalizePDF(_ pdf: TelegramStudyDocument, from sourcePath: String) {
        pendingPDFMeta.removeValue(forKey: pdf.fileId)
        activeDownloads.removeValue(forKey: pdf.stableId)

        let destURL = offlineDir.appendingPathComponent("notes_\(pdf.chatId)_\(pdf.topicId)_\(pdf.messageId).pdf")
        try? FileManager.default.removeItem(at: destURL)
        try? FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: destURL)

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
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return
        }
        downloadedLectures = snapshot.lectures.filter { FileManager.default.fileExists(atPath: $0.localPath) }
        downloadedPDFs = snapshot.pdfs.filter { FileManager.default.fileExists(atPath: $0.localPath) }
    }

    private func save() {
        let snapshot = Snapshot(lectures: downloadedLectures, pdfs: downloadedPDFs)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }
}
