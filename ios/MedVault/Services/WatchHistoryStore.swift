import Foundation

@MainActor
final class WatchHistoryStore: ObservableObject {
    static let shared = WatchHistoryStore()

    @Published private(set) var records: [String: WatchRecord] = [:]

    private let fileURL: URL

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
            completed: completed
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
            completed: completed
        )
        save()
    }

    func replaceAll(_ newRecords: [String: WatchRecord]) {
        records = newRecords
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: WatchRecord].self, from: data) else {
            return
        }
        records = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
