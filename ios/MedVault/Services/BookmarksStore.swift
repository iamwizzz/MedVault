import Foundation
import OSLog
import UIKit

@MainActor
final class BookmarksStore: ObservableObject {
    static let shared = BookmarksStore()
    private static let logger = Logger(subsystem: "com.medvault.app", category: "bookmarks")

    @Published private(set) var bookmarks: [MedVaultBookmark] = []
    @Published private(set) var timestampsByLecture: [String: [LectureTimestamp]] = [:]
    @Published private(set) var imageNotes: [LectureImageNote] = []
    @Published private(set) var lastPersistenceError: String?

    private let bookmarksURL: URL
    private let timestampsURL: URL
    private let imageNotesURL: URL
    private let imageNotesDir: URL

    private init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        self.imageNotesDir = dir.appendingPathComponent("lecture_image_notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: imageNotesDir, withIntermediateDirectories: true)

        self.bookmarksURL = dir.appendingPathComponent("bookmarks.json")
        self.timestampsURL = dir.appendingPathComponent("lecture_timestamps.json")
        self.imageNotesURL = dir.appendingPathComponent("lecture_image_notes.json")

        loadAll()
    }

    // MARK: - Bookmarks (Saved)

    func isBookmarked(type: String, stableId: String) -> Bool {
        let key = "\(type):\(stableId)"
        return bookmarks.contains { $0.key == key }
    }

    func toggleBookmark(
        type: String,
        stableId: String,
        title: String,
        edition: String,
        chatId: Int64,
        topicId: Int,
        messageId: Int64,
        page: Int? = nil
    ) {
        let key = "\(type):\(stableId)"
        if let idx = bookmarks.firstIndex(where: { $0.key == key }) {
            bookmarks.remove(at: idx)
        } else {
            bookmarks.insert(
                MedVaultBookmark(
                    key: key,
                    type: type,
                    title: title,
                    edition: edition,
                    chatId: chatId,
                    topicId: topicId,
                    messageId: messageId,
                    page: page
                ),
                at: 0
            )
        }
        saveBookmarks()
    }

    func removeBookmark(_ bookmark: MedVaultBookmark) {
        bookmarks.removeAll { $0.key == bookmark.key }
        saveBookmarks()
    }

    func restoreBookmark(_ bookmark: MedVaultBookmark) {
        if !bookmarks.contains(where: { $0.key == bookmark.key }) {
            bookmarks.insert(bookmark, at: 0)
            saveBookmarks()
        }
    }

    // MARK: - Lecture Timestamps (Moments)

    func timestamps(for lectureStableId: String) -> [LectureTimestamp] {
        (timestampsByLecture[lectureStableId] ?? []).sorted { $0.timeMs < $1.timeMs }
    }

    func addTimestamp(lectureStableId: String, timeMs: Int64, title: String, tag: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? "Moment" : cleanTitle
        let normalizedTime = max(0, timeMs)
        var list = timestampsByLecture[lectureStableId] ?? []
        guard !list.contains(where: {
            $0.timeMs == normalizedTime && $0.title == finalTitle && $0.tag == tag
        }) else {
            return
        }
        list.append(LectureTimestamp(timeMs: normalizedTime, title: finalTitle, tag: tag))
        list.sort { $0.timeMs < $1.timeMs }
        timestampsByLecture[lectureStableId] = list
        saveTimestamps()
    }

    func removeTimestamp(lectureStableId: String, timestamp: LectureTimestamp) {
        var list = timestampsByLecture[lectureStableId] ?? []
        list.removeAll { $0.id == timestamp.id }
        if list.isEmpty {
            timestampsByLecture.removeValue(forKey: lectureStableId)
        } else {
            timestampsByLecture[lectureStableId] = list
        }
        saveTimestamps()
    }

    func allMoments() -> [(lectureStableId: String, timestamp: LectureTimestamp)] {
        var result: [(String, LectureTimestamp)] = []
        for (stableId, list) in timestampsByLecture {
            for ts in list {
                result.append((stableId, ts))
            }
        }
        return result.sorted { $0.1.timeMs < $1.1.timeMs }
    }

    // MARK: - Lecture Image Notes (Slide Captures)

    func imageNotes(for lectureStableId: String) -> [LectureImageNote] {
        imageNotes
            .filter { $0.lectureStableId == lectureStableId }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func saveCapturedImage(
        _ image: UIImage,
        lectureStableId: String,
        lectureTitle: String,
        subjectName: String,
        timestampMs: Int64,
        caption: String = ""
    ) -> LectureImageNote? {
        guard let jpegData = image.jpegData(compressionQuality: 0.88) else { return nil }
        let id = UUID().uuidString.prefix(8)
        let subjectSlug = slugify(subjectName.isEmpty ? "general" : subjectName)
        let lectureSlug = slugify(lectureTitle)
        let folder = imageNotesDir
            .appendingPathComponent(subjectSlug, isDirectory: true)
            .appendingPathComponent(lectureSlug, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let fileURL = folder.appendingPathComponent("snap_\(timestampMs)_\(id).jpg")
        do {
            try jpegData.write(to: fileURL, options: .atomic)
        } catch {
            return nil
        }

        let note = LectureImageNote(
            id: UUID().uuidString,
            lectureStableId: lectureStableId,
            lectureTitle: lectureTitle,
            subjectName: subjectName.isEmpty ? "General" : subjectName,
            timestampMs: timestampMs,
            imagePath: fileURL.path,
            caption: caption,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        imageNotes.insert(note, at: 0)
        guard saveImageNotes() else {
            imageNotes.removeAll { $0.id == note.id }
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        return note
    }

    func updateImageNoteCaption(id: String, caption: String) {
        guard let idx = imageNotes.firstIndex(where: { $0.id == id }) else { return }
        imageNotes[idx].caption = caption
        saveImageNotes()
    }

    func deleteImageNote(_ note: LectureImageNote) {
        try? FileManager.default.removeItem(atPath: note.imagePath)
        imageNotes.removeAll { $0.id == note.id }
        saveImageNotes()
    }

    // MARK: - Backup Support

    func replaceAll(bookmarks newBookmarks: [MedVaultBookmark], timestamps newTimestamps: [String: [LectureTimestamp]]) {
        bookmarks = newBookmarks
        timestampsByLecture = newTimestamps
        saveBookmarks()
        saveTimestamps()
    }

    // MARK: - Persistence

    private func loadAll() {
        bookmarks = loadJSON([MedVaultBookmark].self, from: bookmarksURL, label: "bookmarks") ?? bookmarks
        timestampsByLecture = loadJSON([String: [LectureTimestamp]].self, from: timestampsURL, label: "timestamps") ?? timestampsByLecture
        if let decodedNotes = loadJSON([LectureImageNote].self, from: imageNotesURL, label: "image notes") {
            imageNotes = decodedNotes.filter { FileManager.default.fileExists(atPath: $0.imagePath) }
        }
    }

    private func saveBookmarks() {
        saveJSON(bookmarks, to: bookmarksURL, label: "bookmarks")
    }

    private func saveTimestamps() {
        saveJSON(timestampsByLecture, to: timestampsURL, label: "timestamps")
    }

    @discardableResult
    private func saveImageNotes() -> Bool {
        saveJSON(imageNotes, to: imageNotesURL, label: "image notes")
    }

    private func loadJSON<T: Decodable>(_ type: T.Type, from url: URL, label: String) -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(type, from: data)
        } catch {
            let stamp = Int64(Date().timeIntervalSince1970)
            let backupURL = url.deletingLastPathComponent()
                .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
            try? FileManager.default.copyItem(at: url, to: backupURL)
            lastPersistenceError = "Failed to load \(label): \(error.localizedDescription)"
            Self.logger.error("BookmarksStore load failed (\(label, privacy: .public)): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    @discardableResult
    private func saveJSON<T: Encodable>(_ value: T, to url: URL, label: String) -> Bool {
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: .atomic)
            lastPersistenceError = nil
            return true
        } catch {
            lastPersistenceError = "Failed to save \(label): \(error.localizedDescription)"
            Self.logger.error("BookmarksStore save failed (\(label, privacy: .public)): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func slugify(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return str.isEmpty ? "item" : String(str.prefix(40))
    }
}
