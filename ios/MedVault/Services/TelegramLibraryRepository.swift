import Foundation

enum TelegramLibraryError: LocalizedError {
    case tdlibError(code: Int, message: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .tdlibError(_, let message): return message
        case .invalidResponse: return "Unexpected response from library server."
        }
    }
}

@MainActor
final class TelegramLibraryRepository: ObservableObject {
    static let shared = TelegramLibraryRepository()

    private static let topicsTTLSeconds: TimeInterval = 6 * 60 * 60
    private static let pagePacingNs: UInt64 = 220_000_000
    private static let maxHistoryPages = 25
    private static let discoveryBatchSize = 8

    @Published private(set) var sources: [TelegramSourceCandidate] = []
    @Published private(set) var folders: [TelegramChatFolderInfo] = []
    @Published private(set) var selectedSourcesByEdition: [MedVaultEdition: TelegramSourceCandidate] = [:]
    @Published private(set) var topicsByChat: [Int64: [TelegramForumTopic]] = [:]
    @Published private(set) var lecturesByTopic: [String: [TelegramLecture]] = [:]
    @Published private(set) var documentsByTopic: [String: [TelegramStudyDocument]] = [:]
    @Published private(set) var isLoadingSources = false
    @Published private(set) var loadingTopics: Set<Int64> = []
    @Published private(set) var loadingTopicKeys: Set<String> = []
    @Published private(set) var thumbnailPaths: [Int: String] = [:]
    @Published private(set) var floodWaitUntilMs: Int64 = 0
    @Published var lastError: String?

    private let metaDir: URL
    private let persistenceURL: URL
    private let discoveredSourcesURL: URL
    private let client: TDLibClientProtocol
    private let coordinator: TelegramTdLibGuard
    private let foldersProvider: () -> [TelegramChatFolderInfo]
    private let cachedChatProvider: (Int64) -> [String: Any]?
    private let cachedSupergroupProvider: (Int64) -> [String: Any]?
    private var supergroupCache: [Int64: (isForum: Bool, username: String?)] = [:]

    convenience init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        self.init(
            baseDirectory: dir,
            client: TelegramAuthManager.shared,
            coordinator: .shared,
            foldersProvider: { TelegramAuthManager.shared.currentChatFolders() },
            cachedChatProvider: { TelegramAuthManager.shared.cachedChat(id: $0) },
            cachedSupergroupProvider: { TelegramAuthManager.shared.cachedSupergroup(id: $0) }
        )
    }

    init(
        baseDirectory: URL,
        client: TDLibClientProtocol,
        coordinator: TelegramTdLibGuard,
        foldersProvider: @escaping () -> [TelegramChatFolderInfo] = { [] },
        cachedChatProvider: @escaping (Int64) -> [String: Any]? = { _ in nil },
        cachedSupergroupProvider: @escaping (Int64) -> [String: Any]? = { _ in nil }
    ) {
        self.client = client
        self.coordinator = coordinator
        self.foldersProvider = foldersProvider
        self.cachedChatProvider = cachedChatProvider
        self.cachedSupergroupProvider = cachedSupergroupProvider
        self.metaDir = baseDirectory.appendingPathComponent("library_meta", isDirectory: true)
        try? FileManager.default.createDirectory(at: metaDir, withIntermediateDirectories: true)
        self.persistenceURL = baseDirectory.appendingPathComponent("selected_sources.json")
        self.discoveredSourcesURL = metaDir.appendingPathComponent("discovered_sources.json")
        loadPersistedSelections()
        warmDiskCache()
    }

    nonisolated static func parseChatFolderInfo(_ raw: [String: Any]) -> TelegramChatFolderInfo? {
        guard let id = (raw["id"] as? NSNumber)?.intValue else { return nil }
        let title: String = {
            if let nameObj = raw["name"] as? [String: Any],
               let textObj = nameObj["text"] as? [String: Any],
               let text = textObj["text"] as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
            if let direct = raw["title"] as? String,
               !direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return direct
            }
            return "Folder \(id)"
        }()
        return TelegramChatFolderInfo(id: id, title: title)
    }

    // MARK: - Edition Source Persistence

    @discardableResult
    func selectSource(_ source: TelegramSourceCandidate, for edition: MedVaultEdition) -> Bool {
        guard sources.contains(where: { $0.chatId == source.chatId }) else {
            lastError = "This source is no longer available. Refresh the supergroup list and try again."
            return false
        }
        let previous = selectedSourcesByEdition[edition]
        selectedSourcesByEdition[edition] = source
        guard savePersistedSelections() else {
            selectedSourcesByEdition[edition] = previous
            return false
        }
        topicsByChat.removeValue(forKey: source.chatId)
        lastError = nil
        return true
    }

    func clearSource(for edition: MedVaultEdition) {
        let previous = selectedSourcesByEdition[edition]
        selectedSourcesByEdition.removeValue(forKey: edition)
        guard savePersistedSelections() else {
            if let previous { selectedSourcesByEdition[edition] = previous }
            return
        }
        lastError = nil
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

    @discardableResult
    private func savePersistedSelections() -> Bool {
        var raw: [String: TelegramSourceCandidate] = [:]
        for (edition, source) in selectedSourcesByEdition {
            raw[edition.rawValue] = source
        }
        do {
            let data = try JSONEncoder().encode(raw)
            try data.write(to: persistenceURL, options: .atomic)
            return true
        } catch {
            lastError = "Could not save source assignments: \(error.localizedDescription)"
            return false
        }
    }

    private func pruneInvalidSelections(validSourceIDs: Set<Int64>) {
        let previous = selectedSourcesByEdition
        selectedSourcesByEdition = Dictionary(
            uniqueKeysWithValues: previous.filter { validSourceIDs.contains($0.value.chatId) }
        )
        if selectedSourcesByEdition.count != previous.count {
            _ = savePersistedSelections()
        }
    }

    // MARK: - Complete Source Discovery (Main + Archive + Custom Folders + Pagination)

    func refreshSources(forceRefresh: Bool = false) async {
        guard !isLoadingSources else { return }
        isLoadingSources = true
        lastError = nil
        defer { isLoadingSources = false }

        if forceRefresh {
            supergroupCache.removeAll()
        }

        let previousSources = sources
        let previousFolders = folders
        var listWarnings: [String] = []

        do {
            // Android-proven pattern: single getChats(Main, 100) without 20-page loadChats loops
            // that can trigger TDLib flood-wait or invalidResponse on large accounts.
            var orderedChatIds: [Int64] = []
            var seenIds: Set<Int64> = []
            var inArchiveIds: Set<Int64> = []

            func appendUnique(_ ids: [Int64], archive: Bool) {
                for id in ids {
                    if archive { inArchiveIds.insert(id) }
                    if seenIds.insert(id).inserted {
                        orderedChatIds.append(id)
                    }
                }
            }

            // 1. Main chat list — getChats reads TDLib's local DB/RAM cache (no network RPC).
            let mainResp = try await sendTDLibLocal([
                "@type": "getChats",
                "chat_list": ["@type": "chatListMain"],
                "limit": 100
            ])
            var mainIds = (mainResp["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
            if mainIds.isEmpty {
                do {
                    _ = try await sendTDLibWithFloodGuard([
                        "@type": "loadChats",
                        "chat_list": ["@type": "chatListMain"],
                        "limit": 100
                    ])
                } catch let TelegramLibraryError.tdlibError(code, msg) where code == 429 || msg.uppercased().contains("FLOOD_WAIT") {
                    lastError = msg
                    return
                } catch {
                    // TDLib returns 404 when all chats are already loaded.
                }
                let retryResp = try await sendTDLibLocal([
                    "@type": "getChats",
                    "chat_list": ["@type": "chatListMain"],
                    "limit": 100
                ])
                mainIds = (retryResp["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
            }
            appendUnique(mainIds, archive: false)

            // 2. Archived list (single local getChats, never a loadChats loop)
            if !coordinator.isFloodWaiting() {
                do {
                    let archResp = try await sendTDLibLocal([
                        "@type": "getChats",
                        "chat_list": ["@type": "chatListArchive"],
                        "limit": 100
                    ])
                    let archIds = (archResp["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
                    appendUnique(archIds, archive: true)
                } catch let TelegramLibraryError.tdlibError(code, msg) where code == 429 || msg.uppercased().contains("FLOOD_WAIT") {
                    lastError = msg
                    return
                } catch {
                    // Archive may be empty or unavailable on this account.
                }
            }

            // 3. Supergroups inside already-pushed folders (local getChats, zero getChatFolders RPC)
            for folder in foldersProvider() {
                if coordinator.isFloodWaiting() { break }
                do {
                    let folderResp = try await sendTDLibLocal([
                        "@type": "getChats",
                        "chat_list": ["@type": "chatListFolder", "chat_folder_id": folder.id],
                        "limit": 100
                    ])
                    let fIds = (folderResp["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
                    appendUnique(fIds, archive: false)
                } catch let TelegramLibraryError.tdlibError(code, msg) where code == 429 || msg.uppercased().contains("FLOOD_WAIT") {
                    lastError = msg
                    return
                } catch {
                    listWarnings.append(folder.title)
                }
            }

            guard !orderedChatIds.isEmpty else {
                if !listWarnings.isEmpty && !previousSources.isEmpty {
                    lastError = "Could not refresh supergroups. Showing previous list."
                    return
                }
                folders = []
                sources = []
                if listWarnings.isEmpty {
                    pruneInvalidSelections(validSourceIDs: [])
                    persistDiscoveredSources([])
                }
                return
            }

            // 4. Inspect candidates using in-memory updateNewChat/updateSupergroup cache first,
            //    falling back to unthrottled local TDLib DB reads (max 8 concurrent).
            //    Only non-channel supergroups are returned.
            var candidates: [TelegramSourceCandidate] = []
            var hitFloodWait: String?
            var inspectionFailureCount = 0
            let batchSize = Self.discoveryBatchSize

            for start in stride(from: 0, to: orderedChatIds.count, by: batchSize) {
                if coordinator.isFloodWaiting() {
                    let waitSecs = coordinator.remainingWaitSeconds()
                    hitFloodWait = "Rate limited by server. Please retry in \(waitSecs)s."
                    break
                }
                let slice = Array(orderedChatIds[start..<min(start + batchSize, orderedChatIds.count)])
                let outcome = await withTaskGroup(of: Result<TelegramSourceCandidate?, Error>.self) { group in
                    for chatId in slice {
                        let isArchived = inArchiveIds.contains(chatId)
                        group.addTask { [weak self] in
                            guard let self else { return .success(nil) }
                            do {
                                let candidate = try await self.inspectChatCandidate(
                                    chatId: chatId,
                                    inArchive: isArchived,
                                    folderIds: [],
                                    folderNames: []
                                )
                                return .success(candidate)
                            } catch {
                                return .failure(error)
                            }
                        }
                    }
                    var found: [TelegramSourceCandidate] = []
                    var floodErr: String?
                    var failures = 0
                    for await result in group {
                        switch result {
                        case .success(let item):
                            if let item { found.append(item) }
                        case .failure(let err):
                            if case TelegramLibraryError.tdlibError(let code, let msg) = err,
                               code == 429 || msg.uppercased().contains("FLOOD_WAIT") {
                                floodErr = msg
                            } else {
                                failures += 1
                            }
                        }
                    }
                    return (found, floodErr, failures)
                }
                candidates.append(contentsOf: outcome.0)
                inspectionFailureCount += outcome.2
                if let floodMsg = outcome.1 {
                    hitFloodWait = floodMsg
                    break
                }
            }

            if let hitFloodWait {
                if previousSources.isEmpty {
                    folders = []
                    sources = candidates.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                } else {
                    folders = previousFolders
                    sources = previousSources
                }
                lastError = hitFloodWait
                return
            }

            // Never expose folders or regular chats — supergroups only.
            folders = []
            sources = candidates.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            if listWarnings.isEmpty && inspectionFailureCount == 0 {
                pruneInvalidSelections(validSourceIDs: Set(sources.map { $0.chatId }))
            }
            if !sources.isEmpty || (listWarnings.isEmpty && inspectionFailureCount == 0) {
                persistDiscoveredSources(sources)
            }
            if inspectionFailureCount > 0 {
                lastError = "Skipped \(inspectionFailureCount) inaccessible Telegram chat(s)."
            } else {
                lastError = nil
            }
        } catch {
            folders = previousFolders
            sources = previousSources
            lastError = error.localizedDescription
        }
    }

    private func fetchAllChatIds(in chatList: [String: Any], pageLimit: Int = 100, maxPages: Int = 20) async throws -> [Int64] {
        var loadedPages = 0
        while loadedPages < maxPages {
            do {
                _ = try await sendTDLibWithFloodGuard([
                    "@type": "loadChats",
                    "chat_list": chatList,
                    "limit": pageLimit
                ])
                loadedPages += 1
            } catch let TelegramLibraryError.tdlibError(code, msg) where code == 404 || msg.uppercased().contains("NOT_FOUND") {
                // TDLib returns 404 when all chats in this list are loaded.
                break
            } catch let TelegramLibraryError.tdlibError(code, msg) where code == 429 || msg.uppercased().contains("FLOOD_WAIT") {
                throw TelegramLibraryError.tdlibError(code: code, message: msg)
            } catch {
                // Do not silently present an incomplete source list as complete.
                throw error
            }
        }

        var collected: [Int64] = []
        var requestLimit = max(pageLimit, loadedPages * pageLimit)
        while requestLimit <= maxPages * pageLimit {
            let chatsResp = try await sendTDLibWithFloodGuard([
                "@type": "getChats",
                "chat_list": chatList,
                "limit": requestLimit
            ])
            let ids = (chatsResp["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
            collected = ids
            if ids.count < requestLimit {
                break
            }
            if requestLimit >= maxPages * pageLimit {
                throw TelegramLibraryError.invalidResponse
            }
            requestLimit += pageLimit
        }
        return collected
    }

    private func inspectChatCandidate(
        chatId: Int64,
        inArchive: Bool,
        folderIds: [Int],
        folderNames: [String]
    ) async throws -> TelegramSourceCandidate? {
        let chat: [String: Any]
        if let cached = cachedChatProvider(chatId) {
            chat = cached
        } else {
            do {
                chat = try await sendTDLibLocal(["@type": "getChat", "chat_id": chatId])
            } catch let TelegramLibraryError.tdlibError(code, msg) where code == 429 || msg.uppercased().contains("FLOOD_WAIT") {
                throw TelegramLibraryError.tdlibError(code: code, message: msg)
            } catch let TelegramLibraryError.tdlibError(code, _) where code == 400 || code == 404 {
                // Inaccessible or deleted chat — skip gracefully without aborting discovery.
                return nil
            } catch {
                throw error
            }
        }

        let title = chat["title"] as? String ?? "Untitled"
        guard let typeObj = chat["type"] as? [String: Any],
              let typeName = typeObj["@type"] as? String else {
            return nil
        }

        switch typeName {
        case "chatTypeSupergroup":
            let isChannel = typeObj["is_channel"] as? Bool ?? false
            guard !isChannel,
                  let supergroupId = (typeObj["supergroup_id"] as? NSNumber)?.int64Value else {
                return nil
            }
            let cachedMeta: (isForum: Bool, username: String?)
            if let existing = supergroupCache[supergroupId] {
                cachedMeta = existing
            } else if let sg = cachedSupergroupProvider(supergroupId) {
                let isForum = sg["is_forum"] as? Bool ?? false
                let usernames = sg["usernames"] as? [String: Any]
                let username = (usernames?["editable_username"] as? String) ?? (sg["username"] as? String)
                let meta = (isForum: isForum, username: username)
                supergroupCache[supergroupId] = meta
                cachedMeta = meta
            } else {
                let sg: [String: Any]
                do {
                    sg = try await sendTDLibLocal(["@type": "getSupergroup", "supergroup_id": supergroupId])
                } catch let TelegramLibraryError.tdlibError(code, msg) where code == 429 || msg.uppercased().contains("FLOOD_WAIT") {
                    throw TelegramLibraryError.tdlibError(code: code, message: msg)
                } catch let TelegramLibraryError.tdlibError(code, _) where code == 400 || code == 404 {
                    return nil
                } catch {
                    throw error
                }
                let isForum = sg["is_forum"] as? Bool ?? false
                let usernames = sg["usernames"] as? [String: Any]
                let username = (usernames?["editable_username"] as? String) ?? (sg["username"] as? String)
                let meta = (isForum: isForum, username: username)
                supergroupCache[supergroupId] = meta
                cachedMeta = meta
            }
            return TelegramSourceCandidate(
                chatId: chatId,
                title: title,
                username: cachedMeta.username,
                isForum: cachedMeta.isForum,
                folderIds: folderIds,
                folderNames: folderNames,
                inArchive: inArchive
            )

        default:
            return nil
        }
    }

    // MARK: - Forum Topics (with non-forum General fallback & TDLib 1.8.71 forum_topic_id)

    func loadTopics(for chatId: Int64, isForum: Bool? = nil, forceRefresh: Bool = false) async {
        guard !loadingTopics.contains(chatId) else { return }
        loadingTopics.insert(chatId)
        defer { loadingTopics.remove(chatId) }
        lastError = nil

        let cachedInfo = readPersistedTopicsInfo(chatId: chatId)
        let existingTopics = topicsByChat[chatId] ?? cachedInfo?.topics ?? []

        let resolvedIsForum = isForum
            ?? selectedSourcesByEdition.values.first(where: { $0.chatId == chatId })?.isForum
            ?? true

        if !resolvedIsForum {
            let general = [TelegramForumTopic(chatId: chatId, topicId: 0, name: "General", isGeneral: true, isClosed: false)]
            topicsByChat[chatId] = general
            persistTopics(chatId: chatId, topics: general)
            return
        }

        if let info = cachedInfo, !info.topics.isEmpty {
            let isFresh = Date().timeIntervalSince(info.modifiedAt) < Self.topicsTTLSeconds
            if !forceRefresh && (isFresh || coordinator.isFloodWaiting()) {
                topicsByChat[chatId] = info.topics
                return
            }
        }

        var collected: [Int: TelegramForumTopic] = [:]
        var reachedTopicLimit = false
        var offsetDate = 0
        var offsetMessageId: Int64 = 0
        var offsetForumTopicId = 0

        do {
            for page in 0..<10 {
                let response = try await sendTDLibWithFloodGuard([
                    "@type": "getForumTopics",
                    "chat_id": chatId,
                    "query": "",
                    "offset_date": offsetDate,
                    "offset_message_id": offsetMessageId,
                    "offset_forum_topic_id": offsetForumTopicId,
                    "limit": 100
                ])

                let rawTopics = response["topics"] as? [[String: Any]] ?? []
                if rawTopics.isEmpty { break }

                for item in rawTopics {
                    guard let info = item["info"] as? [String: Any],
                          let topicId = (info["forum_topic_id"] as? NSNumber)?.intValue
                            ?? (info["message_thread_id"] as? NSNumber)?.intValue else {
                        continue
                    }
                    let name = info["name"] as? String ?? "Topic \(topicId)"
                    let isGeneral = info["is_general"] as? Bool ?? false
                    let isClosed = info["is_closed"] as? Bool ?? false
                    let lastMsg = item["last_message"] as? [String: Any]
                    let lastMsgId = (lastMsg?["id"] as? NSNumber)?.int64Value ?? 0
                    let lastMsgDate = (lastMsg?["date"] as? NSNumber)?.intValue ?? 0

                    collected[topicId] = TelegramForumTopic(
                        chatId: chatId,
                        topicId: topicId,
                        name: name,
                        isGeneral: isGeneral,
                        isClosed: isClosed,
                        lastMessageId: lastMsgId,
                        lastMessageDate: lastMsgDate
                    )
                }

                if rawTopics.count < 100 { break }
                if page == 9 {
                    reachedTopicLimit = true
                    break
                }
                if let last = rawTopics.last,
                   let lastInfo = last["info"] as? [String: Any],
                   let lastTopicId = (lastInfo["forum_topic_id"] as? NSNumber)?.intValue
                    ?? (lastInfo["message_thread_id"] as? NSNumber)?.intValue,
                   let lastMsg = last["last_message"] as? [String: Any] {
                    offsetDate = (lastMsg["date"] as? NSNumber)?.intValue ?? 0
                    offsetMessageId = (lastMsg["id"] as? NSNumber)?.int64Value ?? 0
                    offsetForumTopicId = lastTopicId
                    try await Task.sleep(nanoseconds: Self.pagePacingNs)
                } else {
                    break
                }
            }

            let sorted = collected.values.sorted {
                if $0.isGeneral != $1.isGeneral { return $0.isGeneral }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            topicsByChat[chatId] = sorted
            persistTopics(chatId: chatId, topics: sorted)
            if reachedTopicLimit {
                lastError = "Showing the first 1,000 topics."
            }
        } catch let TelegramLibraryError.tdlibError(code, msg) where code == 400 && collected.isEmpty && (msg.uppercased().contains("FORUM") || msg.uppercased().contains("TOPIC")) {
            // Supergroup is not (or no longer) a forum — fall back cleanly to General topic.
            let general = [TelegramForumTopic(chatId: chatId, topicId: 0, name: "General", isGeneral: true, isClosed: false)]
            topicsByChat[chatId] = general
            persistTopics(chatId: chatId, topics: general)
        } catch is CancellationError {
            return
        } catch {
            // Android parity: keep showing cached topics on transient errors or flood-wait.
            if !existingTopics.isEmpty {
                topicsByChat[chatId] = existingTopics
            }
            lastError = error.localizedDescription
        }
    }

    // MARK: - Progressive & Incremental Topic History (Lectures & PDFs)

    func loadTopicContent(chatId: Int64, topicId: Int, subjectName: String, forceRefresh: Bool = false) async {
        let key = "\(chatId):\(topicId)"
        guard !loadingTopicKeys.contains(key) else { return }
        loadingTopicKeys.insert(key)
        defer { loadingTopicKeys.remove(key) }
        lastError = nil

        let cachedLectures = lecturesByTopic[key] ?? []
        let cachedDocs = documentsByTopic[key] ?? []
        let hasCache = !cachedLectures.isEmpty || !cachedDocs.isEmpty

        // Incremental sync when cache exists (1 RPC instead of up to 25).
        if !forceRefresh && hasCache {
            let newestCachedId = max(
                cachedLectures.map(\.messageId).max() ?? 0,
                cachedDocs.map(\.messageId).max() ?? 0
            )
            let topicLastId = topicsByChat[chatId]?.first(where: { $0.topicId == topicId })?.lastMessageId ?? 0
            if coordinator.isFloodWaiting() || (topicLastId > 0 && topicLastId <= newestCachedId) {
                return
            }

            do {
                let messages = try await fetchTopicHistoryPage(chatId: chatId, topicId: topicId, fromMessageId: 0)
                guard !messages.isEmpty else { return }
                var lectureMap: [Int64: TelegramLecture] = Dictionary(uniqueKeysWithValues: cachedLectures.map { ($0.messageId, $0) })
                var docMap: [Int64: TelegramStudyDocument] = Dictionary(uniqueKeysWithValues: cachedDocs.map { ($0.messageId, $0) })
                for msg in messages {
                    if let lec = parseLecture(chatId: chatId, topicId: topicId, message: msg, subjectName: subjectName) {
                        lectureMap[lec.messageId] = lec
                    } else if let doc = parseStudyDocument(chatId: chatId, topicId: topicId, message: msg, subjectName: subjectName) {
                        docMap[doc.messageId] = doc
                    }
                }
                let mergedLectures = lectureMap.values.sorted { $0.messageId < $1.messageId }
                let mergedDocs = docMap.values.sorted { $0.messageId < $1.messageId }
                lecturesByTopic[key] = mergedLectures
                documentsByTopic[key] = mergedDocs
                persistTopicContent(chatId: chatId, topicId: topicId, lectures: mergedLectures, docs: mergedDocs)
            } catch {
                // Keep cached content silently on transient incremental sync errors.
            }
            return
        }

        // Progressive page-by-page load: publishes page 1 immediately and preserves partial pages on cancel/error.
        var lectureMap: [Int64: TelegramLecture] = [:]
        var docMap: [Int64: TelegramStudyDocument] = [:]
        var fromMessageId: Int64 = 0
        var deliveredFirstPage = false
        var reachedMessageLimit = false

        do {
            for page in 0..<Self.maxHistoryPages {
                try Task.checkCancellation()
                let messages = try await fetchTopicHistoryPage(chatId: chatId, topicId: topicId, fromMessageId: fromMessageId)
                if messages.isEmpty { break }

                for msg in messages {
                    if let lecture = parseLecture(chatId: chatId, topicId: topicId, message: msg, subjectName: subjectName) {
                        lectureMap[lecture.messageId] = lecture
                    } else if let doc = parseStudyDocument(chatId: chatId, topicId: topicId, message: msg, subjectName: subjectName) {
                        docMap[doc.messageId] = doc
                    }
                }

                deliveredFirstPage = true
                let snapshotLectures = lectureMap.values.sorted { $0.messageId < $1.messageId }
                let snapshotDocs = docMap.values.sorted { $0.messageId < $1.messageId }
                lecturesByTopic[key] = snapshotLectures
                documentsByTopic[key] = snapshotDocs
                persistTopicContent(chatId: chatId, topicId: topicId, lectures: snapshotLectures, docs: snapshotDocs)

                let oldestId = messages.compactMap { ($0["id"] as? NSNumber)?.int64Value }.min()
                guard let oldestId, oldestId != fromMessageId else {
                    break
                }
                fromMessageId = oldestId

                if page == Self.maxHistoryPages - 1 && messages.count == 100 {
                    reachedMessageLimit = true
                } else {
                    try await Task.sleep(nanoseconds: Self.pagePacingNs)
                }
            }

            if reachedMessageLimit {
                lastError = "Showing the latest 2,500 messages."
            }
        } catch is CancellationError {
            return
        } catch {
            if !deliveredFirstPage && !hasCache {
                lastError = error.localizedDescription
            } else if !deliveredFirstPage {
                lecturesByTopic[key] = cachedLectures
                documentsByTopic[key] = cachedDocs
            } else {
                lastError = error.localizedDescription
            }
        }
    }

    private func fetchTopicHistoryPage(chatId: Int64, topicId: Int, fromMessageId: Int64) async throws -> [[String: Any]] {
        let request: [String: Any]
        if topicId == 0 {
            request = [
                "@type": "getChatHistory",
                "chat_id": chatId,
                "from_message_id": fromMessageId,
                "offset": 0,
                "limit": 100,
                "only_local": false
            ]
        } else {
            request = [
                "@type": "getForumTopicHistory",
                "chat_id": chatId,
                "forum_topic_id": topicId,
                "from_message_id": fromMessageId,
                "offset": 0,
                "limit": 100
            ]
        }
        let response = try await sendTDLibWithFloodGuard(request)
        return response["messages"] as? [[String: Any]] ?? []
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

        case "messageVideoNote":
            guard let vn = content["video_note"] as? [String: Any],
                  let file = vn["video"] as? [String: Any] else { return nil }
            fileObj = file
            fileName = "video_note_\(messageId).mp4"
            mimeType = "video/mp4"
            duration = (vn["duration"] as? NSNumber)?.intValue ?? 0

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
            caption: captionText,
            fileId: fileId,
            fileSizeBytes: fileSize,
            mimeType: mime.isEmpty ? "application/pdf" : mime,
            messageDate: messageDate,
            subjectName: subjectName
        )
    }

    private func hasVideoExtension(_ name: String) -> Bool {
        let ext = (name.split(separator: "?").first.map(String.init) ?? name)
            .split(separator: ".")
            .last?
            .lowercased() ?? ""
        return ["mp4", "m4v", "mov", "mkv", "webm", "avi", "mpeg", "mpg", "3gp"].contains(ext)
    }

    // MARK: - Snapshots & Thumbnails

    func cachedLecturesSnapshot() -> [TelegramLecture] {
        lecturesByTopic.values.flatMap { $0 }
    }

    func cachedDocumentsSnapshot() -> [TelegramStudyDocument] {
        documentsByTopic.values.flatMap { $0 }
    }

    func fetchThumbnailIfNeeded(fileId: Int?) async {
        guard let fileId, fileId > 0, thumbnailPaths[fileId] == nil else { return }
        coordinator.requestThumbnail(fileId: fileId) { [weak self] path in
            Task { @MainActor [weak self] in
                self?.thumbnailPaths[fileId] = path
            }
        }
    }

    // MARK: - Disk Metadata Cache

    private func persistTopics(chatId: Int64, topics: [TelegramForumTopic]) {
        let url = metaDir.appendingPathComponent("topics_\(chatId).json")
        if let data = try? JSONEncoder().encode(topics) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func readPersistedTopicsInfo(chatId: Int64) -> (topics: [TelegramForumTopic], modifiedAt: Date)? {
        let url = metaDir.appendingPathComponent("topics_\(chatId).json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modDate = attrs[.modificationDate] as? Date,
              let data = try? Data(contentsOf: url),
              let topics = try? JSONDecoder().decode([TelegramForumTopic].self, from: data) else {
            return nil
        }
        return (topics, modDate)
    }

    private func persistTopicContent(chatId: Int64, topicId: Int, lectures: [TelegramLecture], docs: [TelegramStudyDocument]) {
        let lecURL = metaDir.appendingPathComponent("lectures_\(chatId)_\(topicId).json")
        let docURL = metaDir.appendingPathComponent("pdfs_\(chatId)_\(topicId).json")
        if let data = try? JSONEncoder().encode(lectures) {
            try? data.write(to: lecURL, options: .atomic)
        }
        if let data = try? JSONEncoder().encode(docs) {
            try? data.write(to: docURL, options: .atomic)
        }
    }

    private func persistDiscoveredSources(_ items: [TelegramSourceCandidate]) {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: discoveredSourcesURL, options: .atomic)
        }
    }

    private func warmDiskCache() {
        if let data = try? Data(contentsOf: discoveredSourcesURL),
           let cached = try? JSONDecoder().decode([TelegramSourceCandidate].self, from: data),
           !cached.isEmpty {
            sources = cached.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        guard let files = try? FileManager.default.contentsOfDirectory(at: metaDir, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files {
            let name = file.lastPathComponent
            if name.hasPrefix("topics_"), name.hasSuffix(".json") {
                let rawChat = name.dropFirst("topics_".count).dropLast(".json".count)
                if let chatId = Int64(rawChat),
                   let data = try? Data(contentsOf: file),
                   let parsed = try? JSONDecoder().decode([TelegramForumTopic].self, from: data),
                   !parsed.isEmpty {
                    topicsByChat[chatId] = parsed
                }
            } else if name.hasPrefix("lectures_"), name.hasSuffix(".json") {
                let rawKey = name.dropFirst("lectures_".count).dropLast(".json".count)
                let key = rawKey.replacingOccurrences(of: "_", with: ":")
                if let data = try? Data(contentsOf: file),
                   let parsed = try? JSONDecoder().decode([TelegramLecture].self, from: data) {
                    lecturesByTopic[key] = parsed
                }
            } else if name.hasPrefix("pdfs_"), name.hasSuffix(".json") {
                let rawKey = name.dropFirst("pdfs_".count).dropLast(".json".count)
                let key = rawKey.replacingOccurrences(of: "_", with: ":")
                if let data = try? Data(contentsOf: file),
                   let parsed = try? JSONDecoder().decode([TelegramStudyDocument].self, from: data) {
                    documentsByTopic[key] = parsed
                }
            }
        }
    }

    // MARK: - Flood Guard & Async TDLib Bridge

    /// Executes local TDLib DB/RAM queries (`getChats`, `getChat`, `getSupergroup`)
    /// without network pacing sleep, while still respecting and recording any 429 flood-wait.
    private func sendTDLibLocal(_ request: [String: Any]) async throws -> [String: Any] {
        let guardMgr = coordinator
        if guardMgr.isFloodWaiting() {
            let waitSec = guardMgr.remainingWaitSeconds()
            floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSec) * 1000
            throw TelegramLibraryError.tdlibError(code: 429, message: "Server cooling down. Please wait \(waitSec)s and retry.")
        }

        do {
            return try await sendTDLib(request)
        } catch let TelegramLibraryError.tdlibError(code, message) where code == 429 || message.uppercased().contains("FLOOD_WAIT") {
            let waitSeconds = guardMgr.recordErrorIfFloodWait(code: code, message: message) ?? 15
            floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSeconds) * 1000
            throw TelegramLibraryError.tdlibError(code: 429, message: "Server cooling down. Please retry in \(waitSeconds)s.")
        }
    }

    private func sendTDLibWithFloodGuard(_ request: [String: Any]) async throws -> [String: Any] {
        let guardMgr = coordinator
        if guardMgr.isFloodWaiting() {
            let waitSec = guardMgr.remainingWaitSeconds()
            floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSec) * 1000
            throw TelegramLibraryError.tdlibError(code: 429, message: "Server cooling down. Please wait \(waitSec)s and retry.")
        }

        let delayMs = guardMgr.reserveMetadataDelayMs()
        if delayMs > 0 {
            try await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
        }

        do {
            let resp = try await sendTDLib(request)
            guardMgr.recordSuccess()
            return resp
        } catch let TelegramLibraryError.tdlibError(code, message) where code == 429 || message.uppercased().contains("FLOOD_WAIT") {
            let waitSeconds = guardMgr.recordErrorIfFloodWait(code: code, message: message) ?? 15
            floodWaitUntilMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(waitSeconds) * 1000
            throw TelegramLibraryError.tdlibError(code: 429, message: "Server cooling down. Please retry in \(waitSeconds)s.")
        }
    }

    nonisolated func sendTDLib(_ request: [String: Any], clientOverride: TDLibClientProtocol? = nil) async throws -> [String: Any] {
        let targetClient = clientOverride ?? self.client
        let stateLock = NSLock()
        var capturedHandle: TDLibRequestHandle?
        var isCancelled = false
        var isCompleted = false

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                func finish(_ result: Result<[String: Any], Error>) {
                    stateLock.lock()
                    guard !isCompleted else {
                        stateLock.unlock()
                        return
                    }
                    isCompleted = true
                    stateLock.unlock()
                    continuation.resume(with: result)
                }

                stateLock.lock()
                let cancelledBeforeDispatch = isCancelled
                stateLock.unlock()
                guard !cancelledBeforeDispatch else {
                    finish(.failure(CancellationError()))
                    return
                }

                let handle = targetClient.sendRequest(request, timeoutSeconds: 20) { response in
                    if (response["@type"] as? String) == "error" {
                        let code = (response["code"] as? NSNumber)?.intValue ?? -1
                        let msg = response["message"] as? String ?? "Library server error"
                        finish(.failure(code == 499 ? CancellationError() : TelegramLibraryError.tdlibError(code: code, message: msg)))
                    } else {
                        finish(.success(response))
                    }
                }

                stateLock.lock()
                let cancelImmediately = isCancelled
                if !cancelImmediately && !isCompleted {
                    capturedHandle = handle
                }
                stateLock.unlock()
                if cancelImmediately {
                    handle?.cancel()
                }
            }
        } onCancel: {
            stateLock.lock()
            isCancelled = true
            let handle = capturedHandle
            stateLock.unlock()
            handle?.cancel()
        }
    }
}
