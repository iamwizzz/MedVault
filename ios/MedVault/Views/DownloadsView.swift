import SwiftUI

struct DownloadsView: View {
    @StateObject private var store = DownloadStore.shared

    var body: some View {
        NavigationStack {
            List {
                let activeItems = Array(store.activeDownloads.values).sorted { $0.title < $1.title }
                if !activeItems.isEmpty {
                    Section("Downloading (\(activeItems.count))") {
                        ForEach(activeItems) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                    Spacer()
                                    Button("Cancel") {
                                        store.cancelDownload(stableId: item.stableId)
                                    }
                                    .font(.caption)
                                    .foregroundStyle(MedVaultTheme.accentRed)
                                }
                                ProgressView(value: item.progress)
                                    .tint(MedVaultTheme.accentPrimary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                if !store.downloadedLectures.isEmpty {
                    Section("Offline Lectures (\(store.downloadedLectures.count))") {
                        ForEach(store.downloadedLectures) { lecture in
                            NavigationLink {
                                TelegramVideoPlayerView(downloaded: lecture)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(lecture.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                    Text("Saved offline · \(lecture.mimeType)")
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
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
                        Text("No Offline Downloads")
                            .font(.headline)
                            .foregroundStyle(MedVaultTheme.textPrimary)
                        Text("Download lectures or PDF notes from the Library tab for offline playback and reading.")
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Downloads")
        }
    }
}
