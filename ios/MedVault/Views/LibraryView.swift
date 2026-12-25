import SwiftUI

struct LibraryView: View {
    var fixedEdition: MedVaultEdition? = nil

    @EnvironmentObject private var authManager: TelegramAuthManager
    @ObservedObject private var repository = TelegramLibraryRepository.shared
    @ObservedObject private var settings = AppSettingsStore.shared
    @State private var searchText = ""

    private var activeEdition: MedVaultEdition {
        fixedEdition ?? settings.activeEdition
    }

    var body: some View {
        Group {
            if case .ready = authManager.state {
                libraryContent
            } else {
                TelegramAuthView()
            }
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(fixedEdition == .revision ? "Rapid Revision" : "Video Library")
        .toolbar {
            if fixedEdition == nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(MedVaultEdition.primaryEditions, id: \.self) { edition in
                            Button {
                                settings.activeEdition = edition
                            } label: {
                                HStack {
                                    Text(edition.displayName)
                                    if settings.activeEdition == edition {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Text(settings.activeEdition.rawValue)
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(MedVaultTheme.bgSurfaceSecondary)
                            .clipShape(Capsule())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        if let bound = repository.selectedSourcesByEdition[activeEdition] {
            let topics = sortedAndFilteredTopics(for: bound.chatId)
            List {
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
                    if let error = repository.lastError {
                        Section { Text(error).font(.caption).foregroundStyle(MedVaultTheme.accentAmber) }
                    }
                    ForEach(topics) { topic in
                        let isPinned = settings.isSubjectPinned(edition: activeEdition, chatId: bound.chatId, topicId: topic.topicId)
                        HStack(spacing: 8) {
                            NavigationLink {
                                TopicLecturesView(chatId: bound.chatId, topic: topic, edition: activeEdition)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isPinned ? "pin.fill" : (topic.isGeneral ? "tray.full.fill" : "folder.fill"))
                                        .foregroundStyle(isPinned ? MedVaultTheme.accentAmber : MedVaultTheme.accentPrimary)
                                    Text(topic.name)
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                }
                            }

                            Button {
                                settings.toggleSubjectPin(edition: activeEdition, chatId: bound.chatId, topicId: topic.topicId)
                            } label: {
                                Image(systemName: isPinned ? "pin.fill" : "pin")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isPinned ? MedVaultTheme.accentAmber : MedVaultTheme.textTertiary)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isPinned ? "Unpin subject" : "Pin subject")
                        }
                        .contextMenu {
                            Button {
                                settings.toggleSubjectPin(edition: activeEdition, chatId: bound.chatId, topicId: topic.topicId)
                            } label: {
                                Label(isPinned ? "Unpin Subject" : "Pin Subject", systemImage: isPinned ? "pin.slash" : "pin")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                settings.toggleSubjectPin(edition: activeEdition, chatId: bound.chatId, topicId: topic.topicId)
                            } label: {
                                Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
                            }
                            .tint(MedVaultTheme.accentAmber)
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
            VStack(spacing: 14) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 42))
                    .foregroundStyle(MedVaultTheme.accentPrimary)
                Text("No Source Bound for \(activeEdition.displayName)")
                    .font(.headline)
                Text("Configure your library sources in Settings → Library Sources.")
                    .font(.subheadline)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                NavigationLink("Open Settings") {
                    SettingsView()
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sortedAndFilteredTopics(for chatId: Int64) -> [TelegramForumTopic] {
        let raw = repository.topicsByChat[chatId] ?? []
        let filtered = searchText.trimmingCharacters(in: .whitespaces).isEmpty
            ? raw
            : raw.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        return filtered.sorted { lhs, rhs in
            let lPin = settings.isSubjectPinned(edition: activeEdition, chatId: chatId, topicId: lhs.topicId)
            let rPin = settings.isSubjectPinned(edition: activeEdition, chatId: chatId, topicId: rhs.topicId)
            if lPin != rPin { return lPin }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}

private struct TopicLecturesView: View {
    enum LectureFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case unwatched = "Unwatched"
        case inProgress = "In Progress"
        case completed = "Completed"
        case downloaded = "Downloaded"
        var id: String { rawValue }
    }

    let chatId: Int64
    let topic: TelegramForumTopic
    let edition: MedVaultEdition

    @ObservedObject private var repository = TelegramLibraryRepository.shared
    @ObservedObject private var downloads = DownloadStore.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @ObservedObject private var bookmarks = BookmarksStore.shared

    @State private var filter: LectureFilter = .all
    @State private var searchText = ""
    @State private var isLoading = false

    private var topicKey: String { "\(chatId):\(topic.topicId)" }

    var body: some View {
        let allLectures = repository.lecturesByTopic[topicKey] ?? []
        let filteredLectures = applyFilter(allLectures)
        let documents = repository.documentsByTopic[topicKey] ?? []

        List {
            Section {
                Picker("Filter", selection: $filter) {
                    ForEach(LectureFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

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

            if (isLoading || repository.loadingTopicKeys.contains(topicKey)) && allLectures.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading lectures...")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            } else if !isLoading && !repository.loadingTopicKeys.contains(topicKey) && allLectures.isEmpty && documents.isEmpty && repository.lastError == nil {
                Text("No lectures or PDFs found in this subject.")
                    .foregroundStyle(MedVaultTheme.textSecondary)
            }

            if !filteredLectures.isEmpty {
                Section("Lectures (\(filteredLectures.count))") {
                    ForEach(filteredLectures) { lecture in
                        let localPath = downloads.localLecturePath(for: lecture.stableId)
                        let record = watchHistory.record(for: lecture.stableId)
                        let isSaved = bookmarks.isBookmarked(type: "video", stableId: lecture.stableId)

                        HStack(spacing: 12) {
                            Button {
                                PlayerManager.shared.open(lecture: lecture, playlist: allLectures)
                            } label: {
                                HStack(spacing: 12) {
                                    thumbnailView(for: lecture)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(lecture.displayTitle)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                            .lineLimit(2)
                                        Text(lectureSubtitle(lecture, record: record, isOffline: localPath != nil))
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                        if let record, record.durationMs > 0 {
                                            ProgressView(value: min(max(Double(record.positionMs) / Double(record.durationMs), 0), 1))
                                                .tint(record.completed ? MedVaultTheme.accentGreen : MedVaultTheme.accentPrimary)
                                        }
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            Spacer(minLength: 4)

                            Button {
                                bookmarks.toggleBookmark(
                                    type: "video",
                                    stableId: lecture.stableId,
                                    title: lecture.displayTitle,
                                    edition: edition.rawValue,
                                    chatId: lecture.chatId,
                                    topicId: lecture.topicId,
                                    messageId: lecture.messageId
                                )
                            } label: {
                                Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                                    .foregroundStyle(isSaved ? MedVaultTheme.accentAmber : MedVaultTheme.textTertiary)
                            }
                            .buttonStyle(.plain)

                            downloadButton(for: lecture, localPath: localPath)
                        }
                    }
                }
            }

            if !documents.isEmpty && filter == .all {
                Section("PDF Notes (\(documents.count))") {
                    ForEach(documents) { doc in
                        let localPath = downloads.localPDFPath(for: doc.stableId)
                        NavigationLink {
                            TelegramPDFViewerView(studyDocument: doc, localFilePath: localPath)
                        } label: {
                            HStack {
                                Image(systemName: "doc.richtext.fill")
                                    .foregroundStyle(MedVaultTheme.accentGreen)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.title)
                                        .font(.subheadline.weight(.medium))
                                    Text(localPath != nil ? "Offline PDF" : ByteCountFormatter.string(fromByteCount: doc.fileSizeBytes, countStyle: .file))
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(topic.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Filter lectures")
        .task {
            isLoading = true
            await repository.loadTopicContent(chatId: chatId, topicId: topic.topicId, subjectName: topic.name)
            isLoading = false
        }
    }

    @ViewBuilder
    private func thumbnailView(for lecture: TelegramLecture) -> some View {
        if let thumbId = lecture.thumbnailFileId,
           let path = repository.thumbnailPaths[thumbId],
           let img = UIImage(contentsOfFile: path) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 76, height: 46)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(MedVaultTheme.bgSurfaceSecondary)
                .frame(width: 76, height: 46)
                .overlay(
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.accentPrimary)
                )
                .task(id: lecture.thumbnailFileId) {
                    await repository.fetchThumbnailIfNeeded(fileId: lecture.thumbnailFileId)
                }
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

    private func applyFilter(_ lectures: [TelegramLecture]) -> [TelegramLecture] {
        let queryFiltered = searchText.trimmingCharacters(in: .whitespaces).isEmpty
            ? lectures
            : lectures.filter { $0.displayTitle.localizedCaseInsensitiveContains(searchText) }

        switch filter {
        case .all:
            return queryFiltered
        case .unwatched:
            return queryFiltered.filter { watchHistory.record(for: $0.stableId) == nil }
        case .inProgress:
            return queryFiltered.filter {
                guard let r = watchHistory.record(for: $0.stableId) else { return false }
                return !r.completed && r.positionMs > 0
            }
        case .completed:
            return queryFiltered.filter { watchHistory.record(for: $0.stableId)?.completed == true }
        case .downloaded:
            return queryFiltered.filter { downloads.localLecturePath(for: $0.stableId) != nil }
        }
    }

    private func lectureSubtitle(_ lecture: TelegramLecture, record: WatchRecord?, isOffline: Bool) -> String {
        var parts: [String] = []
        if lecture.durationSeconds > 0 {
            parts.append(String(format: "%d:%02d", lecture.durationSeconds / 60, lecture.durationSeconds % 60))
        }
        if let record, record.durationMs > 0 {
            if record.completed {
                parts.append("Watched")
            } else {
                let pct = Int((Double(record.positionMs) / Double(record.durationMs)) * 100)
                parts.append("\(pct)%")
            }
        }
        if isOffline { parts.append("Offline") }
        return parts.joined(separator: " · ")
    }
}
