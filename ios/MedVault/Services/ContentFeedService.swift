import Foundation

@MainActor
final class ContentFeedService: ObservableObject {
    static let shared = ContentFeedService()

    @Published private(set) var items: [ContentFeedItem] = []
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncedAt: Date?
    @Published var lastError: String?

    private let manifestURL = URL(string: "https://raw.githubusercontent.com/i-m-zarvis/medvault-content/main/feeds/manifest.json")!
    private let baseFeedURL = URL(string: "https://raw.githubusercontent.com/i-m-zarvis/medvault-content/main/feeds/")!
    private let cacheURL: URL
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let lastSyncedAt = "medvault_content_last_synced"
        static let etagPrefix = "medvault_content_etag_"
        static let lastCatPrefix = "medvault_content_last_"
    }

    private struct ManifestResponse: Codable {
        let schemaVersion: Int
        let feeds: [FeedEntry]
    }

    private struct FeedEntry: Codable {
        let id: String
        let path: String
        let count: Int?
        let updatedAt: String?
    }

    private struct FeedPayload: Codable {
        let items: [RawFeedItem]?
    }

    private struct RawFeedItem: Codable {
        let id: String?
        let itemId: String?
        let title: String?
        let description: String?
        let summary: String?
        let url: String?
        let sourceName: String?
        let source: String?
        let tier: String?
        let publishedAt: String?
        let collectedAt: String?
    }

    private init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheURL = dir.appendingPathComponent("content_feed_cache.json")

        let ts = defaults.double(forKey: Keys.lastSyncedAt)
        if ts > 0 {
            self.lastSyncedAt = Date(timeIntervalSince1970: ts)
        }
        loadCache()
    }

    func items(for category: String) -> [ContentFeedItem] {
        if category == "all" {
            return items
        }
        return items.filter { $0.category == category }
    }

    func syncIfNeeded(force: Bool = false) async {
        if !force, let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < 6 * 3600, !items.isEmpty {
            return
        }
        await syncNow(force: force)
    }

    func syncNow(force: Bool = true) async {
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        do {
            let (data, response) = try await URLSession.shared.data(from: manifestURL)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let manifest = try JSONDecoder().decode(ManifestResponse.self, from: data)
            guard manifest.schemaVersion == 1 else {
                throw URLError(.cannotDecodeContentData)
            }

            var updatedItemsByCategory: [String: [ContentFeedItem]] = Dictionary(grouping: items, by: \.category)

            for feed in manifest.feeds {
                if !force && isCategoryFresh(feed.id) && !(updatedItemsByCategory[feed.id]?.isEmpty ?? true) {
                    continue
                }
                let cleanPath = feed.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let feedURL = baseFeedURL.appendingPathComponent(cleanPath)
                guard feedURL.scheme?.lowercased() == "https" else { continue }

                var request = URLRequest(url: feedURL)
                if !force, let etag = defaults.string(forKey: Keys.etagPrefix + feed.id) {
                    request.setValue(etag, forHTTPHeaderField: "If-None-Match")
                }

                let (feedData, feedResp) = try await URLSession.shared.data(for: request)
                guard let feedHttp = feedResp as? HTTPURLResponse else { continue }

                if feedHttp.statusCode == 304 {
                    defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastCatPrefix + feed.id)
                    continue
                }
                guard (200...299).contains(feedHttp.statusCode) else { continue }

                if let newEtag = feedHttp.value(forHTTPHeaderField: "ETag") {
                    defaults.set(newEtag, forKey: Keys.etagPrefix + feed.id)
                }

                let parsed = parseFeedItems(data: feedData, category: feed.id)
                updatedItemsByCategory[feed.id] = parsed
                defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastCatPrefix + feed.id)
            }

            let merged = updatedItemsByCategory.values
                .flatMap { $0 }
                .sorted { $0.publishedAt > $1.publishedAt }

            items = merged
            let now = Date()
            lastSyncedAt = now
            defaults.set(now.timeIntervalSince1970, forKey: Keys.lastSyncedAt)
            saveCache()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func isCategoryFresh(_ category: String) -> Bool {
        let last = defaults.double(forKey: Keys.lastCatPrefix + category)
        guard last > 0 else { return false }
        let age = Date().timeIntervalSince1970 - last
        switch category {
        case "exam-radar": return age < 15 * 60
        case "neet-pg", "mbbs-updates", "medical-news": return age < 30 * 60
        case "trending-medicine": return age < 120 * 60
        default: return age < 24 * 3600
        }
    }

    private func parseFeedItems(data: Data, category: String) -> [ContentFeedItem] {
        let rawList: [RawFeedItem]
        if let payload = try? JSONDecoder().decode(FeedPayload.self, from: data), let items = payload.items {
            rawList = items
        } else if let array = try? JSONDecoder().decode([RawFeedItem].self, from: data) {
            rawList = array
        } else {
            return []
        }

        return rawList.compactMap { raw in
            guard let urlStr = raw.url?.trimmingCharacters(in: .whitespacesAndNewlines),
                  urlStr.lowercased().hasPrefix("https://"),
                  let title = raw.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else {
                return nil
            }
            let itemId = raw.itemId ?? raw.id ?? String(urlStr.hashValue)
            return ContentFeedItem(
                category: category,
                itemId: itemId,
                title: title,
                description: raw.description ?? raw.summary ?? "",
                url: urlStr,
                sourceName: raw.sourceName ?? raw.source ?? "Medical Feed",
                tier: raw.tier ?? "standard",
                publishedAt: raw.publishedAt ?? "",
                collectedAt: raw.collectedAt ?? ""
            )
        }
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode([ContentFeedItem].self, from: data) else {
            return
        }
        items = decoded
    }

    private func saveCache() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }
}
