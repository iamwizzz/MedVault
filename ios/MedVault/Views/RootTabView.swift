import SwiftUI

struct RootTabView: View {
    @State private var selectedTab: MedVaultTab = .feed
    @EnvironmentObject private var authManager: TelegramAuthManager

    var body: some View {
        TabView(selection: $selectedTab) {
            FeedHomeView(selectedTab: $selectedTab)
                .tabItem {
                    Label(MedVaultTab.feed.title, systemImage: MedVaultTab.feed.systemImage)
                }
                .tag(MedVaultTab.feed)

            LibraryView()
                .tabItem {
                    Label(MedVaultTab.library.title, systemImage: MedVaultTab.library.systemImage)
                }
                .tag(MedVaultTab.library)

            PlannerView()
                .tabItem {
                    Label(MedVaultTab.planner.title, systemImage: MedVaultTab.planner.systemImage)
                }
                .tag(MedVaultTab.planner)

            DownloadsView()
                .tabItem {
                    Label(MedVaultTab.downloads.title, systemImage: MedVaultTab.downloads.systemImage)
                }
                .tag(MedVaultTab.downloads)
        }
        .tint(MedVaultTheme.accentPrimary)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
    }
}

// MARK: - Home / Feed Tab

private struct FeedHomeView: View {
    @Binding var selectedTab: MedVaultTab
    @EnvironmentObject private var authManager: TelegramAuthManager
    @StateObject private var planner = PlannerDatabase.shared
    @StateObject private var watchHistory = WatchHistoryStore.shared
    @StateObject private var downloads = DownloadStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusBanner

                    if let exam = planner.nextUpcomingExam {
                        nextExamBanner(exam)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("QUICK ACCESS")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MedVaultTheme.textSecondary)

                        HStack(spacing: 12) {
                            quickActionCard(
                                title: "Telegram Library",
                                subtitle: authManager.state.isReady ? "Browse topics" : "Sign in",
                                icon: "books.vertical.fill",
                                tint: MedVaultTheme.accentPrimary
                            ) {
                                selectedTab = .library
                            }

                            quickActionCard(
                                title: "Study Planner",
                                subtitle: "\(planner.tasks.filter { !$0.isCompleted }.count) pending",
                                icon: "calendar",
                                tint: MedVaultTheme.accentAmber
                            ) {
                                selectedTab = .planner
                            }
                        }

                        quickActionCard(
                            title: "Offline Downloads",
                            subtitle: "\(downloads.downloadedLectures.count) lectures · \(downloads.downloadedPDFs.count) PDFs",
                            icon: "arrow.down.circle.fill",
                            tint: MedVaultTheme.accentGreen
                        ) {
                            selectedTab = .downloads
                        }
                    }

                    let recent = watchHistory.recentRecords(limit: 5)
                    if !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("CONTINUE WATCHING")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MedVaultTheme.textSecondary)

                            ForEach(recent) { record in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                            .lineLimit(1)
                                        let pct = record.durationMs > 0
                                            ? Int((Double(record.positionMs) / Double(record.durationMs)) * 100)
                                            : 0
                                        Text(record.completed ? "Completed" : "\(min(max(pct, 0), 100))% watched")
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                    Spacer()
                                }
                                .padding(12)
                                .background(MedVaultTheme.bgSurfacePrimary)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("MedVault")
        }
    }

    private func nextExamBanner(_ exam: ExamItem) -> some View {
        let days = Calendar.current.dateComponents(
            [.day],
            from: Calendar.current.startOfDay(for: Date()),
            to: Calendar.current.startOfDay(for: exam.examDate)
        ).day ?? 0

        return Button {
            selectedTab = .planner
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exam.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MedVaultTheme.textPrimary)
                    Text("\(exam.category) · Tap to open Planner")
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
                Spacer()
                Text("\(max(days, 0))d")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(MedVaultTheme.accentAmber)
            }
            .padding(14)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(MedVaultTheme.borderHairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var statusBanner: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text("Telegram TDLib")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textPrimary)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
            }
            Spacer()
        }
        .padding(14)
        .background(MedVaultTheme.bgSurfacePrimary)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MedVaultTheme.borderHairline, lineWidth: 1)
        )
    }

    private var statusColor: Color {
        switch authManager.state {
        case .ready: return MedVaultTheme.accentGreen
        case .failed: return MedVaultTheme.accentRed
        case .waitingForPhone, .waitingForCode, .waitingForPassword: return MedVaultTheme.accentAmber
        case .starting, .closed: return MedVaultTheme.textSecondary
        }
    }

    private var statusText: String {
        switch authManager.state {
        case .starting: return "Initializing TDLib..."
        case .waitingForPhone: return "Waiting for phone number"
        case .waitingForCode: return "Waiting for login code"
        case .waitingForPassword: return "Waiting for 2FA password"
        case .ready(let userId): return "Connected (User ID: \(userId))"
        case .failed(let message): return message
        case .closed: return "Disconnected"
        }
    }

    private func quickActionCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MedVaultTheme.textPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(MedVaultTheme.borderHairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
