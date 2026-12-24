import Foundation
import SwiftUI

@MainActor
final class AppSettingsStore: ObservableObject {
    static let shared = AppSettingsStore()

    @Published var displayName: String {
        didSet { defaults.set(displayName, forKey: Keys.displayName) }
    }
    @Published var profilePhotoPath: String {
        didSet { defaults.set(profilePhotoPath, forKey: Keys.profilePhotoPath) }
    }
    @Published var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.onboardingComplete) }
    }
    @Published var activeEdition: MedVaultEdition {
        didSet { defaults.set(activeEdition.rawValue, forKey: Keys.activeEdition) }
    }
    @Published var playbackSpeed: Float {
        didSet { defaults.set(playbackSpeed, forKey: Keys.playbackSpeed) }
    }
    @Published var autoPlayNext: Bool {
        didSet { defaults.set(autoPlayNext, forKey: Keys.autoPlayNext) }
    }
    @Published var pdfDarkTint: Bool {
        didSet { defaults.set(pdfDarkTint, forKey: Keys.pdfDarkTint) }
    }
    @Published private(set) var pinnedSubjects: Set<String> = []
    @Published private(set) var pdfPageBookmarks: [PdfPageBookmark] = []

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let displayName = "medvault_profile_display_name"
        static let profilePhotoPath = "medvault_profile_photo_path"
        static let onboardingComplete = "medvault_has_completed_onboarding"
        static let activeEdition = "medvault_active_edition"
        static let playbackSpeed = "medvault_playback_speed"
        static let autoPlayNext = "medvault_auto_play_next"
        static let pdfDarkTint = "medvault_pdf_dark_tint"
        static let pinnedSubjects = "medvault_pinned_lecture_subjects"
        static let pdfPageBookmarks = "medvault_pdf_page_bookmarks"
        static let pdfLastPagePrefix = "medvault_pdf_last_page:"
    }

    private init() {
        let name = defaults.string(forKey: Keys.displayName) ?? ""
        self.displayName = name
        self.profilePhotoPath = defaults.string(forKey: Keys.profilePhotoPath) ?? ""
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.onboardingComplete) || !name.trimmingCharacters(in: .whitespaces).isEmpty

        let rawEd = defaults.string(forKey: Keys.activeEdition) ?? MedVaultEdition.m.rawValue
        self.activeEdition = MedVaultEdition(rawValue: rawEd) ?? .m

        let savedSpeed = defaults.float(forKey: Keys.playbackSpeed)
        self.playbackSpeed = savedSpeed > 0 ? savedSpeed : 1.0
        self.autoPlayNext = defaults.object(forKey: Keys.autoPlayNext) as? Bool ?? true
        self.pdfDarkTint = defaults.bool(forKey: Keys.pdfDarkTint)

        if let pinned = defaults.array(forKey: Keys.pinnedSubjects) as? [String] {
            self.pinnedSubjects = Set(pinned)
        }
        if let data = defaults.data(forKey: Keys.pdfPageBookmarks),
           let decoded = try? JSONDecoder().decode([PdfPageBookmark].self, from: data) {
            self.pdfPageBookmarks = decoded
        }
    }

    // MARK: - Pinned Subjects

    func pinKey(edition: MedVaultEdition, chatId: Int64, topicId: Int) -> String {
        "\(edition.rawValue):\(chatId):\(topicId)"
    }

    func isSubjectPinned(edition: MedVaultEdition, chatId: Int64, topicId: Int) -> Bool {
        pinnedSubjects.contains(pinKey(edition: edition, chatId: chatId, topicId: topicId))
    }

    func toggleSubjectPin(edition: MedVaultEdition, chatId: Int64, topicId: Int) {
        let key = pinKey(edition: edition, chatId: chatId, topicId: topicId)
        if pinnedSubjects.contains(key) {
            pinnedSubjects.remove(key)
        } else {
            pinnedSubjects.insert(key)
        }
        defaults.set(Array(pinnedSubjects), forKey: Keys.pinnedSubjects)
    }

    // MARK: - PDF Reader State

    func lastPdfPage(for docKey: String) -> Int {
        defaults.integer(forKey: Keys.pdfLastPagePrefix + docKey)
    }

    func setLastPdfPage(_ page: Int, for docKey: String) {
        defaults.set(page, forKey: Keys.pdfLastPagePrefix + docKey)
    }

    func allLastPdfPages() -> [String: Int] {
        var result: [String: Int] = [:]
        for (key, value) in defaults.dictionaryRepresentation() {
            if key.hasPrefix(Keys.pdfLastPagePrefix), let page = value as? Int {
                let docKey = String(key.dropFirst(Keys.pdfLastPagePrefix.count))
                result[docKey] = page
            }
        }
        return result
    }

    func isPageBookmarked(docKey: String, pageIndex: Int) -> Bool {
        pdfPageBookmarks.contains { $0.docKey == docKey && $0.pageIndex == pageIndex }
    }

    func togglePdfPageBookmark(docKey: String, docTitle: String, filePath: String, pageIndex: Int, note: String = "") {
        if let idx = pdfPageBookmarks.firstIndex(where: { $0.docKey == docKey && $0.pageIndex == pageIndex }) {
            pdfPageBookmarks.remove(at: idx)
        } else {
            pdfPageBookmarks.insert(
                PdfPageBookmark(
                    docKey: docKey,
                    docTitle: docTitle,
                    filePath: filePath,
                    pageIndex: pageIndex,
                    note: note,
                    createdAt: Int64(Date().timeIntervalSince1970 * 1000)
                ),
                at: 0
            )
        }
        savePdfPageBookmarks()
    }

    func removePdfPageBookmark(_ bookmark: PdfPageBookmark) {
        pdfPageBookmarks.removeAll { $0.id == bookmark.id }
        savePdfPageBookmarks()
    }

    func replacePdfReaderState(darkTint: Bool, lastPages: [String: Int], bookmarks: [PdfPageBookmark]) {
        pdfDarkTint = darkTint
        for (docKey, page) in lastPages {
            setLastPdfPage(page, for: docKey)
        }
        pdfPageBookmarks = bookmarks
        savePdfPageBookmarks()
    }

    private func savePdfPageBookmarks() {
        if let data = try? JSONEncoder().encode(pdfPageBookmarks) {
            defaults.set(data, forKey: Keys.pdfPageBookmarks)
        }
    }
}
