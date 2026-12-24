import SwiftUI

struct DocumentLibraryView: View {
    enum Mode {
        case qbank
        case notes
    }

    let mode: Mode

    @EnvironmentObject private var authManager: TelegramAuthManager
    @StateObject private var repository = TelegramLibraryRepository.shared
    @StateObject private var settings = AppSettingsStore.shared
    @State private var searchText = ""

    private var targetEdition: MedVaultEdition {
        switch mode {
        case .qbank: return settings.activeEdition.qbankEdition
        case .notes: return .notes
        }
    }

    var body: some View {
        Group {
            if case .ready = authManager.state {
                content
            } else {
                TelegramAuthView()
            }
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(mode == .qbank ? "QBank Vault" : "Notes Vault")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if mode == .qbank {
                    NavigationLink("Practice") {
                        QBankPracticeView(dailyMode: false)
                    }
                    .font(.subheadline.weight(.semibold))
                } else {
                    NavigationLink("Slide Notes") {
                        LectureImageNotesGalleryView()
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let bound = repository.selectedSourcesByEdition[targetEdition] {
            let topics = (repository.topicsByChat[bound.chatId] ?? []).filter {
                searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText)
            }
            List {
                if mode == .qbank {
                    Section {
                        NavigationLink {
                            QBankPracticeView(dailyMode: false)
                        } label: {
                            HStack {
                                Image(systemName: "bolt.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(MedVaultTheme.accentAmber)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Interactive MCQ Practice")
                                        .font(.subheadline.weight(.semibold))
                                    Text("Tutor & Timed modes · Mistakes & Bookmarks")
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                            }
                        }
                    }
                }

                Section("Subjects (\(topics.count))") {
                    if topics.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading subjects...")
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        }
                        .task(id: bound.chatId) {
                            await repository.loadTopics(for: bound.chatId, isForum: bound.isForum)
                        }
                    } else {
                        ForEach(topics) { topic in
                            NavigationLink {
                                TopicDocumentsView(chatId: bound.chatId, topic: topic, edition: targetEdition)
                            } label: {
                                HStack {
                                    Image(systemName: "doc.on.doc.fill")
                                        .foregroundStyle(MedVaultTheme.accentGreen)
                                    Text(topic.name)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .searchable(text: $searchText, prompt: "Search subjects")
            .refreshable {
                await repository.loadTopics(for: bound.chatId, isForum: bound.isForum, forceRefresh: true)
            }
        } else {
            List {
                if mode == .qbank {
                    Section("Interactive QBank") {
                        NavigationLink {
                            QBankPracticeView(dailyMode: false)
                        } label: {
                            Label("Start MCQ Practice", systemImage: "bolt.circle.fill")
                                .foregroundStyle(MedVaultTheme.accentAmber)
                        }
                        NavigationLink {
                            QBankPracticeView(dailyMode: true)
                        } label: {
                            Label("Daily Dose", systemImage: "flame.fill")
                                .foregroundStyle(MedVaultTheme.accentPrimary)
                        }
                    }
                } else {
                    Section("Captured Notes") {
                        NavigationLink {
                            LectureImageNotesGalleryView()
                        } label: {
                            Label("Slide Notes Gallery", systemImage: "photo.on.rectangle.angled")
                        }
                    }
                }

                Section("Study PDFs") {
                    Text("No library source bound for \(targetEdition.displayName). Bind one in Settings → Library Sources.")
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }
}

private struct TopicDocumentsView: View {
    let chatId: Int64
    let topic: TelegramForumTopic
    let edition: MedVaultEdition

    @StateObject private var repository = TelegramLibraryRepository.shared
    @StateObject private var downloads = DownloadStore.shared
    @StateObject private var bookmarks = BookmarksStore.shared
    @State private var isLoading = false

    private var topicKey: String { "\(chatId):\(topic.topicId)" }

    var body: some View {
        let documents = repository.documentsByTopic[topicKey] ?? []

        List {
            if isLoading && documents.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading PDFs...")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            } else if documents.isEmpty {
                Text("No PDF documents in this topic.")
                    .foregroundStyle(MedVaultTheme.textSecondary)
            } else {
                ForEach(documents) { doc in
                    let localPath = downloads.localPDFPath(for: doc.stableId)
                    let isSaved = bookmarks.isBookmarked(type: "pdf", stableId: doc.stableId)

                    HStack(spacing: 12) {
                        NavigationLink {
                            TelegramPDFViewerView(studyDocument: doc, localFilePath: localPath)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(doc.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(MedVaultTheme.textPrimary)
                                Text(localPath != nil ? "Offline PDF ready" : ByteCountFormatter.string(fromByteCount: doc.fileSizeBytes, countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(MedVaultTheme.textSecondary)
                            }
                        }

                        Button {
                            bookmarks.toggleBookmark(
                                type: "pdf",
                                stableId: doc.stableId,
                                title: doc.title,
                                edition: edition.rawValue,
                                chatId: doc.chatId,
                                topicId: doc.topicId,
                                messageId: doc.messageId
                            )
                        } label: {
                            Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                                .foregroundStyle(isSaved ? MedVaultTheme.accentAmber : MedVaultTheme.textTertiary)
                        }
                        .buttonStyle(.plain)

                        if localPath != nil {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(MedVaultTheme.accentGreen)
                        } else if let active = downloads.activeDownloads[doc.stableId] {
                            Button {
                                downloads.cancelDownload(stableId: doc.stableId)
                            } label: {
                                Text("\(Int(active.progress * 100))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(MedVaultTheme.accentAmber)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                downloads.downloadPDF(doc)
                            } label: {
                                Image(systemName: "arrow.down.circle")
                                    .foregroundStyle(MedVaultTheme.accentPrimary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(topic.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            await repository.loadTopicContent(chatId: chatId, topicId: topic.topicId, subjectName: topic.name)
            isLoading = false
        }
    }
}
