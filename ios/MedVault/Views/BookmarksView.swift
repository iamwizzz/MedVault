import SwiftUI

struct BookmarksView: View {
    @StateObject private var bookmarks = BookmarksStore.shared
    @StateObject private var settings = AppSettingsStore.shared
    @StateObject private var repository = TelegramLibraryRepository.shared
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            let moments = bookmarks.allMoments()
            Picker("Bookmarks", selection: $tab) {
                Text("Saved (\(bookmarks.bookmarks.count))").tag(0)
                Text("Pages (\(settings.pdfPageBookmarks.count))").tag(1)
                Text("Moments (\(moments.count))").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(16)

            List {
                if tab == 0 {
                    if bookmarks.bookmarks.isEmpty {
                        Text("No saved lectures or PDFs yet.")
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        ForEach(bookmarks.bookmarks) { bm in
                            Button {
                                openSavedBookmark(bm)
                            } label: {
                                HStack {
                                    Image(systemName: bm.type == "pdf" ? "doc.richtext.fill" : "play.circle.fill")
                                        .foregroundStyle(bm.type == "pdf" ? MedVaultTheme.accentGreen : MedVaultTheme.accentPrimary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bm.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                        Text("\(bm.edition) · \(bm.type.uppercased())")
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { indices in
                            for index in indices {
                                bookmarks.removeBookmark(bookmarks.bookmarks[index])
                            }
                        }
                    }
                } else if tab == 1 {
                    if settings.pdfPageBookmarks.isEmpty {
                        Text("No bookmarked PDF pages yet.")
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        ForEach(settings.pdfPageBookmarks) { pageBm in
                            NavigationLink {
                                TelegramPDFViewerView(
                                    title: pageBm.docTitle,
                                    stableId: pageBm.docKey,
                                    localFilePath: pageBm.filePath
                                )
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pageBm.docTitle)
                                        .font(.subheadline.weight(.medium))
                                    Text("Page \(pageBm.pageIndex + 1)")
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.accentPrimary)
                                }
                            }
                        }
                        .onDelete { indices in
                            for index in indices {
                                settings.removePdfPageBookmark(settings.pdfPageBookmarks[index])
                            }
                        }
                    }
                } else {
                    if moments.isEmpty {
                        Text("No lecture timestamps saved yet.")
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        ForEach(Array(moments.enumerated()), id: \.offset) { _, entry in
                            Button {
                                if let lecture = repository.cachedLecturesSnapshot().first(where: { $0.stableId == entry.lectureStableId }) {
                                    PlayerManager.shared.open(lecture: lecture, seekToMs: entry.timestamp.timeMs)
                                }
                            } label: {
                                HStack {
                                    Text(formatMs(entry.timestamp.timeMs))
                                        .font(.caption.monospacedDigit().bold())
                                        .foregroundStyle(MedVaultTheme.accentPrimary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.timestamp.title)
                                            .font(.subheadline)
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                        Text(entry.timestamp.tag)
                                            .font(.caption2)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle("Bookmarks")
    }

    private func openSavedBookmark(_ bm: MedVaultBookmark) {
        let stableId = "\(bm.chatId):\(bm.topicId):\(bm.messageId)"
        if let lecture = repository.cachedLecturesSnapshot().first(where: { $0.stableId == stableId }) {
            PlayerManager.shared.open(lecture: lecture)
        } else if let offline = DownloadStore.shared.downloadedLectures.first(where: { $0.fileId == stableId }) {
            PlayerManager.shared.open(downloaded: offline)
        }
    }

    private func formatMs(_ ms: Int64) -> String {
        let sec = max(0, Int(ms / 1000))
        return String(format: "%02d:%02d", sec / 60, sec % 60)
    }
}
