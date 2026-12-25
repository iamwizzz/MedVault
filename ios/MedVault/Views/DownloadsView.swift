import SwiftUI
import UniformTypeIdentifiers

struct DownloadsView: View {
    @ObservedObject private var store = DownloadStore.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @State private var showingImporter = false
    @State private var selectionMode = false
    @State private var selectedIds: Set<String> = []
    @State private var showingClearWatchedConfirm = false

    private var completedIds: Set<String> {
        Set(watchHistory.records.values.filter(\.completed).map(\.fileId))
    }

    private var watchedOfflineCount: Int {
        store.downloadedLectures.filter { completedIds.contains($0.fileId) }.count
    }

    var body: some View {
        NavigationStack {
            List {
                storageCard

                let activeItems = Array(store.activeDownloads.values).sorted { $0.title < $1.title }
                if !activeItems.isEmpty {
                    Section("Download Queue (\(activeItems.count))") {
                        ForEach(activeItems) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                    Spacer()
                                    if item.status == .downloading {
                                        Button("Pause") { store.pauseDownload(stableId: item.stableId) }
                                            .font(.caption)
                                    } else {
                                        Button("Resume") { store.resumeDownload(stableId: item.stableId) }
                                            .font(.caption)
                                    }
                                    Button("Cancel", role: .destructive) {
                                        store.cancelDownload(stableId: item.stableId)
                                    }
                                    .font(.caption)
                                }
                                ProgressView(value: item.progress)
                                    .tint(item.status == .paused ? MedVaultTheme.accentAmber : MedVaultTheme.accentPrimary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                if !store.downloadedLectures.isEmpty {
                    Section("Offline Lectures (\(store.downloadedLectures.count))") {
                        ForEach(store.downloadedLectures) { lecture in
                            HStack {
                                if selectionMode {
                                    Button {
                                        toggleSelection(lecture.fileId)
                                    } label: {
                                        Image(systemName: selectedIds.contains(lecture.fileId) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(MedVaultTheme.accentPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }

                                Button {
                                    if selectionMode {
                                        toggleSelection(lecture.fileId)
                                    } else {
                                        PlayerManager.shared.open(downloaded: lecture)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(lecture.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                        HStack(spacing: 6) {
                                            Text(lecture.source.uppercased())
                                            if completedIds.contains(lecture.fileId) {
                                                Text("· Watched")
                                                    .foregroundStyle(MedVaultTheme.accentGreen)
                                            }
                                        }
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .onDelete { indices in
                            for index in indices {
                                store.deleteLecture(store.downloadedLectures[index])
                            }
                        }
                    }
                }

                if !store.downloadedPDFs.isEmpty {
                    Section("Offline PDF Notes (\(store.downloadedPDFs.count))") {
                        ForEach(store.downloadedPDFs) { pdf in
                            HStack {
                                if selectionMode {
                                    Button {
                                        toggleSelection(pdf.stableId)
                                    } label: {
                                        Image(systemName: selectedIds.contains(pdf.stableId) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(MedVaultTheme.accentPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }

                                NavigationLink {
                                    TelegramPDFViewerView(
                                        title: pdf.title,
                                        stableId: pdf.stableId,
                                        localFilePath: pdf.localPath
                                    )
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pdf.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                        Text(pdf.subjectName.isEmpty ? "Offline PDF" : pdf.subjectName)
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                            }
                        }
                        .onDelete { indices in
                            for index in indices {
                                store.deletePDF(store.downloadedPDFs[index])
                            }
                        }
                    }
                }

                if activeItems.isEmpty && store.downloadedLectures.isEmpty && store.downloadedPDFs.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 40))
                            .foregroundStyle(MedVaultTheme.accentPrimary)
                        Text("Offline Vault Empty")
                            .font(.headline)
                        Text("Download lectures/PDFs from Library or tap Import to add local videos & PDFs.")
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle(selectionMode ? "\(selectedIds.count) selected" : "Offline Vault")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if selectionMode {
                        Button("Delete", role: .destructive) {
                            deleteSelected()
                        }
                        .disabled(selectedIds.isEmpty)
                    } else {
                        Button("Import") {
                            showingImporter = true
                        }
                    }
                    Button(selectionMode ? "Done" : "Select") {
                        selectionMode.toggle()
                        if !selectionMode { selectedIds.removeAll() }
                    }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.pdf, .movie, .mpeg4Movie],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    for url in urls {
                        store.importLocalFile(from: url)
                    }
                }
            }
            .alert("Clear \(watchedOfflineCount) watched downloads?", isPresented: $showingClearWatchedConfirm) {
                Button("Clear", role: .destructive) {
                    _ = store.clearWatchedLectures(completedIds: completedIds)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This deletes offline video files you have already completed. Watch history and timestamps are preserved.")
            }
        }
    }

    private var storageCard: some View {
        let videoBytes = store.totalVideoBytes()
        let pdfBytes = store.totalPDFBytes()
        let totalBytes = videoBytes + pdfBytes

        return Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Offline Storage")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                        .font(.subheadline.bold())
                        .foregroundStyle(MedVaultTheme.accentPrimary)
                }
                HStack(spacing: 12) {
                    Text("Videos: \(ByteCountFormatter.string(fromByteCount: videoBytes, countStyle: .file))")
                    Text("PDFs: \(ByteCountFormatter.string(fromByteCount: pdfBytes, countStyle: .file))")
                }
                .font(.caption)
                .foregroundStyle(MedVaultTheme.textSecondary)

                if watchedOfflineCount > 0 {
                    Button("Clear watched (\(watchedOfflineCount))") {
                        showingClearWatchedConfirm = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.accentRed)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    private func deleteSelected() {
        for lec in store.downloadedLectures where selectedIds.contains(lec.fileId) {
            store.deleteLecture(lec)
        }
        for pdf in store.downloadedPDFs where selectedIds.contains(pdf.stableId) {
            store.deletePDF(pdf)
        }
        selectedIds.removeAll()
        selectionMode = false
    }
}
