import SwiftUI

struct DocumentLibraryView: View {
    enum Mode {
        case qbank
        case notes
    }

    let mode: Mode

    @EnvironmentObject private var authManager: TelegramAuthManager
    @ObservedObject private var repository = TelegramLibraryRepository.shared
    @ObservedObject private var settings = AppSettingsStore.shared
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
            if mode == .notes {
                ToolbarItem(placement: .primaryAction) {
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
                if !topics.isEmpty, let error = repository.lastError {
                    Section {
                        Text(error).font(.caption).foregroundStyle(MedVaultTheme.accentAmber)
                    }
                }
                Section("Subjects (\(topics.count))") {
                    if topics.isEmpty {
                        if let error = repository.lastError {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(error).font(.caption).foregroundStyle(MedVaultTheme.accentRed)
                                Button("Retry") {
                                    Task { await repository.loadTopics(for: bound.chatId, isForum: bound.isForum, forceRefresh: true) }
                                }
                            }
                        } else if repository.loadingTopics.contains(bound.chatId) {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Loading subjects...")
                                    .foregroundStyle(MedVaultTheme.textSecondary)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("No subjects found in this source.")
                                    .foregroundStyle(MedVaultTheme.textSecondary)
                                Button("Refresh") {
                                    Task { await repository.loadTopics(for: bound.chatId, isForum: bound.isForum, forceRefresh: true) }
                                }
                            }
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
            .task(id: bound.chatId) {
                if (repository.topicsByChat[bound.chatId]?.isEmpty ?? true) && !repository.loadingTopics.contains(bound.chatId) {
                    await repository.loadTopics(for: bound.chatId, isForum: bound.isForum)
                }
            }
        } else {
            List {
                if mode == .notes {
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

    @ObservedObject private var repository = TelegramLibraryRepository.shared
    @ObservedObject private var downloads = DownloadStore.shared
    @ObservedObject private var bookmarks = BookmarksStore.shared
    @State private var isLoading = false

    private var topicKey: String { "\(chatId):\(topic.topicId)" }

    var body: some View {
        let documents = repository.documentsByTopic[topicKey] ?? []

        List {
            if let error = repository.lastError {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.caption).foregroundStyle(MedVaultTheme.accentRed)
                        Button("Retry") {
                            Task {
                                isLoading = true
                                await repository.loadTopicContent(chatId: chatId, topicId: topic.topicId, subjectName: topic.name, forceRefresh: true)
                                isLoading = false
                            }
                        }
                    }
                }
            }

            if (isLoading || repository.loadingTopicKeys.contains(topicKey)) && documents.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading PDFs...")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            } else if !isLoading && !repository.loadingTopicKeys.contains(topicKey) && documents.isEmpty {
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
