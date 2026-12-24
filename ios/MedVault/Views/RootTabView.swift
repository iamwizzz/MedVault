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

            PlannerPlaceholderView()
                .tabItem {
                    Label(MedVaultTab.planner.title, systemImage: MedVaultTab.planner.systemImage)
                }
                .tag(MedVaultTab.planner)

            DownloadsPlaceholderView()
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusBanner

                    VStack(alignment: .leading, spacing: 10) {
                        Text("QUICK ACCESS")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MedVaultTheme.textSecondary)

                        HStack(spacing: 12) {
                            quickActionCard(
                                title: "Telegram Library",
                                subtitle: authManager.state.isReady ? "Connected" : "Sign in",
                                icon: "books.vertical.fill",
                                tint: MedVaultTheme.accentPrimary
                            ) {
                                selectedTab = .library
                            }

                            quickActionCard(
                                title: "Study Planner",
                                subtitle: "Run 2",
                                icon: "calendar",
                                tint: MedVaultTheme.accentAmber
                            ) {
                                selectedTab = .planner
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("MEDIA & NOTES PREVIEW")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MedVaultTheme.textSecondary)

                        NavigationLink {
                            VideoPlayerPlaceholderView(title: "Sample Lecture Stream")
                        } label: {
                            rowCard(
                                icon: "play.rectangle.fill",
                                tint: MedVaultTheme.accentPrimary,
                                title: "Video Player (AVKit)",
                                subtitle: "Placeholder ready — Telegram range-streaming in Run 2"
                            )
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            PDFViewerPlaceholderView(title: "Lecture Notes (PDFKit)")
                        } label: {
                            rowCard(
                                icon: "doc.richtext.fill",
                                tint: MedVaultTheme.accentGreen,
                                title: "PDF Notes Viewer (PDFKit)",
                                subtitle: "Placeholder ready — Telegram PDF notes in Run 2"
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("MedVault")
        }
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

    private func rowCard(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MedVaultTheme.textTertiary)
        }
        .padding(14)
        .background(MedVaultTheme.bgSurfacePrimary)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MedVaultTheme.borderHairline, lineWidth: 1)
        )
    }
}

// MARK: - Library / Telegram Tab

private struct LibraryView: View {
    @EnvironmentObject private var authManager: TelegramAuthManager

    var body: some View {
        NavigationStack {
            Group {
                if case .ready(let userId) = authManager.state {
                    List {
                        Section("Connected Account") {
                            HStack {
                                Label("Telegram User ID", systemImage: "person.crop.circle.fill")
                                Spacer()
                                Text("\(userId)")
                                    .foregroundStyle(MedVaultTheme.textSecondary)
                            }
                            Button("Log Out", role: .destructive) {
                                authManager.logOut()
                            }
                        }

                        Section("Forum Topics & Lectures") {
                            NavigationLink {
                                VideoPlayerPlaceholderView(title: "Telegram Lecture Stream")
                            } label: {
                                Label("Video Streaming Placeholder", systemImage: "play.circle")
                            }

                            NavigationLink {
                                PDFViewerPlaceholderView(title: "Telegram Study Notes")
                            } label: {
                                Label("PDF Notes Placeholder", systemImage: "doc.text")
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                } else {
                    TelegramAuthView()
                }
            }
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Library")
        }
    }
}

// MARK: - Planner Placeholder Tab

private struct PlannerPlaceholderView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 44))
                    .foregroundStyle(MedVaultTheme.accentAmber)
                Text("Study Planner")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textPrimary)
                Text("Revision schedule, exam countdowns, and local persistence will be wired in Run 2.")
                    .font(.subheadline)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Planner")
        }
    }
}

// MARK: - Downloads Placeholder Tab

private struct DownloadsPlaceholderView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 44))
                    .foregroundStyle(MedVaultTheme.accentPrimary)
                Text("Offline Downloads")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textPrimary)
                Text("Downloaded lectures and PDF notes will appear here in Run 2.")
                    .font(.subheadline)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Downloads")
        }
    }
}
