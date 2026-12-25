import Foundation
import OSLog

@MainActor
final class WatchHistoryStore: ObservableObject {
    static let shared = WatchHistoryStore()
    private static let logger = Logger(subsystem: "com.medvault.app", category: "watch-history")

    @Published private(set) var records: [String: WatchRecord] = [:]
    @Published private(set) var lastPersistenceError: String?

    private let fileURL: URL
    private var loadFailed = false

    private init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("watch_history.json")
        load()
    }

    func record(for fileId: String) -> WatchRecord? {
        records[fileId]
    }

    func recentRecords(limit: Int = 10) -> [WatchRecord] {
        records.values
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(limit)
            .map { $0 }
    }

    func updateProgress(fileId: String, name: String, positionMs: Int64, durationMs: Int64) {
        guard durationMs > 0 else { return }
        let completed = Double(positionMs) / Double(durationMs) >= 0.90
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        records[fileId] = WatchRecord(
            fileId: fileId,
            name: name,
            positionMs: positionMs,
            durationMs: durationMs,
            updatedAt: nowMs,
            completed: completed,
            accountId: records[fileId]?.accountId ?? "telegram-local"
        )
        save()
    }

    func markCompleted(fileId: String, name: String, completed: Bool) {
        let existing = records[fileId]
        let dur = max(existing?.durationMs ?? 1, 1)
        let pos = completed ? dur : (existing?.positionMs ?? 0)
        records[fileId] = WatchRecord(
            fileId: fileId,
            name: name,
            positionMs: pos,
            durationMs: dur,
            updatedAt: Int64(Date().timeIntervalSince1970 * 1000),
            completed: completed,
            accountId: existing?.accountId ?? "telegram-local"
        )
        save()
    }

    func replaceAll(_ newRecords: [String: WatchRecord]) {
        records = newRecords
        loadFailed = false
        save()
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            records = try JSONDecoder().decode([String: WatchRecord].self, from: data)
            loadFailed = false
            lastPersistenceError = nil
        } catch {
            loadFailed = true
            preserveCorruptCopy(of: fileURL)
            lastPersistenceError = "Failed to load watch history: \(error.localizedDescription)"
            Self.logger.error("Watch history load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func save() {
        guard !loadFailed else {
            Self.logger.warning("Skipping watch history write after corrupt load to preserve backup")
            return
        }
        do {
            let data = try JSONEncoder().encode(records)
            try data.write(to: fileURL, options: .atomic)
            lastPersistenceError = nil
        } catch {
            lastPersistenceError = "Failed to save watch history: \(error.localizedDescription)"
            Self.logger.error("Watch history save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func preserveCorruptCopy(of url: URL) {
        let stamp = Int64(Date().timeIntervalSince1970)
        let backupURL = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        try? FileManager.default.copyItem(at: url, to: backupURL)
    }
}
