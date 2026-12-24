import Foundation

enum TelegramLibraryError: LocalizedError {
    case tdlibError(code: Int, message: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .tdlibError(_, let message): return message
        case .invalidResponse: return "Unexpected response from Telegram."
        }
    }
}

@MainActor
final class TelegramLibraryRepository: ObservableObject {
    static let shared = TelegramLibraryRepository()

    @Published private(set) var sources: [TelegramSourceCandidate] = []
    @Published private(set) var selectedSourcesByEdition: [MedVaultEdition: TelegramSourceCandidate] = [:]
    @Published private(set) var topicsByChat: [Int64: [TelegramForumTopic]] = [:]
    @Published private(set) var lecturesByTopic: [String: [TelegramLecture]] = [:]
    @Published private(set) var documentsByTopic: [String: [TelegramStudyDocument]] = [:]
    @Published private(set) var isLoadingSources = false
    @Published private(set) var thumbnailPaths: [Int: String] = [:]
    @Published private(set) var floodWaitUntilMs: Int64 = 0
    @Published var lastError: String?

    private let authManager = TelegramAuthManager.shared
    private let persistenceURL: URL

    private init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.persistenceURL = dir.appendingPathComponent("selected_sources.json")
        loadPersistedSelections()
    }

    // MARK: - Edition Source Persistence

    func selectSource(_ source: TelegramSourceCandidate, for edition: MedVaultEdition) {
        selectedSourcesByEdition[edition] = source
        savePersistedSelections()
    }

    func clearSource(for edition: MedVaultEdition) {
        selectedSourcesByEdition.removeValue(forKey: edition)
        savePersistedSelections()
    }

    private func loadPersistedSelections() {
        guard let data = try? Data(contentsOf: persistenceURL),
              let raw = try? JSONDecoder().decode([String: TelegramSourceCandidate].self, from: data) else {
            return
        }
        var mapped: [MedVaultEdition: TelegramSourceCandidate] = [:]
        for (key, value) in raw {
            if let edition = MedVaultEdition(rawValue: key) {
                mapped[edition] = value
            }
        }
        selectedSourcesByEdition = mapped
    }

    private func savePersistedSelections() {
        var raw: [String: TelegramSourceCandidate] = [:]
        for (edition, source) in selectedSourcesByEdition {
            raw[edition.rawValue] = source
        }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: persistenceURL, options: .atomic)
        }
    }

    // MARK: - Chats & Forum Discovery

    private var lastMetadataCallMs: Int64 = 0

    func refreshSources() async {
        isLoadingSources = true
        lastError = nil
        defer { isLoadingSources = false }

        do {
            // Ensure TDLib has loaded chats from Telegram servers on fresh sessions (404 means end of list).
            _ = try? await sendTDLibGuarded([
                "@type": "loadChats",
                "chat_list": ["@type": "chatListMain"],
                "limit": 100
            ])

            let chatsResp = try await sendTDLibGuarded([
                "@type": "getChats",
                "chat_list": ["@type": "chatListMain"],
                "limit": 100
            ])
            let chatIds = (chatsResp["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []

            var candidates: [TelegramSourceCandidate] = []
            for chatId in chatIds {
                guard let chat = try? await sendTDLibGuarded(["@type": "getChat", "chat_id": chatId]) else {
                    continue
                }
                let title = chat["title"] as? String ?? "Untitled"
                guard let typeObj = chat["type"] as? [String: Any],
                      let typeName = typeObj["@type"] as? String,
                      typeName == "chatTypeSupergroup",
                      let supergroupId = (typeObj["supergroup_id"] as? NSNumber)?.int64Value else {
                    continue
                }

                let sg = try? await sendTDLibGuarded([
                    "@type": "getSupergroup",
                    "supergroup_id": supergroupId
                ])
                let isForum = sg?["is_forum"] as? Bool ?? false
                let usernames = sg?["usernames"] as? [String: Any]
                let username = (usernames?["editable_username"] as? String)
                    ?? (sg?["username"] as? String)

                if isForum {
                    candidates.append(
                        TelegramSourceCandidate(
                            chatId: chatId,
                            title: title,
                            username: username,
                            isForum: true
                        )
                    )
                }
            }

            sources = candidates.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func sendTDLibGuarded(_ request: [String: Any]) async throws -> [String: Any] {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if floodWaitUntilMs > nowMs {
            let waitSec = min(Int((floodWaitUntilMs - nowMs) / 1000) + 1, 30)
            try await Task.sleep(nanoseconds: UInt64(waitSec) * 1_000_000_000)
        }
        let elapsed = Int64(Date().timeIntervalSince1970 * 1000) - lastMetadataCallMs
        if elapsed < 180 {
            try await Task.sleep(nanoseconds: UInt64(180 - elapsed) * 1_000_000)
        }
        lastMetadataCallMs = Int64(Date().timeIntervalSince1970 * 1000)

        do {
            return try await sendTDLib(request)
        } catch let TelegramLibraryError.tdlibError(code, message) where code == 429 || message.uppercased().contains("FLOOD_WAIT") {
            let digits = message.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            let waitSeconds = min(max(Int(digits) ?? 5, 1), 300)
            floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSeconds) * 1000
            if waitSeconds <= 15 {
                try await Task.sleep(nanoseconds: UInt64(waitSeconds) * 1_000_000_000)
                return try await sendTDLib(request)
            }
            throw TelegramLibraryError.tdlibError(code: code, message: "Telegram rate limit: wait \(waitSeconds)s")
        }
    }

    // MARK: - Forum Topics

    func loadTopics(for chatId: Int64) async {
        lastError = nil
        do {
            let response = try await sendTDLibGuarded([
                "@type": "getForumTopics",
                "chat_id": chatId,
                "query": "",
                "offset_date": 0,
                "offset_message_id": 0,
                "offset_message_thread_id": 0,
                "limit": 100
            ])

            let rawTopics = response["topics"] as? [[String: Any]] ?? []
            var parsed: [TelegramForumTopic] = []
            for item in rawTopics {
                guard let info = item["info"] as? [String: Any],
                      let topicId = (info["message_thread_id"] as? NSNumber)?.intValue else {
                    continue
                }
                let name = info["name"] as? String ?? "Topic \(topicId)"
                let isGeneral = info["is_general"] as? Bool ?? false
                let isClosed = info["is_closed"] as? Bool ?? false
                let lastMsg = item["last_message"] as? [String: Any]
                let lastMsgId = (lastMsg?["id"] as? NSNumber)?.int64Value ?? 0
                let lastMsgDate = (lastMsg?["date"] as? NSNumber)?.intValue ?? 0

                parsed.append(
                    TelegramForumTopic(
                        chatId: chatId,
                        topicId: topicId,
                        name: name,
                        isGeneral: isGeneral,
                        isClosed: isClosed,
                        lastMessageId: lastMsgId,
                        lastMessageDate: lastMsgDate
                    )
                )
            }
            topicsByChat[chatId] = parsed
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Topic History (Lectures & PDFs)

    func loadTopicContent(chatId: Int64, topicId: Int, subjectName: String) async {
        lastError = nil
        let key = "\(chatId):\(topicId)"

        var collectedLectures: [TelegramLecture] = []
        var collectedDocs: [TelegramStudyDocument] = []
        var fromMessageId: Int64 = 0

        do {
            for _ in 0..<5 {
                let response = try await sendTDLibGuarded([
                    "@type": "getForumTopicHistory",
                    "chat_id": chatId,
                    "message_thread_id": topicId,
                    "from_message_id": fromMessageId,
                    "offset": 0,
                    "limit": 50
                ])

                let messages = response["messages"] as? [[String: Any]] ?? []
                if messages.isEmpty { break }

                for msg in messages {
                    if let lecture = parseLecture(chatId: chatId, topicId: topicId, message: msg, subjectName: subjectName) {
                        collectedLectures.append(lecture)
                    } else if let doc = parseStudyDocument(chatId: chatId, topicId: topicId, message: msg, subjectName: subjectName) {
                        collectedDocs.append(doc)
                    }
                }

                if let oldestId = (messages.last?["id"] as? NSNumber)?.int64Value, oldestId != fromMessageId {
                    fromMessageId = oldestId
                } else {
                    break
                }
            }

            lecturesByTopic[key] = collectedLectures.reversed()
            documentsByTopic[key] = collectedDocs.reversed()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Message Parsing

    private func parseLecture(
        chatId: Int64,
        topicId: Int,
        message: [String: Any],
        subjectName: String
    ) -> TelegramLecture? {
        guard let messageId = (message["id"] as? NSNumber)?.int64Value,
              let content = message["content"] as? [String: Any],
              let contentType = content["@type"] as? String else {
            return nil
        }
        let messageDate = (message["date"] as? NSNumber)?.intValue ?? 0
        let captionText = (content["caption"] as? [String: Any])?["text"] as? String ?? ""

        let fileObj: [String: Any]
        let fileName: String
        let mimeType: String
        let duration: Int
        var thumbnailFileId: Int?

        switch contentType {
        case "messageVideo":
            guard let video = content["video"] as? [String: Any],
                  let file = video["video"] as? [String: Any] else { return nil }
            fileObj = file
            fileName = video["file_name"] as? String ?? "lecture_\(messageId).mp4"
            mimeType = video["mime_type"] as? String ?? "video/mp4"
            duration = (video["duration"] as? NSNumber)?.intValue ?? 0
            if let thumb = video["thumbnail"] as? [String: Any],
               let thumbFile = thumb["file"] as? [String: Any] {
                thumbnailFileId = (thumbFile["id"] as? NSNumber)?.intValue
            }

        case "messageDocument":
            guard let doc = content["document"] as? [String: Any],
                  let file = doc["document"] as? [String: Any] else { return nil }
            let mime = doc["mime_type"] as? String ?? ""
            let name = doc["file_name"] as? String ?? ""
            guard mime.lowercased().hasPrefix("video/") || hasVideoExtension(name) else { return nil }
            fileObj = file
            fileName = name.isEmpty ? "lecture_\(messageId).mp4" : name
            mimeType = mime.isEmpty ? "video/mp4" : mime
            duration = 0

        case "messageAnimation":
            guard let anim = content["animation"] as? [String: Any],
                  let file = anim["animation"] as? [String: Any] else { return nil }
            fileObj = file
            fileName = anim["file_name"] as? String ?? "lecture_\(messageId).mp4"
            mimeType = anim["mime_type"] as? String ?? "video/mp4"
            duration = (anim["duration"] as? NSNumber)?.intValue ?? 0

        default:
            return nil
        }

        guard let fileId = (fileObj["id"] as? NSNumber)?.intValue else { return nil }
        let fileSize = max(
            (fileObj["size"] as? NSNumber)?.int64Value ?? 0,
            (fileObj["expected_size"] as? NSNumber)?.int64Value ?? 0
        )

        let firstLine = captionText
            .split(whereSeparator: \.isNewline)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallbackTitle = (fileName as NSString).lastPathComponent
        let title = firstLine.isEmpty ? fallbackTitle : firstLine

        return TelegramLecture(
            stableId: "\(chatId):\(topicId):\(messageId)",
            chatId: chatId,
            topicId: topicId,
            messageId: messageId,
            title: title,
            fileName: fileName,
            caption: captionText,
            fileId: fileId,
            fileSizeBytes: fileSize,
            durationSeconds: duration,
            mimeType: mimeType,
            thumbnailFileId: thumbnailFileId,
            messageDate: messageDate,
            subjectName: subjectName
        )
    }

    private func parseStudyDocument(
        chatId: Int64,
        topicId: Int,
        message: [String: Any],
        subjectName: String
    ) -> TelegramStudyDocument? {
        guard let messageId = (message["id"] as? NSNumber)?.int64Value,
              let content = message["content"] as? [String: Any],
              (content["@type"] as? String) == "messageDocument",
              let doc = content["document"] as? [String: Any],
              let file = doc["document"] as? [String: Any],
              let fileId = (file["id"] as? NSNumber)?.intValue else {
            return nil
        }

        let name = doc["file_name"] as? String ?? "notes_\(messageId).pdf"
        let mime = doc["mime_type"] as? String ?? ""
        let isPDF = mime.lowercased() == "application/pdf" || name.lowercased().hasSuffix(".pdf")
        guard isPDF else { return nil }

        let captionText = (content["caption"] as? [String: Any])?["text"] as? String ?? ""
        let firstLine = captionText
            .split(whereSeparator: \.isNewline)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = firstLine.isEmpty ? (name as NSString).lastPathComponent : firstLine
        let fileSize = max(
            (file["size"] as? NSNumber)?.int64Value ?? 0,
            (file["expected_size"] as? NSNumber)?.int64Value ?? 0
        )
        let messageDate = (message["date"] as? NSNumber)?.intValue ?? 0

        return TelegramStudyDocument(
            stableId: "\(chatId):\(topicId):\(messageId)",
            chatId: chatId,
            topicId: topicId,
            messageId: messageId,
            title: title,
            fileName: name,
            fileId: fileId,
            fileSizeBytes: fileSize,
            mimeType: mime.isEmpty ? "application/pdf" : mime,
            messageDate: messageDate,
            subjectName: subjectName
        )
    }

    private func hasVideoExtension(_ name: String) -> Bool {
        let ext = (name.split(separator: "?").first.map(String.init) ?? name as String)
            .split(separator: ".")
            .last?
            .lowercased() ?? ""
        return ["mp4", "m4v", "mov", "mkv", "webm", "avi", "mpeg", "mpg", "3gp"].contains(ext)
    }

    func cachedLecturesSnapshot() -> [TelegramLecture] {
        lecturesByTopic.values.flatMap { $0 }
    }

    func cachedDocumentsSnapshot() -> [TelegramStudyDocument] {
        documentsByTopic.values.flatMap { $0 }
    }

    func fetchThumbnailIfNeeded(fileId: Int?) async {
        guard let fileId, fileId > 0, thumbnailPaths[fileId] == nil else { return }
        if let resp = try? await sendTDLib([
            "@type": "downloadFile",
            "file_id": fileId,
            "priority": 1,
            "offset": 0,
            "limit": 0,
            "synchronous": true
        ]),
           let local = resp["local"] as? [String: Any],
           let path = local["path"] as? String,
           !path.isEmpty,
           FileManager.default.fileExists(atPath: path) {
            thumbnailPaths[fileId] = path
        }
    }

    // MARK: - Async TDLib Bridge

    nonisolated func sendTDLib(_ request: [String: Any]) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            TelegramAuthManager.shared.sendRequest(request) { response in
                if (response["@type"] as? String) == "error" {
                    let code = (response["code"] as? NSNumber)?.intValue ?? -1
                    let msg = response["message"] as? String ?? "Telegram error"
                    continuation.resume(throwing: TelegramLibraryError.tdlibError(code: code, message: msg))
                } else {
                    continuation.resume(returning: response)
                }
            }
        }
    }
}
