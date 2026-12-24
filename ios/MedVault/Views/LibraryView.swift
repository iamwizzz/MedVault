import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var authManager: TelegramAuthManager
    @StateObject private var repository = TelegramLibraryRepository.shared
    @State private var selectedEdition: MedVaultEdition = .m
    @State private var showingSourcePicker = false

    var body: some View {
        NavigationStack {
            Group {
                if case .ready = authManager.state {
                    libraryContent
                } else {
                    TelegramAuthView()
                }
            }
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Library")
            .sheet(isPresented: $showingSourcePicker) {
                SourcePickerSheet(edition: selectedEdition)
            }
        }
    }

    private var libraryContent: some View {
        List {
            Section {
                Picker("Edition", selection: $selectedEdition) {
                    ForEach([MedVaultEdition.m, .p, .u, .revision, .notes, .qbank], id: \.self) { edition in
                        Text(edition.displayName).tag(edition)
                    }
                }
                .pickerStyle(.menu)

                if let bound = repository.selectedSourcesByEdition[selectedEdition] {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bound.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(MedVaultTheme.textPrimary)
                            if let username = bound.username, !username.isEmpty {
                                Text("@\(username)")
                                    .font(.caption)
                                    .foregroundStyle(MedVaultTheme.textSecondary)
                            }
                        }
                        Spacer()
                        Button("Change") {
                            showingSourcePicker = true
                        }
                        .font(.subheadline.weight(.medium))
                    }
                } else {
                    Button {
                        showingSourcePicker = true
                    } label: {
                        Label("Select Telegram Forum Source", systemImage: "plus.circle.fill")
                            .foregroundStyle(MedVaultTheme.accentPrimary)
                    }
                }
            } header: {
                Text("Source Edition")
            }

            if let bound = repository.selectedSourcesByEdition[selectedEdition] {
                let topics = repository.topicsByChat[bound.chatId] ?? []
                Section {
                    if topics.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading topics...")
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        }
                        .task(id: bound.chatId) {
                            await repository.loadTopics(for: bound.chatId)
                        }
                    } else {
                        ForEach(topics) { topic in
                            NavigationLink {
                                TopicContentView(chatId: bound.chatId, topic: topic)
                            } label: {
                                HStack {
                                    Image(systemName: topic.isGeneral ? "tray.full.fill" : "folder.fill")
                                        .foregroundStyle(MedVaultTheme.accentPrimary)
                                    Text(topic.name)
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Subjects / Topics")
                        Spacer()
                        Button("Refresh") {
                            Task {
                                await repository.loadTopics(for: bound.chatId)
                            }
                        }
                        .font(.caption)
                    }
                }
            }

            if let error = repository.lastError {
                Section {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.accentRed)
                }
            }

            Section {
                Button("Log Out of Telegram", role: .destructive) {
                    authManager.logOut()
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

private struct SourcePickerSheet: View {
    let edition: MedVaultEdition
    @Environment(\.dismiss) private var dismiss
    @StateObject private var repository = TelegramLibraryRepository.shared

    var body: some View {
        NavigationStack {
            List {
                if repository.isLoadingSources {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Scanning Telegram forum groups...")
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    }
                } else if repository.sources.isEmpty {
                    Text("No forum supergroups found. Join a Telegram forum group and tap Refresh.")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else {
                    ForEach(repository.sources) { source in
                        Button {
                            repository.selectSource(source, for: edition)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.title)
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                    if let username = source.username, !username.isEmpty {
                                        Text("@\(username)")
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                                Spacer()
                                if repository.selectedSourcesByEdition[edition]?.chatId == source.chatId {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(MedVaultTheme.accentPrimary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(edition.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh") {
                        Task { await repository.refreshSources() }
                    }
                }
            }
            .task {
                if repository.sources.isEmpty {
                    await repository.refreshSources()
                }
            }
        }
    }
}

private struct TopicContentView: View {
    let chatId: Int64
    let topic: TelegramForumTopic

    @StateObject private var repository = TelegramLibraryRepository.shared
    @StateObject private var downloads = DownloadStore.shared
    @State private var isLoading = false

    private var topicKey: String { "\(chatId):\(topic.topicId)" }

    var body: some View {
        let lectures = repository.lecturesByTopic[topicKey] ?? []
        let documents = repository.documentsByTopic[topicKey] ?? []

        List {
            if isLoading && lectures.isEmpty && documents.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading lectures and notes...")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            }

            if !lectures.isEmpty {
                Section("Video Lectures (\(lectures.count))") {
                    ForEach(lectures) { lecture in
                        let localPath = downloads.localLecturePath(for: lecture.stableId)
                        HStack(spacing: 12) {
                            NavigationLink {
                                TelegramVideoPlayerView(lecture: lecture, localFilePath: localPath)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(lecture.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                    Text(lectureSubtitle(lecture, isOffline: localPath != nil))
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                            }

                            downloadButton(for: lecture, localPath: localPath)
                        }
                    }
                }
            }

            if !documents.isEmpty {
                Section("PDF Notes (\(documents.count))") {
                    ForEach(documents) { doc in
                        let localPath = downloads.localPDFPath(for: doc.stableId)
                        HStack(spacing: 12) {
                            NavigationLink {
                                TelegramPDFViewerView(studyDocument: doc, localFilePath: localPath)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(doc.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                    Text(localPath != nil ? "Offline PDF ready" : formatBytes(doc.fileSizeBytes))
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                            }

                            pdfDownloadButton(for: doc, localPath: localPath)
                        }
                    }
                }
            }

            if !isLoading && lectures.isEmpty && documents.isEmpty {
                Text("No video lectures or PDF notes found in this topic.")
                    .font(.subheadline)
                    .foregroundStyle(MedVaultTheme.textSecondary)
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

    @ViewBuilder
    private func downloadButton(for lecture: TelegramLecture, localPath: String?) -> some View {
        if localPath != nil {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(MedVaultTheme.accentGreen)
        } else if let active = downloads.activeDownloads[lecture.stableId] {
            Button {
                downloads.cancelDownload(stableId: lecture.stableId)
            } label: {
                Text("\(Int(active.progress * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(MedVaultTheme.accentAmber)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                downloads.downloadLecture(lecture)
            } label: {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(MedVaultTheme.accentPrimary)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func pdfDownloadButton(for doc: TelegramStudyDocument, localPath: String?) -> some View {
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

    private func lectureSubtitle(_ lecture: TelegramLecture, isOffline: Bool) -> String {
        var parts: [String] = []
        if lecture.durationSeconds > 0 {
            let mins = lecture.durationSeconds / 60
            let secs = lecture.durationSeconds % 60
            parts.append(String(format: "%d:%02d", mins, secs))
        }
        if lecture.fileSizeBytes > 0 {
            parts.append(formatBytes(lecture.fileSizeBytes))
        }
        if isOffline {
            parts.append("Offline")
        }
        return parts.joined(separator: " · ")
    }

    private func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
