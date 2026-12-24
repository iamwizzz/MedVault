import SwiftUI

struct SpotlightSearchView: View {
    struct SearchResult: Identifiable {
        let id: String
        let kind: String
        let title: String
        let subtitle: String
        let icon: String
        let action: () -> Void
    }

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var results: [SearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }

        var list: [SearchResult] = []

        for lecture in TelegramLibraryRepository.shared.cachedLecturesSnapshot() where lecture.displayTitle.localizedCaseInsensitiveContains(q) {
            list.append(SearchResult(
                id: "lec:\(lecture.stableId)",
                kind: "Lecture",
                title: lecture.displayTitle,
                subtitle: lecture.subjectName.isEmpty ? "Telegram Lecture" : lecture.subjectName,
                icon: "play.circle.fill"
            ) {
                dismiss()
                PlayerManager.shared.open(lecture: lecture)
            })
        }

        for pdf in DownloadStore.shared.downloadedPDFs where pdf.title.localizedCaseInsensitiveContains(q) {
            list.append(SearchResult(
                id: "pdf:\(pdf.stableId)",
                kind: "Offline PDF",
                title: pdf.title,
                subtitle: pdf.subjectName,
                icon: "doc.richtext.fill"
            ) {
                // Handled via NavigationLink or sheet if needed
            })
        }

        for (stableId, tsList) in BookmarksStore.shared.timestampsByLecture {
            for ts in tsList where ts.title.localizedCaseInsensitiveContains(q) || ts.tag.localizedCaseInsensitiveContains(q) {
                list.append(SearchResult(
                    id: "ts:\(stableId):\(ts.id)",
                    kind: "Moment",
                    title: ts.title,
                    subtitle: "\(ts.tag) · \(ts.timeMs / 1000)s",
                    icon: "clock.fill"
                ) {
                    if let lecture = TelegramLibraryRepository.shared.cachedLecturesSnapshot().first(where: { $0.stableId == stableId }) {
                        dismiss()
                        PlayerManager.shared.open(lecture: lecture, seekToMs: ts.timeMs)
                    }
                })
            }
        }

        for task in PlannerDatabase.shared.tasks where task.title.localizedCaseInsensitiveContains(q) || task.subjectName.localizedCaseInsensitiveContains(q) {
            list.append(SearchResult(
                id: "task:\(task.id)",
                kind: "Planner Task",
                title: task.title,
                subtitle: task.subjectName.isEmpty ? task.status.label : "\(task.subjectName) · \(task.status.label)",
                icon: "checkmark.circle"
            ) {})
        }

        for mcq in QBankStore.shared.starterMcqs where mcq.question.localizedCaseInsensitiveContains(q) || mcq.subject.localizedCaseInsensitiveContains(q) {
            list.append(SearchResult(
                id: "mcq:\(mcq.id)",
                kind: "QBank MCQ",
                title: mcq.question,
                subtitle: mcq.subject,
                icon: "questionmark.circle.fill"
            ) {})
        }

        return Array(list.prefix(60))
    }

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).count < 2 {
                    Text("Type at least 2 characters to search lectures, PDFs, moments, planner tasks, and MCQs.")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else if results.isEmpty {
                    Text("No offline matches found for \"\(query)\".")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else {
                    ForEach(results) { item in
                        Button {
                            item.action()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.icon)
                                    .foregroundStyle(MedVaultTheme.accentPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                        .lineLimit(2)
                                    Text("\(item.kind) · \(item.subtitle)")
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Spotlight Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search MedVault")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
