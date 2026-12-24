import Foundation

@MainActor
final class MedVaultBackupManager {
    static let shared = MedVaultBackupManager()
    private init() {}

    struct BackupEnvelope: Codable {
        let schemaVersion: Int
        let exportedAt: Int64
        let planner: PlannerSection
        let timestamps: [String: [LectureTimestamp]]
        let bookmarks: [MedVaultBookmark]
        let pdfReader: PdfReaderSection
        let watchHistory: [String: WatchRecord]
        let qbank: QBankSection
        let preferences: PreferencesSection
    }

    struct PlannerSection: Codable {
        let subjects: [PlannerSubject]
        let topics: [PlannerTopic]
        let tasks: [PlannerTaskItem]
        let sessions: [PlannerSession]
        let exams: [PlannerExam]
    }

    struct PdfReaderSection: Codable {
        let darkTint: Bool
        let lastPages: [String: Int]
        let bookmarks: [PdfPageBookmark]
    }

    struct QBankSection: Codable {
        let streak: Int
        let lastDailyDate: String
        let totalAttempted: Int
        let totalCorrect: Int
        let mistakes: [String]
        let bookmarks: [String]
        let history: String
    }

    struct PreferencesSection: Codable {
        let activeEdition: String
        let playbackSpeed: Float
        let autoPlayNext: Bool
        let displayName: String
        let reminderSession: Bool
        let reminderTask: Bool
        let reminderTaskAdvance: Bool
        let reminderExam: Bool
    }

    func exportBackupData() throws -> Data {
        let planner = PlannerDatabase.shared
        let bookmarksStore = BookmarksStore.shared
        let settings = AppSettingsStore.shared
        let watchStore = WatchHistoryStore.shared
        let qbankDict = QBankStore.shared.exportBackupDict()

        let envelope = BackupEnvelope(
            schemaVersion: 1,
            exportedAt: Int64(Date().timeIntervalSince1970 * 1000),
            planner: PlannerSection(
                subjects: planner.subjects,
                topics: planner.topics,
                tasks: planner.tasks,
                sessions: planner.sessions,
                exams: planner.exams
            ),
            timestamps: bookmarksStore.timestampsByLecture,
            bookmarks: bookmarksStore.bookmarks,
            pdfReader: PdfReaderSection(
                darkTint: settings.pdfDarkTint,
                lastPages: settings.allLastPdfPages(),
                bookmarks: settings.pdfPageBookmarks
            ),
            watchHistory: watchStore.records,
            qbank: QBankSection(
                streak: (qbankDict["streak"] as? NSNumber)?.intValue ?? 0,
                lastDailyDate: qbankDict["lastDailyDate"] as? String ?? "",
                totalAttempted: (qbankDict["totalAttempted"] as? NSNumber)?.intValue ?? 0,
                totalCorrect: (qbankDict["totalCorrect"] as? NSNumber)?.intValue ?? 0,
                mistakes: qbankDict["mistakes"] as? [String] ?? [],
                bookmarks: qbankDict["bookmarks"] as? [String] ?? [],
                history: qbankDict["history"] as? String ?? "[]"
            ),
            preferences: PreferencesSection(
                activeEdition: settings.activeEdition.rawValue,
                playbackSpeed: settings.playbackSpeed,
                autoPlayNext: settings.autoPlayNext,
                displayName: settings.displayName,
                reminderSession: planner.reminderSettings.sessionEnabled,
                reminderTask: planner.reminderSettings.taskEnabled,
                reminderTaskAdvance: planner.reminderSettings.taskAdvanceEnabled,
                reminderExam: planner.reminderSettings.examEnabled
            )
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    /// Validates and parses the entire backup before mutating any local store (no partial restores).
    func importBackupData(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "MedVaultBackup", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid backup JSON."])
        }
        let schemaVersion = (root["schemaVersion"] as? NSNumber)?.intValue ?? 0
        guard schemaVersion == 1 else {
            throw NSError(domain: "MedVaultBackup", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported backup schema version."])
        }

        // 1. Parse Planner (supports both iOS Int64 IDs and Android String UUIDs).
        var parsedPlanner: PlannerSection?
        if let plannerDict = root["planner"] as? [String: Any] {
            parsedPlanner = parsePlannerSection(plannerDict)
        }

        // 2. Parse Bookmarks (supports both iOS array and Android JSON object of JSON strings/dicts).
        let parsedBookmarks = parseBookmarks(root["bookmarks"])

        // 3. Parse Timestamps.
        let parsedTimestamps = parseTimestamps(root["timestamps"])

        // 4. Parse PDF Reader.
        let parsedPdfReader = parsePdfReader(root["pdfReader"])

        // 5. Parse Watch History (supports both iOS {id: WatchRecord} and Android {id: jsonString}).
        let parsedWatchHistory = parseWatchHistory(root["watchHistory"])

        // 6. Parse QBank & Preferences.
        let parsedQBank = root["qbank"] as? [String: Any]
        let parsedPrefs = root["preferences"] as? [String: Any]

        // All parsing succeeded — apply atomically to stores.
        let planner = PlannerDatabase.shared
        if let p = parsedPlanner {
            planner.replaceAll(
                subjects: p.subjects,
                topics: p.topics,
                tasks: p.tasks,
                sessions: p.sessions,
                exams: p.exams
            )
        }

        if let prefs = parsedPrefs {
            planner.reminderSettings = PlannerReminderSettings(
                sessionEnabled: (prefs["reminderSession"] as? Bool) ?? true,
                taskEnabled: (prefs["reminderTask"] as? Bool) ?? true,
                taskAdvanceEnabled: (prefs["reminderTaskAdvance"] as? Bool) ?? false,
                examEnabled: (prefs["reminderExam"] as? Bool) ?? true
            )
            let settings = AppSettingsStore.shared
            if let edRaw = prefs["activeEdition"] as? String, let ed = MedVaultEdition(rawValue: edRaw) {
                settings.activeEdition = ed
            }
            if let speed = (prefs["playbackSpeed"] as? NSNumber)?.floatValue, speed > 0 {
                settings.playbackSpeed = speed
            }
            if let autoPlay = prefs["autoPlayNext"] as? Bool {
                settings.autoPlayNext = autoPlay
            }
            if let name = prefs["displayName"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty {
                settings.displayName = name
                settings.hasCompletedOnboarding = true
            }
        }

        if let bm = parsedBookmarks, let ts = parsedTimestamps {
            BookmarksStore.shared.replaceAll(bookmarks: bm, timestamps: ts)
        } else if let bm = parsedBookmarks {
            BookmarksStore.shared.replaceAll(bookmarks: bm, timestamps: BookmarksStore.shared.timestampsByLecture)
        } else if let ts = parsedTimestamps {
            BookmarksStore.shared.replaceAll(bookmarks: BookmarksStore.shared.bookmarks, timestamps: ts)
        }

        if let pdf = parsedPdfReader {
            AppSettingsStore.shared.replacePdfReaderState(
                darkTint: pdf.darkTint,
                lastPages: pdf.lastPages,
                bookmarks: pdf.bookmarks
            )
        }

        if let wh = parsedWatchHistory {
            WatchHistoryStore.shared.replaceAll(wh)
        }

        if let qb = parsedQBank {
            QBankStore.shared.restoreFromBackupDict(qb)
        }
    }

    // MARK: - Cross-Platform Parsers (Android + iOS)

    private func parseBookmarks(_ raw: Any?) -> [MedVaultBookmark]? {
        guard let raw else { return nil }
        if let array = raw as? [[String: Any]],
           let data = try? JSONSerialization.data(withJSONObject: array),
           let decoded = try? JSONDecoder().decode([MedVaultBookmark].self, from: data) {
            return decoded
        }

        if let dict = raw as? [String: Any] {
            var list: [MedVaultBookmark] = []
            for (key, value) in dict {
                let obj: [String: Any]?
                if let str = value as? String,
                   let data = str.data(using: .utf8),
                   let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    obj = parsed
                } else {
                    obj = value as? [String: Any]
                }
                guard let obj else { continue }
                let bm = MedVaultBookmark(
                    key: (obj["key"] as? String) ?? key,
                    type: obj["type"] as? String ?? "video",
                    title: obj["title"] as? String ?? "Bookmark",
                    edition: obj["edition"] as? String ?? "M",
                    chatId: (obj["chatId"] as? NSNumber)?.int64Value ?? 0,
                    topicId: (obj["topicId"] as? NSNumber)?.intValue ?? 0,
                    messageId: (obj["messageId"] as? NSNumber)?.int64Value ?? 0,
                    page: (obj["page"] as? NSNumber)?.intValue
                )
                list.append(bm)
            }
            return list
        }
        return nil
    }

    private func parseWatchHistory(_ raw: Any?) -> [String: WatchRecord]? {
        guard let dict = raw as? [String: Any] else { return nil }
        var result: [String: WatchRecord] = [:]
        for (key, value) in dict {
            let obj: [String: Any]?
            if let str = value as? String,
               let data = str.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                obj = parsed
            } else {
                obj = value as? [String: Any]
            }
            guard let obj else { continue }
            result[key] = WatchRecord(
                fileId: (obj["fileId"] as? String) ?? key,
                name: obj["name"] as? String ?? "Lecture",
                positionMs: (obj["positionMs"] as? NSNumber)?.int64Value ?? 0,
                durationMs: (obj["durationMs"] as? NSNumber)?.int64Value ?? 0,
                updatedAt: (obj["updatedAt"] as? NSNumber)?.int64Value ?? 0,
                completed: obj["completed"] as? Bool ?? false,
                accountId: obj["accountId"] as? String ?? "telegram-local"
            )
        }
        return result
    }

    private func parseTimestamps(_ raw: Any?) -> [String: [LectureTimestamp]]? {
        guard let dict = raw as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let decoded = try? JSONDecoder().decode([String: [LectureTimestamp]].self, from: data) else {
            return nil
        }
        return decoded
    }

    private func parsePdfReader(_ raw: Any?) -> PdfReaderSection? {
        guard let dict = raw as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: dict) else {
            return nil
        }
        return try? JSONDecoder().decode(PdfReaderSection.self, from: data)
    }

    private func parsePlannerSection(_ dict: [String: Any]) -> PlannerSection {
        var nextAllocatedId: Int64 = 1
        var stringIdMap: [String: Int64] = [:]

        func resolveId(_ raw: Any?) -> Int64? {
            if let num = raw as? NSNumber { return num.int64Value }
            if let str = raw as? String, !str.isEmpty, str != "null" {
                if let intVal = Int64(str) { return intVal }
                if let mapped = stringIdMap[str] { return mapped }
                let allocated = nextAllocatedId
                nextAllocatedId += 1
                stringIdMap[str] = allocated
                return allocated
            }
            return nil
        }

        let subjects = (dict["subjects"] as? [[String: Any]] ?? []).compactMap { o -> PlannerSubject? in
            guard let id = resolveId(o["id"]), let name = o["name"] as? String else { return nil }
            return PlannerSubject(
                id: id,
                name: name,
                shortName: o["shortName"] as? String ?? "",
                colorArgb: (o["colorArgb"] as? NSNumber)?.int64Value ?? 0xFF0A84FF,
                icon: o["icon"] as? String ?? "book.fill",
                sortOrder: (o["sortOrder"] as? NSNumber)?.intValue ?? 0,
                isArchived: o["isArchived"] as? Bool ?? false,
                createdAt: (o["createdAt"] as? NSNumber)?.int64Value ?? 0
            )
        }

        let topics = (dict["topics"] as? [[String: Any]] ?? []).compactMap { o -> PlannerTopic? in
            guard let id = resolveId(o["id"]),
                  let subjectId = resolveId(o["subjectId"]),
                  let name = o["name"] as? String else { return nil }
            return PlannerTopic(
                id: id,
                subjectId: subjectId,
                name: name,
                parentTopicId: resolveId(o["parentTopicId"]),
                sortOrder: (o["sortOrder"] as? NSNumber)?.intValue ?? 0,
                isArchived: o["isArchived"] as? Bool ?? false,
                createdAt: (o["createdAt"] as? NSNumber)?.int64Value ?? 0
            )
        }

        let tasks = (dict["tasks"] as? [[String: Any]] ?? []).compactMap { o -> PlannerTaskItem? in
            guard let id = resolveId(o["id"]), let title = o["title"] as? String else { return nil }
            let statusRaw = o["status"] as? String ?? "PENDING"
            return PlannerTaskItem(
                id: id,
                title: title,
                subjectName: o["subjectName"] as? String ?? "",
                dueDate: o["dueDate"] as? String,
                status: PlannerTaskStatus(rawValue: statusRaw) ?? .pending,
                type: o["type"] as? String ?? "Study",
                priority: o["priority"] as? String ?? "Normal",
                durationMinutes: (o["durationMinutes"] as? NSNumber)?.intValue ?? 30,
                notes: o["notes"] as? String ?? "",
                subjectId: resolveId(o["subjectId"]),
                topicId: resolveId(o["topicId"]),
                createdAt: (o["createdAt"] as? NSNumber)?.int64Value ?? 0,
                completedAt: (o["completedAt"] as? NSNumber)?.int64Value
            )
        }

        let sessions = (dict["sessions"] as? [[String: Any]] ?? []).compactMap { o -> PlannerSession? in
            guard let id = resolveId(o["id"]), let title = o["title"] as? String else { return nil }
            let statusRaw = o["status"] as? String ?? "PLANNED"
            return PlannerSession(
                id: id,
                title: title,
                taskId: resolveId(o["taskId"]),
                subjectId: resolveId(o["subjectId"]),
                topicId: resolveId(o["topicId"]),
                startAt: (o["startAt"] as? NSNumber)?.int64Value ?? 0,
                endAt: (o["endAt"] as? NSNumber)?.int64Value ?? 0,
                status: PlannerSessionStatus(rawValue: statusRaw) ?? .planned,
                actualDurationMinutes: (o["actualDurationMinutes"] as? NSNumber)?.intValue,
                notes: o["notes"] as? String ?? "",
                createdAt: (o["createdAt"] as? NSNumber)?.int64Value ?? 0
            )
        }

        let exams = (dict["exams"] as? [[String: Any]] ?? []).compactMap { o -> PlannerExam? in
            guard let id = resolveId(o["id"]), let name = o["name"] as? String else { return nil }
            let examDateStr: String
            if let s = o["examDate"] as? String {
                examDateStr = s
            } else if let ms = (o["examDate"] as? NSNumber)?.int64Value {
                examDateStr = PlannerDatabase.dateKey(for: Date(timeIntervalSince1970: Double(ms) / 1000.0))
            } else {
                examDateStr = PlannerDatabase.dateKey(for: Date())
            }
            let subjectIds = (o["subjectIds"] as? [Any] ?? []).compactMap { resolveId($0) }
            return PlannerExam(
                id: id,
                name: name,
                type: o["type"] as? String ?? "University",
                examDate: examDateStr,
                notes: o["notes"] as? String ?? "",
                subjectIds: subjectIds,
                createdAt: (o["createdAt"] as? NSNumber)?.int64Value ?? 0
            )
        }

        return PlannerSection(subjects: subjects, topics: topics, tasks: tasks, sessions: sessions, exams: exams)
    }
}
