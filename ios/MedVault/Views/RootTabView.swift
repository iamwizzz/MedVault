import SwiftUI

struct RootTabView: View {
    @State private var selectedTab: MedVaultTab = .home
    @EnvironmentObject private var authManager: TelegramAuthManager
    @ObservedObject private var pm = PlayerManager.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                FeedHomeView(selectedTab: $selectedTab)
                    .tabItem {
                        Label(MedVaultTab.home.title, systemImage: MedVaultTab.home.systemImage)
                    }
                    .tag(MedVaultTab.home)

                NavigationStack {
                    LibraryView()
                }
                .tabItem {
                    Label(MedVaultTab.videos.title, systemImage: MedVaultTab.videos.systemImage)
                }
                .tag(MedVaultTab.videos)

                NavigationStack {
                    DocumentLibraryView(mode: .qbank)
                }
                .tabItem {
                    Label(MedVaultTab.qbank.title, systemImage: MedVaultTab.qbank.systemImage)
                }
                .tag(MedVaultTab.qbank)

                DownloadsView()
                    .tabItem {
                        Label(MedVaultTab.offline.title, systemImage: MedVaultTab.offline.systemImage)
                    }
                    .tag(MedVaultTab.offline)
            }
            .tint(MedVaultTheme.accentPrimary)

            if pm.isMiniPlayerVisible && !pm.isPictureInPictureActive {
                MiniPlayerOverlay()
                    .padding(.horizontal, 12)
                    .padding(.bottom, 56)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if pm.player != nil {
                TelegramVideoPlayerView()
                    .zIndex(pm.isPresentedFullscreen ? 50 : -1)
            }
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
    }
}

// MARK: - Mini Player Overlay

private struct MiniPlayerOverlay: View {
    @ObservedObject private var pm = PlayerManager.shared
    @State private var dragOffsetX: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "play.rectangle.fill")
                    .font(.title2)
                    .foregroundStyle(MedVaultTheme.accentPrimary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(pm.currentTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MedVaultTheme.textPrimary)
                        .lineLimit(1)
                    if !pm.currentSubject.isEmpty {
                        Text(pm.currentSubject)
                            .font(.caption2)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button {
                    pm.seek(by: -10)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.body)
                }

                Button {
                    pm.togglePlayPause()
                } label: {
                    Image(systemName: pm.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                }

                Button {
                    pm.closeCompletely()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            }
            .foregroundStyle(MedVaultTheme.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if pm.durationSeconds > 0 {
                ProgressView(value: min(max(pm.currentSeconds / pm.durationSeconds, 0), 1))
                    .tint(MedVaultTheme.accentPrimary)
            }
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MedVaultTheme.borderHairline, lineWidth: 1)
        )
        .offset(x: dragOffsetX)
        .onTapGesture {
            pm.expandFromMiniPlayer()
        }
        .gesture(
            DragGesture()
                .onChanged { value in
                    dragOffsetX = value.translation.width
                }
                .onEnded { value in
                    if abs(value.translation.width) > 110 {
                        pm.closeCompletely()
                    }
                    withAnimation { dragOffsetX = 0 }
                }
        )
    }
}

// MARK: - Home / Feed Tab

private struct FeedHomeView: View {
    @Binding var selectedTab: MedVaultTab

    @EnvironmentObject private var authManager: TelegramAuthManager
    @ObservedObject private var planner = PlannerDatabase.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @ObservedObject private var settings = AppSettingsStore.shared
    @ObservedObject private var repository = TelegramLibraryRepository.shared
    @ObservedObject private var bookmarks = BookmarksStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let exam = planner.nextUpcomingExam {
                        examBanner(exam)
                    } else if let session = planner.nextPlannedSession {
                        sessionBanner(session)
                    }

                    continueWatchingCard

                    VStack(alignment: .leading, spacing: 10) {
                        Text("QUICK ACCESS")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MedVaultTheme.textSecondary)

                        HStack(spacing: 12) {
                            NavigationLink {
                                DocumentLibraryView(mode: .notes)
                            } label: {
                                quickTile(title: "Notes Vault", subtitle: "PDFs & Slides", icon: "doc.text.fill", tint: MedVaultTheme.accentGreen)
                            }
                            .buttonStyle(.plain)

                            NavigationLink {
                                PlannerView()
                            } label: {
                                quickTile(title: "Study Planner", subtitle: "\(planner.tasks.filter { $0.status != .completed }.count) pending", icon: "calendar", tint: MedVaultTheme.accentAmber)
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(spacing: 12) {
                            NavigationLink {
                                BookmarksView()
                            } label: {
                                quickTile(title: "Bookmarks", subtitle: "\(bookmarks.bookmarks.count) saved", icon: "bookmark.fill", tint: MedVaultTheme.accentPrimary)
                            }
                            .buttonStyle(.plain)

                            NavigationLink {
                                LibraryView(fixedEdition: .revision)
                            } label: {
                                quickTile(title: "Rapid Revision", subtitle: "High-yield videos", icon: "bolt.fill", tint: MedVaultTheme.accentRed)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    let recent = watchHistory.recentRecords(limit: 5)
                    if !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("RECENTLY ACCESSED")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MedVaultTheme.textSecondary)

                            ForEach(recent) { record in
                                Button {
                                    openWatchRecord(record)
                                } label: {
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
                                                .foregroundStyle(record.completed ? MedVaultTheme.accentGreen : MedVaultTheme.textSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "play.circle.fill")
                                            .foregroundStyle(MedVaultTheme.accentPrimary)
                                    }
                                    .padding(12)
                                    .background(MedVaultTheme.bgSurfacePrimary)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 72)
            }
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("MedVault")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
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
                            HStack(spacing: 4) {
                                Text(settings.activeEdition.rawValue)
                                    .font(.caption.bold())
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(MedVaultTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(MedVaultTheme.bgSurfaceSecondary)
                            .clipShape(Capsule())
                        }

                        NavigationLink {
                            SpotlightSearchView()
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.body)
                                .foregroundStyle(MedVaultTheme.textPrimary)
                        }
                        .accessibilityLabel("Search MedVault")

                        NavigationLink {
                            SettingsView()
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.body)
                                .foregroundStyle(MedVaultTheme.textPrimary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var continueWatchingCard: some View {
        let incomplete = watchHistory.recentRecords(limit: 10).first { !$0.completed && $0.durationMs > 0 }
        let target = incomplete ?? watchHistory.recentRecords(limit: 1).first

        if let record = target {
            let matchingLecture = repository.cachedLecturesSnapshot().first { $0.stableId == record.fileId }
            let thumbFileId = matchingLecture?.thumbnailFileId
            let thumbPath = thumbFileId.flatMap { repository.thumbnailPaths[$0] }

            Button {
                openWatchRecord(record)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(MedVaultTheme.bgSurfaceSecondary)
                                .frame(width: 96, height: 60)

                            if let thumbPath, let uiImage = UIImage(contentsOfFile: thumbPath) {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 96, height: 60)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            } else {
                                Image(systemName: "play.rectangle.fill")
                                    .font(.title2)
                                    .foregroundStyle(MedVaultTheme.accentPrimary.opacity(0.85))
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("CONTINUE PLAYING")
                                .font(.caption2.bold())
                                .foregroundStyle(MedVaultTheme.accentPrimary)
                            Text(record.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(MedVaultTheme.textPrimary)
                                .lineLimit(2)
                            let pct = record.durationMs > 0
                                ? min(max(Int((Double(record.positionMs) / Double(record.durationMs)) * 100), 0), 100)
                                : 0
                            Text(record.completed
                                ? "Completed · Tap to play from start"
                                : "Watched \(formatMs(record.positionMs)) / \(formatMs(record.durationMs)) · \(pct)%")
                                .font(.caption)
                                .foregroundStyle(record.completed ? MedVaultTheme.accentGreen : MedVaultTheme.textSecondary)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(MedVaultTheme.accentPrimary)
                    }

                    if record.durationMs > 0 {
                        ProgressView(value: min(max(Double(record.positionMs) / Double(record.durationMs), 0), 1))
                            .tint(MedVaultTheme.accentPrimary)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MedVaultTheme.bgSurfacePrimary)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(MedVaultTheme.borderHairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .task(id: thumbFileId) {
                if let thumbFileId {
                    await repository.fetchThumbnailIfNeeded(fileId: thumbFileId)
                }
            }
        } else {
            Button {
                selectedTab = .videos
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.rectangle.fill")
                        .font(.title)
                        .foregroundStyle(MedVaultTheme.accentPrimary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(authManager.state.isReady ? "Start Watching Lectures" : "Connect Content Account")
                            .font(.headline)
                            .foregroundStyle(MedVaultTheme.textPrimary)
                        Text(authManager.state.isReady ? "Browse your configured edition in Lectures" : "Sign in to stream and download lectures")
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    }
                    Spacer()
                }
                .padding(16)
                .background(MedVaultTheme.bgSurfacePrimary)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func examBanner(_ exam: PlannerExam) -> some View {
        let days = PlannerDatabase.daysBetweenToday(and: exam.examDate) ?? 0
        return NavigationLink {
            PlannerView()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(days == 0 ? "EXAM TODAY" : "EXAM IN \(days) DAYS")
                        .font(.caption2.bold())
                        .foregroundStyle(MedVaultTheme.accentAmber)
                    Text(exam.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MedVaultTheme.textPrimary)
                }
                Spacer()
                Text("\(max(days, 0))d")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(MedVaultTheme.accentAmber)
            }
            .padding(14)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func sessionBanner(_ session: PlannerSession) -> some View {
        let start = Date(timeIntervalSince1970: Double(session.startAt) / 1000.0)
        return NavigationLink {
            PlannerView()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TODAY'S NEXT BLOCK")
                        .font(.caption2.bold())
                        .foregroundStyle(MedVaultTheme.accentPrimary)
                    Text(session.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MedVaultTheme.textPrimary)
                }
                Spacer()
                Text(start.formatted(date: .omitted, time: .shortened))
                    .font(.caption.bold())
                    .foregroundStyle(MedVaultTheme.accentPrimary)
            }
            .padding(14)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func quickTile(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                    .lineLimit(1)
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

    private func openWatchRecord(_ record: WatchRecord) {
        if let lecture = repository.cachedLecturesSnapshot().first(where: { $0.stableId == record.fileId }) {
            PlayerManager.shared.open(lecture: lecture, seekToMs: 0)
        } else if let offline = DownloadStore.shared.downloadedLectures.first(where: { $0.fileId == record.fileId }) {
            PlayerManager.shared.open(downloaded: offline, seekToMs: 0)
        } else {
            selectedTab = .videos
        }
    }

    private func formatMs(_ ms: Int64) -> String {
        let total = max(0, Int(ms / 1000))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
