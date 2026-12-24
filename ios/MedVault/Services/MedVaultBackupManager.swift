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

    func importBackupData(_ data: Data) throws {
        let envelope = try JSONDecoder().decode(BackupEnvelope.self, from: data)
        guard envelope.schemaVersion == 1 else {
            throw NSError(domain: "MedVaultBackup", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported backup schema version."])
        }

        let planner = PlannerDatabase.shared
        planner.replaceAll(
            subjects: envelope.planner.subjects,
            topics: envelope.planner.topics,
            tasks: envelope.planner.tasks,
            sessions: envelope.planner.sessions,
            exams: envelope.planner.exams
        )
        planner.reminderSettings = PlannerReminderSettings(
            sessionEnabled: envelope.preferences.reminderSession,
            taskEnabled: envelope.preferences.reminderTask,
            taskAdvanceEnabled: envelope.preferences.reminderTaskAdvance,
            examEnabled: envelope.preferences.reminderExam
        )

        BookmarksStore.shared.replaceAll(bookmarks: envelope.bookmarks, timestamps: envelope.timestamps)

        let settings = AppSettingsStore.shared
        settings.replacePdfReaderState(
            darkTint: envelope.pdfReader.darkTint,
            lastPages: envelope.pdfReader.lastPages,
            bookmarks: envelope.pdfReader.bookmarks
        )
        if let ed = MedVaultEdition(rawValue: envelope.preferences.activeEdition) {
            settings.activeEdition = ed
        }
        settings.playbackSpeed = envelope.preferences.playbackSpeed
        settings.autoPlayNext = envelope.preferences.autoPlayNext
        if !envelope.preferences.displayName.isEmpty {
            settings.displayName = envelope.preferences.displayName
            settings.hasCompletedOnboarding = true
        }

        WatchHistoryStore.shared.replaceAll(envelope.watchHistory)

        QBankStore.shared.restoreFromBackupDict([
            "streak": envelope.qbank.streak,
            "lastDailyDate": envelope.qbank.lastDailyDate,
            "totalAttempted": envelope.qbank.totalAttempted,
            "totalCorrect": envelope.qbank.totalCorrect,
            "mistakes": envelope.qbank.mistakes,
            "bookmarks": envelope.qbank.bookmarks,
            "history": envelope.qbank.history
        ])
    }
}
