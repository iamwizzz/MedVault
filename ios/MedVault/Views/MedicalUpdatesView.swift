import SwiftUI

struct MedicalUpdatesView: View {
    @StateObject private var feed = ContentFeedService.shared
    @State private var selectedCategory = "all"

    private let categories: [(id: String, title: String)] = [
        ("all", "All"),
        ("exam-radar", "Exam Radar"),
        ("neet-pg", "NEET PG"),
        ("mbbs-updates", "MBBS"),
        ("trending-medicine", "Trending"),
        ("medical-news", "Medical News")
    ]

    var body: some View {
        List {
            Section {
                HStack {
                    if let synced = feed.lastSyncedAt {
                        Text("Cached · \(synced.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        Text("Offline-ready · No feed cached yet")
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    }
                    Spacer()
                    if feed.isSyncing {
                        ProgressView()
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.id) { cat in
                            Button(cat.title) {
                                selectedCategory = cat.id
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(selectedCategory == cat.id ? MedVaultTheme.accentPrimary : MedVaultTheme.bgSurfaceSecondary)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }
                    }
                }
            }

            let items = feed.items(for: selectedCategory)
            if items.isEmpty {
                Text("Pull to refresh to sync the latest medical & exam updates.")
                    .font(.subheadline)
                    .foregroundStyle(MedVaultTheme.textSecondary)
            } else {
                ForEach(items) { item in
                    if let url = URL(string: item.url) {
                        Link(destination: url) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.sourceName.uppercased())
                                    .font(.caption2.bold())
                                    .foregroundStyle(MedVaultTheme.accentPrimary)
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(MedVaultTheme.textPrimary)
                                if !item.description.isEmpty {
                                    Text(item.description)
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle("Medical Updates")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await feed.syncNow(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .refreshable {
            await feed.syncNow(force: true)
        }
        .task {
            await feed.syncIfNeeded(force: false)
        }
    }
}
