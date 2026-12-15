import Foundation
import Security
import SwiftUI
import UIKit

enum TelegramLibraryRole: String, Equatable {
    case videos
    case qbank
    case notes
}

struct TelegramSource: Identifiable, Hashable {
    let id: Int64
    let title: String
    let isForum: Bool
}

struct TelegramTopic: Identifiable, Hashable {
    let id: Int
    let name: String
    let isGeneral: Bool
}

struct TelegramLectureItem: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    let fileName: String
    let durationSeconds: Int
    let fileID: Int32
    let fileSize: Int64
    let chatID: Int64
    let topicID: Int
    let messageID: Int64
    let mimeType: String

    var durationLabel: String {
        let minutes = durationSeconds / 60
        let seconds = durationSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

private final class TDLibClientHandle: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer
    init(pointer: UnsafeMutableRawPointer) { self.pointer = pointer }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return storedValue }
        set { lock.lock(); storedValue = newValue; lock.unlock() }
    }
}

struct TelegramPDFItem: Identifiable, Hashable {
    let id: String
    let title: String
    let fileName: String
    let fileID: Int32
    let fileSize: Int64
    let chatID: Int64
    let topicID: Int
    let messageID: Int64
}

struct TelegramOfflinePDF: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let fileName: String
    let localPath: String
    let fileSize: Int64
    let downloadedAt: Date
}

struct TelegramOfflineLecture: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let fileName: String
    let localPath: String
    let durationSeconds: Int
    let fileSize: Int64
    let downloadedAt: Date
}

@MainActor
final class TelegramService: ObservableObject {
    enum State: Equatable {
        case idle
        case starting
        case waitingForPhone
        case waitingForCode
        case waitingForPassword
        case ready
        case failed(String)

        var label: String {
            switch self {
            case .idle: return "Not connected"
            case .starting: return "Starting Telegram…"
            case .waitingForPhone: return "Enter your Telegram phone number"
            case .waitingForCode: return "Enter the Telegram login code"
            case .waitingForPassword: return "Enter your two-step verification password"
            case .ready: return "Telegram connected"
            case .failed(let message): return message
            }
        }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var sources: [TelegramSource] = []
    @Published private(set) var topics: [TelegramTopic] = []
    @Published private(set) var lectures: [TelegramLectureItem] = []
    @Published private(set) var pdfDocuments: [TelegramPDFItem] = []
    @Published private(set) var selectedSourceID: Int64?
    @Published private(set) var selectedTopicID: Int?
    @Published private(set) var isLoadingLibrary = false
    @Published private(set) var offlineLectures: [TelegramOfflineLecture] = []
    @Published private(set) var offlinePDFs: [TelegramOfflinePDF] = []
    @Published private(set) var bookmarkedLectures: [TelegramLectureItem] = []
    @Published var pendingLectureToPlay: TelegramLectureItem?
    @Published private(set) var downloadingLectureID: String?

    private var client: TDLibClientHandle?
    private let receiveQueue = DispatchQueue(label: "com.medvault.telegram.receive")
    private let receiveFlag = LockedFlag()
    private var databasePath = ""
    private var filesPath = ""
    private var pendingResponses: [String: ([String: Any]) -> Void] = [:]
    private var messageCache: [String: [[String: Any]]] = [:]
    private var libraryLoadGeneration = 0
    private(set) var activeRole: TelegramLibraryRole = .videos
    private(set) var activeEdition: String

    init() {
        activeEdition = UserDefaults.standard.string(forKey: "medvault.selectedEdition") ?? "M"
        selectedSourceID = UserDefaults.standard.object(forKey: Self.sourceKey(role: .videos, edition: activeEdition)) as? Int64
            ?? (UserDefaults.standard.object(forKey: "medvault.telegram.source") as? Int64)
        if UserDefaults.standard.object(forKey: Self.topicKey(role: .videos, edition: activeEdition)) != nil {
            selectedTopicID = UserDefaults.standard.integer(forKey: Self.topicKey(role: .videos, edition: activeEdition))
        } else if UserDefaults.standard.object(forKey: "medvault.telegram.topic") != nil {
            selectedTopicID = UserDefaults.standard.integer(forKey: "medvault.telegram.topic")
        }
        if let data = UserDefaults.standard.data(forKey: "medvault.offline.lectures"),
           let saved = try? JSONDecoder().decode([TelegramOfflineLecture].self, from: data) {
            offlineLectures = saved.filter { FileManager.default.fileExists(atPath: $0.localPath) }
        }
        if let data = UserDefaults.standard.data(forKey: "medvault.offline.pdfs"),
           let saved = try? JSONDecoder().decode([TelegramOfflinePDF].self, from: data) {
            offlinePDFs = saved.filter { FileManager.default.fileExists(atPath: $0.localPath) }
        }
        if let data = UserDefaults.standard.data(forKey: "medvault.bookmarks"),
           let saved = try? JSONDecoder().decode([TelegramLectureItem].self, from: data) {
            bookmarkedLectures = saved
        }
    }

    func setLibraryContext(role: TelegramLibraryRole, edition: String) {
        let normalizedEdition = edition.uppercased()
        let contextChanged = activeRole != role || activeEdition != normalizedEdition
        if !contextChanged {
            if state == .ready { refreshLibrary() }
            return
        }
        activeRole = role
        activeEdition = normalizedEdition
        selectedSourceID = UserDefaults.standard.object(forKey: Self.sourceKey(role: role, edition: normalizedEdition)) as? Int64
        selectedTopicID = UserDefaults.standard.object(forKey: Self.topicKey(role: role, edition: normalizedEdition)) as? Int
        libraryLoadGeneration += 1
        isLoadingLibrary = false
        topics = []
        lectures = []
        pdfDocuments = []
        if state == .ready { refreshLibrary() }
    }

    private static func sourceKey(role: TelegramLibraryRole, edition: String) -> String {
        "medvault.telegram.source.\(role.rawValue).\(edition)"
    }

    private static func topicKey(role: TelegramLibraryRole, edition: String) -> String {
        "medvault.telegram.topic.\(role.rawValue).\(edition)"
    }

    func start() {
        guard client == nil else { return }
        state = .starting

        guard let apiIDString = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIID") as? String,
              let apiID = Int(apiIDString), apiID > 0,
              let apiHash = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIHash") as? String,
              !apiHash.isEmpty else {
            state = .failed("Telegram API credentials are missing from this build.")
            return
        }

        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MedVaultTelegram", isDirectory: true)
        databasePath = root.appendingPathComponent("database", isDirectory: true).path
        filesPath = root.appendingPathComponent("files", isDirectory: true).path

        do {
            try FileManager.default.createDirectory(atPath: databasePath, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(atPath: filesPath, withIntermediateDirectories: true)
            var protectedRoot = root
            var backupValues = URLResourceValues()
            backupValues.isExcludedFromBackup = true
            try? protectedRoot.setResourceValues(backupValues)
        } catch {
            state = .failed("Could not create Telegram storage: \(error.localizedDescription)")
            return
        }

        guard let created = td_json_client_create() else {
            state = .failed("TDLib could not create a client.")
            return
        }
        let handle = TDLibClientHandle(pointer: created)
        client = handle
        receiveFlag.value = true

        let flag = receiveFlag
        receiveQueue.async { [weak self, handle, flag] in
            while flag.value {
                guard let response = td_json_client_receive(handle.pointer, 0.8) else { continue }
                let json = String(cString: response)
                DispatchQueue.main.async { [weak self] in self?.consume(json) }
            }
            td_json_client_destroy(handle.pointer)
        }
    }

    func submitPhoneNumber(_ phone: String) {
        let value = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: "^\\+[1-9][0-9]{7,14}$", options: .regularExpression) != nil else {
            state = .failed("Enter a valid phone number with country code.")
            return
        }
        send(["@type": "setAuthenticationPhoneNumber", "phone_number": value])
    }

    func submitCode(_ code: String) {
        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { state = .failed("Enter the Telegram login code."); return }
        send(["@type": "checkAuthenticationCode", "code": value])
    }

    func submitPassword(_ password: String) {
        guard !password.isEmpty else { state = .failed("Enter your Telegram two-step verification password."); return }
        send(["@type": "checkAuthenticationPassword", "password": password])
    }

    func close() {
        guard client != nil else { return }
        send(["@type": "close"])
        sources = []
        topics = []
        lectures = []
        pdfDocuments = []
        isLoadingLibrary = false
        libraryLoadGeneration += 1
        messageCache.removeAll()
    }

    func discoverSources() {
        guard state == .ready else { state = .failed("Connect Telegram before loading your library."); return }
        isLoadingLibrary = true
        send([
            "@type": "getChats",
            "chat_list": ["@type": "chatListMain"],
            "limit": 200
        ]) { [weak self] response in
            guard let self else { return }
            guard response["@type"] as? String == "chats" else {
                self.isLoadingLibrary = false
                self.state = .failed((response["message"] as? String) ?? "Telegram did not return your chat list.")
                return
            }
            let ids = (response["chat_ids"] as? [NSNumber])?.map(\.int64Value) ?? []
            guard !ids.isEmpty else {
                self.sources = []
                self.isLoadingLibrary = false
                return
            }

            var remaining = ids.count
            var found: [TelegramSource] = []
            func finish(_ source: TelegramSource?) {
                if let source { found.append(source) }
                remaining -= 1
                if remaining == 0 {
                    self.sources = found.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                    self.isLoadingLibrary = false
                    if let savedID = self.selectedSourceID,
                       let saved = self.sources.first(where: { $0.id == savedID }) {
                        self.selectSource(saved)
                    }
                }
            }

            for chatID in ids {
                self.send(["@type": "getChat", "chat_id": chatID]) { chatResponse in
                    guard chatResponse["@type"] as? String == "chat",
                          let title = chatResponse["title"] as? String,
                          let type = chatResponse["type"] as? [String: Any],
                          let typeName = type["@type"] as? String else {
                        finish(nil)
                        return
                    }
                    if typeName == "chatTypeBasicGroup" {
                        finish(TelegramSource(id: chatID, title: title, isForum: false))
                    } else if typeName == "chatTypeSupergroup" {
                        let isChannel = type["is_channel"] as? Bool ?? false
                        guard !isChannel, let supergroupID = (type["supergroup_id"] as? NSNumber)?.int64Value else {
                            finish(nil)
                            return
                        }
                        self.send(["@type": "getSupergroup", "supergroup_id": supergroupID]) { supergroupResponse in
                            let supergroup = supergroupResponse["@type"] as? String == "supergroup" ? supergroupResponse : nil
                            finish(TelegramSource(
                                id: chatID,
                                title: title,
                                isForum: supergroup?["is_forum"] as? Bool ?? false
                            ))
                        }
                    } else {
                        finish(nil)
                    }
                }
            }
        }
    }

    func selectSource(_ source: TelegramSource) {
        libraryLoadGeneration += 1
        let topicLoadGeneration = libraryLoadGeneration
        isLoadingLibrary = false
        let previousSourceID = selectedSourceID
        selectedSourceID = source.id
        UserDefaults.standard.set(source.id, forKey: Self.sourceKey(role: activeRole, edition: activeEdition))
        topics = []
        lectures = []
        pdfDocuments = []
        if previousSourceID != source.id {
            selectedTopicID = nil
            UserDefaults.standard.removeObject(forKey: Self.topicKey(role: activeRole, edition: activeEdition))
        }
        if !source.isForum {
            let general = TelegramTopic(id: 0, name: "General", isGeneral: true)
            topics = [general]
            selectedTopicID = 0
            UserDefaults.standard.set(0, forKey: Self.topicKey(role: activeRole, edition: activeEdition))
            if activeRole == .videos {
                loadLectures(for: source, topic: general)
            } else {
                loadPDFDocuments()
            }
            return
        }

        isLoadingLibrary = true
        loadAllForumTopics(for: source, generation: topicLoadGeneration) { [weak self] parsed in
            guard let self, self.libraryLoadGeneration == topicLoadGeneration else { return }
            self.isLoadingLibrary = false
            self.topics = parsed.sorted {
                if $0.isGeneral != $1.isGeneral { return $0.isGeneral }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            if let savedTopic = self.topics.first(where: { $0.id == self.selectedTopicID }) {
                self.selectTopic(savedTopic)
            } else if let first = self.topics.first {
                self.selectTopic(first)
            }
        }
    }

    func selectTopic(_ topic: TelegramTopic) {
        guard let source = sources.first(where: { $0.id == selectedSourceID }) else { return }
        selectedTopicID = topic.id
        UserDefaults.standard.set(topic.id, forKey: Self.topicKey(role: activeRole, edition: activeEdition))
        if activeRole == .videos {
            loadLectures(for: source, topic: topic)
        } else {
            loadPDFDocuments()
        }
    }

    func refreshLibrary() {
        guard state == .ready else { return }
        if sources.isEmpty {
            discoverSources()
        } else if let source = sources.first(where: { $0.id == selectedSourceID }) {
            selectSource(source)
        }
    }

    private func loadAllForumTopics(
        for source: TelegramSource,
        generation: Int,
        completion: @escaping ([TelegramTopic]) -> Void
    ) {
        var collected: [Int: TelegramTopic] = [:]
        func loadPage(offsetDate: Int, offsetMessageID: Int64, offsetTopicID: Int) {
            send([
                "@type": "getForumTopics",
                "chat_id": source.id,
                "query": "",
                "offset_date": offsetDate,
                "offset_message_id": offsetMessageID,
                "offset_forum_topic_id": offsetTopicID,
                "limit": 100
            ]) { [weak self] response in
                guard let self, self.libraryLoadGeneration == generation else { return }
                guard response["@type"] as? String == "forumTopics" else {
                    completion(Array(collected.values))
                    return
                }
                let page = response["topics"] as? [[String: Any]] ?? []
                for item in page {
                    guard let info = item["info"] as? [String: Any],
                          let id = (info["forum_topic_id"] as? NSNumber)?.intValue,
                          let name = info["name"] as? String else { continue }
                    collected[id] = TelegramTopic(
                        id: id,
                        name: name,
                        isGeneral: info["is_general"] as? Bool ?? false
                    )
                }
                guard page.count == 100,
                      let last = page.last,
                      let info = last["info"] as? [String: Any],
                      let lastTopicID = (info["forum_topic_id"] as? NSNumber)?.intValue,
                      let lastMessage = last["last_message"] as? [String: Any],
                      let lastMessageID = (lastMessage["id"] as? NSNumber)?.int64Value,
                      let lastMessageDate = (lastMessage["date"] as? NSNumber)?.intValue else {
                    completion(Array(collected.values))
                    return
                }
                loadPage(
                    offsetDate: lastMessageDate,
                    offsetMessageID: lastMessageID,
                    offsetTopicID: lastTopicID
                )
            }
        }
        loadPage(offsetDate: 0, offsetMessageID: 0, offsetTopicID: 0)
    }

    private func loadLectures(for source: TelegramSource, topic: TelegramTopic) {
        libraryLoadGeneration += 1
        let generation = libraryLoadGeneration
        isLoadingLibrary = true
        loadAllMessages(for: source, topicID: topic.id, generation: generation) { [weak self] messages in
            guard let self, self.libraryLoadGeneration == generation else { return }
            self.isLoadingLibrary = false
            self.lectures = messages.compactMap {
                Self.parseLecture($0, chatID: source.id, topicID: topic.id)
            }.sorted { $0.messageID < $1.messageID }
        }
    }

    private func loadAllMessages(
        for source: TelegramSource,
        topicID: Int,
        generation: Int,
        completion: @escaping ([[String: Any]]) -> Void
    ) {
        let cacheKey = "\(source.id):\(topicID)"
        if let cached = messageCache[cacheKey] {
            completion(cached)
            return
        }

        var collected: [Int64: [String: Any]] = [:]
        func loadPage(fromMessageID: Int64) {
            let request: [String: Any] = topicID == 0 ? [
                "@type": "getChatHistory",
                "chat_id": source.id,
                "from_message_id": fromMessageID,
                "offset": 0,
                "limit": 100,
                "only_local": false
            ] : [
                "@type": "getForumTopicHistory",
                "chat_id": source.id,
                "forum_topic_id": topicID,
                "from_message_id": fromMessageID,
                "offset": 0,
                "limit": 100
            ]

            send(request) { [weak self] response in
                guard let self, self.libraryLoadGeneration == generation else { return }
                guard response["@type"] as? String == "messages" else {
                    let partial = collected.values.sorted {
                        (($0["id"] as? NSNumber)?.int64Value ?? 0) >
                        (($1["id"] as? NSNumber)?.int64Value ?? 0)
                    }
                    self.messageCache[cacheKey] = partial
                    completion(partial)
                    return
                }

                let page = response["messages"] as? [[String: Any]] ?? []
                for message in page {
                    if let id = (message["id"] as? NSNumber)?.int64Value {
                        collected[id] = message
                    }
                }
                let oldestID = page.compactMap { ($0["id"] as? NSNumber)?.int64Value }.min()
                if page.isEmpty || oldestID == nil || oldestID == fromMessageID {
                    let complete = collected.values.sorted {
                        (($0["id"] as? NSNumber)?.int64Value ?? 0) >
                        (($1["id"] as? NSNumber)?.int64Value ?? 0)
                    }
                    self.messageCache[cacheKey] = complete
                    completion(complete)
                } else if let oldestID {
                    loadPage(fromMessageID: oldestID)
                }
            }
        }
        loadPage(fromMessageID: 0)
    }

    func requestPlay(_ lecture: TelegramLectureItem) {
        pendingLectureToPlay = lecture
    }

    func consumePendingLecture() {
        pendingLectureToPlay = nil
    }

    func isBookmarked(_ lecture: TelegramLectureItem) -> Bool {
        bookmarkedLectures.contains(where: { $0.id == lecture.id })
    }

    func toggleBookmark(_ lecture: TelegramLectureItem) {
        if isBookmarked(lecture) {
            bookmarkedLectures.removeAll { $0.id == lecture.id }
        } else {
            bookmarkedLectures.insert(lecture, at: 0)
        }
        if let data = try? JSONEncoder().encode(bookmarkedLectures) {
            UserDefaults.standard.set(data, forKey: "medvault.bookmarks")
        }
    }

    func downloadLecture(
        _ lecture: TelegramLectureItem,
        completion: @escaping (Result<TelegramOfflineLecture, Error>) -> Void
    ) {
        if let existing = offlineLectures.first(where: { $0.id == lecture.id }),
           FileManager.default.fileExists(atPath: existing.localPath) {
            completion(.success(existing))
            return
        }
        guard state == .ready else {
            completion(.failure(NSError(domain: "MedVault.Offline", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Connect Telegram before downloading lectures."
            ])))
            return
        }
        downloadingLectureID = lecture.id
        send([
            "@type": "downloadFile",
            "file_id": Int(lecture.fileID),
            "priority": 32,
            "offset": 0,
            "limit": 0,
            "synchronous": true
        ]) { [weak self] response in
            guard let self else { return }
            self.downloadingLectureID = nil
            if response["@type"] as? String == "error" {
                completion(.failure(NSError(domain: "MedVault.Offline", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: response["message"] as? String ?? "Telegram download failed."
                ])))
                return
            }
            guard response["@type"] as? String == "file",
                  let local = response["local"] as? [String: Any],
                  local["is_downloading_completed"] as? Bool == true,
                  let sourcePath = local["path"] as? String,
                  FileManager.default.fileExists(atPath: sourcePath) else {
                completion(.failure(NSError(domain: "MedVault.Offline", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "Telegram did not return a completed local file."
                ])))
                return
            }
            do {
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("MedVault/Offline", isDirectory: true)
                try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
                let safeName = lecture.fileName.replacingOccurrences(
                    of: "[\\\\/:*?\"<>|]",
                    with: "_",
                    options: .regularExpression
                )
                let target = documents.appendingPathComponent("\(lecture.chatID)_\(lecture.messageID)_\(safeName)")
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: target)
                let saved = TelegramOfflineLecture(
                    id: lecture.id,
                    title: lecture.title,
                    fileName: lecture.fileName,
                    localPath: target.path,
                    durationSeconds: lecture.durationSeconds,
                    fileSize: Int64((try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0),
                    downloadedAt: Date()
                )
                self.offlineLectures.removeAll { $0.id == saved.id }
                self.offlineLectures.insert(saved, at: 0)
                self.persistOfflineLectures()
                completion(.success(saved))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func deleteOfflineLecture(_ lecture: TelegramOfflineLecture) {
        try? FileManager.default.removeItem(atPath: lecture.localPath)
        offlineLectures.removeAll { $0.id == lecture.id }
        persistOfflineLectures()
    }

    private func persistOfflineLectures() {
        guard let data = try? JSONEncoder().encode(offlineLectures) else { return }
        UserDefaults.standard.set(data, forKey: "medvault.offline.lectures")
    }

    func resolveLecture(
        _ lecture: TelegramLectureItem,
        completion: @escaping (TelegramLectureItem) -> Void
    ) {
        send([
            "@type": "getMessage",
            "chat_id": lecture.chatID,
            "message_id": lecture.messageID
        ]) { [weak self] response in
            guard let self,
                  response["@type"] as? String == "message",
                  let refreshed = Self.parseLecture(response, chatID: lecture.chatID, topicID: lecture.topicID) else {
                completion(lecture)
                return
            }
            if let index = self.bookmarkedLectures.firstIndex(where: { $0.id == refreshed.id }) {
                self.bookmarkedLectures[index] = refreshed
                if let data = try? JSONEncoder().encode(self.bookmarkedLectures) {
                    UserDefaults.standard.set(data, forKey: "medvault.bookmarks")
                }
            }
            completion(refreshed)
        }
    }

    func loadPDFDocuments() {
        guard let source = sources.first(where: { $0.id == selectedSourceID }) else {
            pdfDocuments = []
            return
        }
        let topicID = selectedTopicID ?? 0
        libraryLoadGeneration += 1
        let generation = libraryLoadGeneration
        isLoadingLibrary = true
        loadAllMessages(for: source, topicID: topicID, generation: generation) { [weak self] messages in
            guard let self, self.libraryLoadGeneration == generation else { return }
            self.isLoadingLibrary = false
            self.pdfDocuments = messages.compactMap {
                Self.parsePDF($0, chatID: source.id, topicID: topicID)
            }.sorted { $0.messageID < $1.messageID }
        }
    }

    func downloadPDF(
        _ document: TelegramPDFItem,
        completion: @escaping (Result<TelegramOfflinePDF, Error>) -> Void
    ) {
        if let existing = offlinePDFs.first(where: { $0.id == document.id }),
           FileManager.default.fileExists(atPath: existing.localPath) {
            completion(.success(existing))
            return
        }
        guard state == .ready else {
            completion(.failure(NSError(domain: "MedVault.PDF", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Connect Telegram before downloading PDFs."
            ])))
            return
        }
        send([
            "@type": "downloadFile",
            "file_id": Int(document.fileID),
            "priority": 32,
            "offset": 0,
            "limit": 0,
            "synchronous": true
        ]) { [weak self] response in
            guard let self else { return }
            if response["@type"] as? String == "error" {
                completion(.failure(NSError(domain: "MedVault.PDF", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: response["message"] as? String ?? "PDF download failed."
                ])))
                return
            }
            guard response["@type"] as? String == "file",
                  let local = response["local"] as? [String: Any],
                  local["is_downloading_completed"] as? Bool == true,
                  let sourcePath = local["path"] as? String,
                  FileManager.default.fileExists(atPath: sourcePath) else {
                completion(.failure(NSError(domain: "MedVault.PDF", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "Telegram did not return a local PDF file."
                ])))
                return
            }
            do {
                let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("MedVault/PDFs", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let safeName = document.fileName.replacingOccurrences(
                    of: "[\\\\/:*?\"<>|]",
                    with: "_",
                    options: .regularExpression
                )
                let target = directory.appendingPathComponent("\(document.chatID)_\(document.messageID)_\(safeName)")
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: target)
                let saved = TelegramOfflinePDF(
                    id: document.id,
                    title: document.title,
                    fileName: document.fileName,
                    localPath: target.path,
                    fileSize: document.fileSize,
                    downloadedAt: Date()
                )
                self.offlinePDFs.removeAll { $0.id == saved.id }
                self.offlinePDFs.insert(saved, at: 0)
                self.persistOfflinePDFs()
                completion(.success(saved))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func deleteOfflinePDF(_ document: TelegramOfflinePDF) {
        try? FileManager.default.removeItem(atPath: document.localPath)
        offlinePDFs.removeAll { $0.id == document.id }
        persistOfflinePDFs()
    }

    private func persistOfflinePDFs() {
        guard let data = try? JSONEncoder().encode(offlinePDFs) else { return }
        UserDefaults.standard.set(data, forKey: "medvault.offline.pdfs")
    }

    private static func parsePDF(_ message: [String: Any], chatID: Int64, topicID: Int) -> TelegramPDFItem? {
        guard let messageID = (message["id"] as? NSNumber)?.int64Value,
              let content = message["content"] as? [String: Any],
              content["@type"] as? String == "messageDocument",
              let document = content["document"] as? [String: Any],
              let file = document["document"] as? [String: Any],
              let fileID = (file["id"] as? NSNumber)?.int32Value else { return nil }
        let fileName = document["file_name"] as? String ?? "document_\(messageID).pdf"
        let mime = document["mime_type"] as? String ?? ""
        guard mime.caseInsensitiveCompare("application/pdf") == .orderedSame ||
              fileName.lowercased().hasSuffix(".pdf") else { return nil }
        let caption = (content["caption"] as? [String: Any])?["text"] as? String ?? ""
        let firstLine = caption.split(separator: "\\n").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = firstLine.flatMap { $0.isEmpty ? nil : $0 }
            ?? URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        return TelegramPDFItem(
            id: "\(chatID):\(topicID):\(messageID)",
            title: title,
            fileName: fileName,
            fileID: fileID,
            fileSize: (file["size"] as? NSNumber)?.int64Value ?? 0,
            chatID: chatID,
            topicID: topicID,
            messageID: messageID
        )
    }

    func downloadRange(
        fileID: Int32,
        offset: Int64,
        limit: Int64,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        send([
            "@type": "downloadFile",
            "file_id": Int(fileID),
            "priority": 32,
            "offset": offset,
            "limit": limit,
            "synchronous": true
        ]) { response in
            if response["@type"] as? String == "error" {
                let message = response["message"] as? String ?? "Telegram could not load this video segment."
                completion(.failure(NSError(domain: "MedVault.Telegram", code: 1, userInfo: [NSLocalizedDescriptionKey: message])))
                return
            }
            guard response["@type"] as? String == "file",
                  let local = response["local"] as? [String: Any],
                  let path = local["path"] as? String,
                  !path.isEmpty else {
                completion(.failure(NSError(domain: "MedVault.Telegram", code: 2, userInfo: [NSLocalizedDescriptionKey: "Telegram did not return a local video segment."])))
                return
            }
            completion(.success(path))
        }
    }

    private func send(_ object: [String: Any], completion: (([String: Any]) -> Void)? = nil) {
        guard let client else {
            if let completion {
                completion(["@type": "error", "message": "Telegram client is not running."])
            } else {
                state = .failed("Telegram client is not running.")
            }
            return
        }
        var request = object
        if let completion {
            let extra = UUID().uuidString
            request["@extra"] = extra
            pendingResponses[extra] = completion
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])
            guard let json = String(data: data, encoding: .utf8) else {
                state = .failed("Could not encode Telegram request.")
                return
            }
            json.withCString { td_json_client_send(client.pointer, $0) }
        } catch {
            state = .failed("Could not encode Telegram request: \(error.localizedDescription)")
        }
    }

    private func consume(_ json: String) {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = object["@type"] as? String else { return }

        if let extra = object["@extra"] as? String,
           let completion = pendingResponses.removeValue(forKey: extra) {
            completion(object)
        } else if type == "error" {
            state = .failed(object["message"] as? String ?? "Telegram request failed.")
            return
        }

        guard type == "updateAuthorizationState",
              let auth = object["authorization_state"] as? [String: Any],
              let authType = auth["@type"] as? String else { return }

        switch authType {
        case "authorizationStateWaitTdlibParameters":
            let apiID = Int(Bundle.main.object(forInfoDictionaryKey: "TelegramAPIID") as? String ?? "") ?? 0
            let apiHash = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIHash") as? String ?? ""
            send([
                "@type": "setTdlibParameters",
                "database_directory": databasePath,
                "files_directory": filesPath,
                "database_encryption_key": Self.databaseKey(),
                "use_file_database": true,
                "use_chat_info_database": true,
                "use_message_database": true,
                "use_secret_chats": false,
                "api_id": apiID,
                "api_hash": apiHash,
                "system_language_code": Locale.current.language.languageCode?.identifier ?? "en",
                "device_model": UIDevice.current.model,
                "system_version": UIDevice.current.systemVersion,
                "application_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
                "enable_storage_optimizer": true,
                "ignore_file_names": false
            ])
        case "authorizationStateWaitPhoneNumber":
            state = .waitingForPhone
        case "authorizationStateWaitCode":
            state = .waitingForCode
        case "authorizationStateWaitPassword":
            state = .waitingForPassword
        case "authorizationStateReady":
            state = .ready
            refreshLibrary()
        case "authorizationStateLoggingOut", "authorizationStateClosing":
            state = .starting
        case "authorizationStateClosed":
            state = .idle
            receiveFlag.value = false
            client = nil
        default:
            break
        }
    }

    private static func parseLecture(_ message: [String: Any], chatID: Int64, topicID: Int) -> TelegramLectureItem? {
        guard let messageID = (message["id"] as? NSNumber)?.int64Value,
              let content = message["content"] as? [String: Any],
              let contentType = content["@type"] as? String else { return nil }

        let file: [String: Any]
        let fileName: String
        let mimeType: String
        var duration = 0

        switch contentType {
        case "messageVideo":
            guard let video = content["video"] as? [String: Any],
                  let videoFile = video["video"] as? [String: Any] else { return nil }
            file = videoFile
            fileName = video["file_name"] as? String ?? ""
            mimeType = video["mime_type"] as? String ?? "video/mp4"
            duration = (video["duration"] as? NSNumber)?.intValue ?? 0
        case "messageDocument":
            guard let document = content["document"] as? [String: Any],
                  let documentFile = document["document"] as? [String: Any] else { return nil }
            file = documentFile
            fileName = document["file_name"] as? String ?? ""
            mimeType = document["mime_type"] as? String ?? ""
            let isVideo = mimeType.lowercased().hasPrefix("video/") ||
                ["mp4", "m4v", "mov", "mkv", "webm", "avi", "mpeg", "mpg", "3gp"].contains(fileName.lowercased().split(separator: ".").last.map(String.init) ?? "")
            guard isVideo else { return nil }
        case "messageAnimation":
            guard let animation = content["animation"] as? [String: Any],
                  let animationFile = animation["animation"] as? [String: Any] else { return nil }
            file = animationFile
            fileName = animation["file_name"] as? String ?? ""
            mimeType = animation["mime_type"] as? String ?? "video/mp4"
            duration = (animation["duration"] as? NSNumber)?.intValue ?? 0
        case "messageVideoNote":
            guard let note = content["video_note"] as? [String: Any],
                  let noteFile = note["video"] as? [String: Any] else { return nil }
            file = noteFile
            fileName = "video_note_\(messageID).mp4"
            mimeType = "video/mp4"
            duration = (note["duration"] as? NSNumber)?.intValue ?? 0
        default:
            return nil
        }

        guard let fileID = (file["id"] as? NSNumber)?.int32Value else { return nil }
        let size = (file["size"] as? NSNumber)?.int64Value ?? 0
        let captionObject = content["caption"] as? [String: Any]
        let caption = captionObject?["text"] as? String ?? ""
        let fallback = fileName.isEmpty ? "lecture_\(messageID).mp4" : fileName
        let title = caption.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines)
            .flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        return TelegramLectureItem(
            id: "\(chatID):\(topicID):\(messageID)",
            title: title,
            fileName: fallback,
            durationSeconds: duration,
            fileID: fileID,
            fileSize: size,
            chatID: chatID,
            topicID: topicID,
            messageID: messageID,
            mimeType: mimeType
        )
    }

    private static func databaseKey() -> String {
        let service = "com.medvault.telegram.database"
        let account = "tdlib-encryption-key"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data {
            return data.base64EncodedString()
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let data = Data(bytes)
        var add = query
        add.removeValue(forKey: kSecReturnData as String)
        add.removeValue(forKey: kSecMatchLimit as String)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
        return data.base64EncodedString()
    }
}
