import Foundation

enum MedVaultTab: String, CaseIterable, Identifiable {
    case feed
    case library
    case planner
    case downloads

    var id: String { rawValue }

    var title: String {
        switch self {
        case .feed: return "Home"
        case .library: return "Library"
        case .planner: return "Planner"
        case .downloads: return "Downloads"
        }
    }

    var systemImage: String {
        switch self {
        case .feed: return "house.fill"
        case .library: return "books.vertical.fill"
        case .planner: return "calendar"
        case .downloads: return "arrow.down.circle.fill"
        }
    }
}

struct DriveItem: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let mimeType: String
    var thumbnailLink: String?
    var size: Int64?
    var accountId: String = "default"
    var sharedDriveId: String?
    var isSharedDriveRoot: Bool = false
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
    var accountId: String = "default"
}

struct TelegramSourceCandidate: Identifiable, Codable, Hashable {
    var id: Int64 { chatId }
    let chatId: Int64
    let title: String
    var username: String?
    var isForum: Bool = false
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
        case .notes: return "Study Notes"
        case .qbank: return "QBank"
        case .tests: return "Grand Tests"
        }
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
    let fileId: Int
    let fileSizeBytes: Int64
    let mimeType: String
    let messageDate: Int
    var subjectName: String = ""
}

struct ExamItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var examDate: Date
    var category: String = "NEET PG"
}

struct RevisionTask: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var subject: String
    var dueDate: Date
    var isCompleted: Bool = false
    var notes: String = ""
}

struct DailyTarget: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var targetMinutes: Int
    var completedMinutes: Int = 0
    var dateKey: String // yyyy-MM-dd
}

