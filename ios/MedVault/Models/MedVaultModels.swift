import Foundation

enum MedVaultTab: String, CaseIterable, Identifiable {
    case home
    case videos
    case qbank
    case offline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .videos: return "Lectures"
        case .qbank: return "QBank"
        case .offline: return "Offline"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .videos: return "play.rectangle.on.rectangle.fill"
        case .qbank: return "checklist"
        case .offline: return "arrow.down.circle.fill"
        }
    }
}

struct DownloadedLecture: Identifiable, Codable, Hashable {
    var id: String { fileId }
    let fileId: String
    let name: String
    let localPath: String
    let downloadId: Int64
    let downloadedAt: Int64
    var accountId: String = "default"
    var source: String = "telegram"
    var chatId: Int64 = 0
    var topicId: Int = 0
    var messageId: Int64 = 0
    var telegramFileId: Int = 0
    var mimeType: String = "video/mp4"
    var durationSeconds: Int = 0
}

struct WatchRecord: Identifiable, Codable, Hashable {
    var id: String { fileId }
    let fileId: String
    let name: String
    let positionMs: Int64
    let durationMs: Int64
    let updatedAt: Int64
    let completed: Bool
    var accountId: String = "telegram-local"
}

struct TelegramChatFolderInfo: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let title: String
}

struct TelegramSourceCandidate: Identifiable, Codable, Hashable {
    var id: Int64 { chatId }
    let chatId: Int64
    let title: String
    var username: String?
    var isForum: Bool = false
    var folderIds: [Int] = []
    var folderNames: [String] = []
    var inArchive: Bool = false

    enum CodingKeys: String, CodingKey {
        case chatId, title, username, isForum, folderIds, folderNames, inArchive
    }

    init(
        chatId: Int64,
        title: String,
        username: String? = nil,
        isForum: Bool = false,
        folderIds: [Int] = [],
        folderNames: [String] = [],
        inArchive: Bool = false
    ) {
        self.chatId = chatId
        self.title = title
        self.username = username
        self.isForum = isForum
        self.folderIds = folderIds
        self.folderNames = folderNames
        self.inArchive = inArchive
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.chatId = try c.decode(Int64.self, forKey: .chatId)
        self.title = try c.decode(String.self, forKey: .title)
        self.username = try c.decodeIfPresent(String.self, forKey: .username)
        self.isForum = try c.decodeIfPresent(Bool.self, forKey: .isForum) ?? false
        self.folderIds = try c.decodeIfPresent([Int].self, forKey: .folderIds) ?? []
        self.folderNames = try c.decodeIfPresent([String].self, forKey: .folderNames) ?? []
        self.inArchive = try c.decodeIfPresent(Bool.self, forKey: .inArchive) ?? false
    }
}

struct TelegramForumTopic: Identifiable, Codable, Hashable {
    var id: String { "\(chatId):\(topicId)" }
    let chatId: Int64
    let topicId: Int
    let name: String
    let isGeneral: Bool
    let isClosed: Bool
    var lastMessageId: Int64 = 0
    var lastMessageDate: Int = 0
}

struct TelegramLecture: Identifiable, Codable, Hashable {
    var id: String { stableId }
    let stableId: String
    let chatId: Int64
    let topicId: Int
    let messageId: Int64
    let title: String
    let fileName: String
    let caption: String
    let fileId: Int
    let fileSizeBytes: Int64
    let durationSeconds: Int
    let mimeType: String
    var thumbnailFileId: Int?
    let messageDate: Int
    var subjectName: String = ""

    var displayTitle: String {
        let lower = title.lowercased()
        for ext in [".mp4", ".mkv", ".webm", ".mov", ".m4v"] {
            if lower.hasSuffix(ext) {
                return String(title.dropLast(ext.count))
            }
        }
        return title
    }
}

struct TelegramStudyDocument: Identifiable, Codable, Hashable {
    var id: String { stableId }
    let stableId: String
    let chatId: Int64
    let topicId: Int
    let messageId: Int64
    let title: String
    let fileName: String
    var caption: String = ""
    let fileId: Int
    let fileSizeBytes: Int64
    let mimeType: String
    let messageDate: Int
    var subjectName: String = ""
}

enum MedVaultEdition: String, CaseIterable, Codable {
    case m = "M"
    case p = "P"
    case u = "U"
    case qbankM = "QBANK_M"
    case qbankP = "QBANK_P"
    case qbankU = "QBANK_U"
    case notesM = "NOTES_M"
    case notesP = "NOTES_P"
    case notesU = "NOTES_U"
    case revision = "REVISION"
    case notes = "NOTES"
    case qbank = "QBANK"
    case tests = "TESTS"

    static var primaryEditions: [MedVaultEdition] { [.m, .p, .u] }

    static var sourceRoles: [MedVaultEdition] {
        [.m, .p, .u, .qbankM, .qbankP, .qbankU, .revision, .notes]
    }

    var qbankEdition: MedVaultEdition {
        switch self {
        case .p: return .qbankP
        case .u: return .qbankU
        default: return .qbankM
        }
    }

    var displayName: String {
        switch self {
        case .m: return "Edition M"
        case .p: return "Edition P"
        case .u: return "Edition U"
        case .qbankM: return "QBank M"
        case .qbankP: return "QBank P"
        case .qbankU: return "QBank U"
        case .notesM: return "Notes M"
        case .notesP: return "Notes P"
        case .notesU: return "Notes U"
        case .revision: return "Rapid Revision"
        case .notes: return "Notes Vault"
        case .qbank: return "QBank Vault"
        case .tests: return "Grand Tests"
        }
    }
}

// MARK: - Bookmarks, Timestamps & Image Notes

struct MedVaultBookmark: Identifiable, Codable, Hashable {
    var id: String { key }
    let key: String // "{type}:{stableId}"
    let type: String // "video" | "pdf"
    let title: String
    let edition: String
    let chatId: Int64
    let topicId: Int
    let messageId: Int64
    var page: Int?
}

struct LectureTimestamp: Identifiable, Codable, Hashable {
    var id: String { "\(timeMs):\(tag):\(title)" }
    let timeMs: Int64
    var title: String
    var tag: String
}

struct LectureImageNote: Identifiable, Codable, Hashable {
    let id: String
    let lectureStableId: String
    let lectureTitle: String
    let subjectName: String
    let timestampMs: Int64
    let imagePath: String
    var caption: String
    let createdAt: Int64
}

struct PdfPageBookmark: Identifiable, Codable, Hashable {
    var id: String { "\(docKey):\(pageIndex)" }
    let docKey: String
    let docTitle: String
    let filePath: String
    let pageIndex: Int
    var note: String
    let createdAt: Int64
}

// MARK: - Planner

enum PlannerTaskStatus: String, CaseIterable, Codable {
    case pending = "PENDING"
    case inProgress = "IN_PROGRESS"
    case completed = "COMPLETED"

    var label: String {
        switch self {
        case .pending: return "Pending"
        case .inProgress: return "In progress"
        case .completed: return "Completed"
        }
    }

    var next: PlannerTaskStatus {
        switch self {
        case .pending: return .inProgress
        case .inProgress: return .completed
        case .completed: return .pending
        }
    }
}

enum PlannerTaskType: String, CaseIterable, Codable {
    case lecture = "Lecture"
    case reading = "Reading"
    case mcqs = "MCQs"
    case revision = "Revision"
    case practical = "Practical"
    case assignment = "Assignment"
    case custom = "Custom"
    case study = "Study"
}

enum PlannerTaskPriority: String, CaseIterable, Codable {
    case low = "Low"
    case normal = "Normal"
    case high = "High"
}

enum PlannerSessionStatus: String, CaseIterable, Codable {
    case planned = "PLANNED"
    case completed = "COMPLETED"
    case skipped = "SKIPPED"
}

struct PlannerSubject: Identifiable, Codable, Hashable {
    var id: Int64
    var name: String
    var shortName: String = ""
    var colorArgb: Int64 = 0xFF0A84FF
    var icon: String = "book.fill"
    var sortOrder: Int = 0
    var isArchived: Bool = false
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct PlannerTopic: Identifiable, Codable, Hashable {
    var id: Int64
    var subjectId: Int64
    var name: String
    var parentTopicId: Int64?
    var sortOrder: Int = 0
    var isArchived: Bool = false
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct PlannerTaskItem: Identifiable, Codable, Hashable {
    var id: Int64
    var title: String
    var subjectName: String = ""
    var dueDate: String? // YYYY-MM-DD
    var status: PlannerTaskStatus = .pending
    var type: String = PlannerTaskType.study.rawValue
    var priority: String = PlannerTaskPriority.normal.rawValue
    var durationMinutes: Int = 30
    var notes: String = ""
    var subjectId: Int64?
    var topicId: Int64?
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var completedAt: Int64?
}

struct PlannerSession: Identifiable, Codable, Hashable {
    var id: Int64
    var title: String
    var taskId: Int64?
    var subjectId: Int64?
    var topicId: Int64?
    var startAt: Int64 // epoch ms
    var endAt: Int64 // epoch ms
    var status: PlannerSessionStatus = .planned
    var actualDurationMinutes: Int?
    var notes: String = ""
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct PlannerExam: Identifiable, Codable, Hashable {
    var id: Int64
    var name: String
    var type: String = "University"
    var examDate: String // YYYY-MM-DD
    var notes: String = ""
    var subjectIds: [Int64] = []
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct PlannerReminderSettings: Codable, Equatable {
    var sessionEnabled: Bool = true
    var taskEnabled: Bool = true
    var taskAdvanceEnabled: Bool = false
    var examEnabled: Bool = true
}
