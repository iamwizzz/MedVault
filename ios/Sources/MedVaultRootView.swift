import SwiftUI

private enum VaultTab: String, CaseIterable {
    case home = "Home"
    case lectures = "Lectures"
    case qbank = "QBank"
    case offline = "Offline"

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .lectures: return "play.rectangle.on.rectangle"
        case .qbank: return "square.stack.3d.up"
        case .offline: return "arrow.down.circle"
        }
    }
}

struct MedVaultRootView: View {
    @EnvironmentObject private var library: MedVaultLibrary
    @EnvironmentObject private var telegram: TelegramService
    @State private var selectedTab: VaultTab = .home
    @State private var selectedShortcut: String?

    var body: some View {
        ZStack {
            MedVaultTheme.background.ignoresSafeArea()
            ambientLight

            Group {
                switch selectedTab {
                case .home:
                    HomeView(
                        onOpenLectures: { selectedTab = .lectures },
                        onOpenQBank: { selectedTab = .qbank },
                        onResumeLecture: { lecture in
                            if telegram.state == .ready {
                                selectedTab = .lectures
                                telegram.requestPlay(lecture)
                            } else {
                                selectedShortcut = "Settings"
                            }
                        },
                        onShortcut: { selectedShortcut = $0 }
                    )
                case .lectures:
                    TelegramLectureLibraryView(onSettings: { selectedShortcut = "Settings" })
                case .qbank:
                    TelegramDocumentLibraryView(onSettings: { selectedShortcut = "Settings" })
                case .offline:
                    OfflineLibraryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            VStack {
                Spacer()
                tabBar
            }
            .ignoresSafeArea(.keyboard)
        }
        .tint(MedVaultTheme.accent)
        .sheet(item: Binding(
            get: { selectedShortcut.map(ShortcutRoute.init) },
            set: { selectedShortcut = $0?.title }
        )) { route in
            ShortcutSheet(title: route.title, symbol: route.symbol)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private var ambientLight: some View {
        GeometryReader { proxy in
            ZStack {
                RadialGradient(
                    colors: [MedVaultTheme.accent.opacity(0.30), .clear],
                    center: .topLeading,
                    startRadius: 8,
                    endRadius: proxy.size.width * 0.95
                )
                RadialGradient(
                    colors: [Color(red: 123.0 / 255.0, green: 44.0 / 255.0, blue: 191.0 / 255.0).opacity(0.28), .clear],
                    center: .topTrailing,
                    startRadius: 8,
                    endRadius: proxy.size.width * 0.90
                )
                RadialGradient(
                    colors: [Color(red: 58.0 / 255.0, green: 12.0 / 255.0, blue: 163.0 / 255.0).opacity(0.18), .clear],
                    center: .bottom,
                    startRadius: 8,
                    endRadius: proxy.size.width * 0.85
                )
            }
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(VaultTab.allCases, id: \.self) { tab in
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tab.symbol).font(.system(size: 18, weight: .semibold))
                        Text(tab.rawValue).font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(selectedTab == tab ? .white : MedVaultTheme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background {
                        if selectedTab == tab {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(MedVaultTheme.accent.opacity(0.17))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .strokeBorder(MedVaultTheme.accent.opacity(0.22))
                                }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(7)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}

private struct ShortcutRoute: Identifiable {
    let title: String
    var id: String { title }
    var symbol: String {
        switch title {
        case "Notes Vault": return "book.closed"
        case "Study Planner": return "calendar"
        case "Bookmarks": return "bookmark"
        default: return "bolt.fill"
        }
    }
}

private struct HomeView: View {
    @EnvironmentObject private var library: MedVaultLibrary
    @EnvironmentObject private var telegram: TelegramService
    let onOpenLectures: () -> Void
    let onOpenQBank: () -> Void
    let onResumeLecture: (TelegramLectureItem) -> Void
    let onShortcut: (String) -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                topBar

                Text("Home")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .tracking(-0.5)
                    .foregroundStyle(.white)

                continueWatching

                quickAccess

                activitySection

                Spacer(minLength: 110)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .frame(maxWidth: 1180)
            .frame(maxWidth: .infinity)
        }
    }

    private var topBar: some View {
        HStack {
            Text("MedVault")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Spacer()

            Menu {
                ForEach(["M", "P", "U"], id: \.self) { edition in
                    Button("Edition \(edition)") { library.selectedEdition = edition }
                }
            } label: {
                HStack(spacing: 5) {
                    Text("Edition \(library.selectedEdition)")
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(MedVaultTheme.raised, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 0.7))
            }

            Button { onShortcut("Settings") } label: {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 21))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(MedVaultTheme.surface, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
        }
    }

    private var continueWatching: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("PICK UP WHERE YOU LEFT OFF")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(MedVaultTheme.secondaryText)
                Text("Continue watching")
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }

            if let lecture = library.recentLectures.first {
                Button(action: { onResumeLecture(lecture) }) {
                    ZStack(alignment: .bottomLeading) {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 0.09, green: 0.17, blue: 0.34), Color(red: 0.06, green: 0.08, blue: 0.14), Color(red: 0.15, green: 0.10, blue: 0.23)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Circle().fill(MedVaultTheme.accent.opacity(0.22)).frame(width: 180).blur(radius: 34).offset(x: 210, y: -55)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("LECTURE • RESUME")
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.5)
                                .foregroundStyle(.white.opacity(0.75))
                            Text(lecture.title)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            Text("Continue learning")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        .padding(16)
                        Image(systemName: "play.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 42, height: 42)
                            .background(.white, in: Circle())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(14)
                    }
                    .frame(height: 190)
                    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onOpenLectures) {
                    LiquidCard(tint: MedVaultTheme.accent) {
                        HStack(spacing: 14) {
                            Image(systemName: "play.circle")
                                .font(.system(size: 34))
                                .foregroundStyle(MedVaultTheme.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Your next lecture starts here")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("Open your library and start learning.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MedVaultTheme.secondaryText)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right").foregroundStyle(MedVaultTheme.accent)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var quickAccess: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("QUICK ACCESS")
                .font(.system(size: 12, weight: .semibold))
                .tracking(1)
                .foregroundStyle(.white.opacity(0.68))

            HStack(spacing: 12) {
                shortcutTile("Notes Vault", symbol: "book.closed", tint: Color(red: 0.22, green: 0.74, blue: 0.95))
                shortcutTile("Study Planner", symbol: "calendar", tint: Color.orange)
            }
            HStack(spacing: 10) {
                shortcutPill("Bookmarks", symbol: "bookmark", tint: MedVaultTheme.violet)
                shortcutPill("Rapid Revision", symbol: "bolt.fill", tint: MedVaultTheme.accent)
            }
        }
    }

    private func shortcutTile(_ title: String, symbol: String, tint: Color) -> some View {
        Button { onShortcut(title) } label: {
            LiquidCard(tint: tint) {
                VStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 25)).foregroundStyle(tint)
                    Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 78)
            }
        }
        .buttonStyle(.plain)
    }

    private func shortcutPill(_ title: String, symbol: String, tint: Color) -> some View {
        Button { onShortcut(title) } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title).foregroundStyle(.white)
            }
            .font(.system(size: 12, weight: .medium))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(MedVaultTheme.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(tint.opacity(0.22)))
        }
        .buttonStyle(.plain)
    }

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 3) {
                Text("YOUR ACTIVITY")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(MedVaultTheme.secondaryText)
                Text("Recently accessed")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            if library.recentLectures.isEmpty {
                LiquidCard(tint: MedVaultTheme.secondaryText) {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 23))
                            .foregroundStyle(MedVaultTheme.secondaryText)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Nothing here yet")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("Lectures you watch will appear here.")
                                .font(.system(size: 12))
                                .foregroundStyle(MedVaultTheme.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                ForEach(Array(library.recentLectures.prefix(5).enumerated()), id: \.element.id) { index, lecture in
                    Button(action: { onResumeLecture(lecture) }) {
                        HStack(spacing: 11) {
                            Text(String(format: "%02d", index + 1))
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(MedVaultTheme.secondaryText)
                                .frame(width: 29, height: 34)
                                .background(MedVaultTheme.surface, in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(lecture.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                Text(lecture.durationLabel)
                                    .font(.system(size: 10))
                                    .foregroundStyle(MedVaultTheme.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "play.circle")
                                .font(.system(size: 19))
                                .foregroundStyle(MedVaultTheme.accent)
                        }
                        .padding(11)
                        .background(MedVaultTheme.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct ShortcutSheet: View {
    @EnvironmentObject private var telegram: TelegramService
    let title: String
    let symbol: String
    @State private var showSettings = false

    var body: some View {
        Group {
            if title == "Settings" || showSettings {
                TelegramSettingsPanel()
            } else if title == "Notes Vault" {
                TelegramDocumentLibraryView(
                    onSettings: { showSettings = true },
                    role: .notes,
                    title: "Notes Vault"
                )
            } else if title == "Bookmarks" {
                BookmarksLibraryView()
            } else if title == "Study Planner" {
                StudyPlannerView()
            } else if title == "Rapid Revision" {
                RevisionQueueView()
            } else {
                VStack(spacing: 14) {
                    Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(MedVaultTheme.accent)
                    Text(title).font(.system(size: 23, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text("This feature is being ported from the Android version.")
                        .font(.system(size: 13)).foregroundStyle(MedVaultTheme.secondaryText).multilineTextAlignment(.center)
                    Spacer()
                }
                .padding(28)
                .padding(.top, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MedVaultTheme.background.ignoresSafeArea())
            }
        }
    }
}

private struct BookmarksLibraryView: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var selectedLecture: TelegramLectureItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Bookmarks")
                        .font(.system(size: 27, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("YOUR SAVED LECTURES")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(MedVaultTheme.secondaryText)
                }
                Spacer()
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(MedVaultTheme.violet)
            }
            .padding(.top, 16)

            if telegram.bookmarkedLectures.isEmpty {
                Spacer()
                LiquidCard(tint: MedVaultTheme.violet) {
                    VStack(spacing: 9) {
                        Image(systemName: "bookmark").font(.system(size: 28)).foregroundStyle(MedVaultTheme.violet)
                        Text("No bookmarks yet")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Text("Bookmark lectures from the player to keep them here.")
                            .font(.system(size: 12)).foregroundStyle(MedVaultTheme.secondaryText).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(telegram.bookmarkedLectures) { lecture in
                            HStack(spacing: 10) {
                                Button { selectedLecture = lecture } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(MedVaultTheme.accent)
                                            .frame(width: 38, height: 38)
                                            .background(MedVaultTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(lecture.title)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                            Text(lecture.durationLabel)
                                                .font(.system(size: 10))
                                                .foregroundStyle(MedVaultTheme.secondaryText)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                }
                                .buttonStyle(.plain)

                                Button { telegram.toggleBookmark(lecture) } label: {
                                    Image(systemName: "bookmark.slash")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(MedVaultTheme.secondaryText)
                                        .frame(width: 34, height: 34)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(11)
                            .background(MedVaultTheme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 15))
                            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.06)))
                        }
                    }
                    .padding(.bottom, 100)
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MedVaultTheme.background)
        .fullScreenCover(item: $selectedLecture) { lecture in
            TelegramPlayerView(lecture: lecture)
                .environmentObject(telegram)
        }
    }
}

private struct TelegramSettingsPanel: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "paperplane.fill").foregroundStyle(MedVaultTheme.accent)
                Text("Telegram source").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }

            Text(telegram.state.label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(telegram.state == .ready ? MedVaultTheme.teal : MedVaultTheme.secondaryText)

            switch telegram.state {
            case .waitingForCode:
                TextField("Telegram login code", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .textFieldStyle(.roundedBorder)
                Button("Verify code") { telegram.submitCode(code) }
                    .buttonStyle(.borderedProminent)
                    .disabled(code.isEmpty)

            case .waitingForPassword:
                SecureField("Two-step verification password", text: $password)
                    .textFieldStyle(.roundedBorder)
                Button("Verify password") { telegram.submitPassword(password) }
                    .buttonStyle(.borderedProminent)
                    .disabled(password.isEmpty)

            case .ready:
                Label("Telegram account connected", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(MedVaultTheme.teal)
                Button("Disconnect") { telegram.close() }
                    .buttonStyle(.bordered)

            default:
                TextField("+919876543210", text: $phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .textFieldStyle(.roundedBorder)
                Button("Send login code") { telegram.submitPhoneNumber(phone) }
                    .buttonStyle(.borderedProminent)
                    .disabled(phone.isEmpty)
            }

            Text("Your Telegram session stays on this device. MedVault uses Telegram as a private content source.")
                .font(.system(size: 11))
                .foregroundStyle(MedVaultTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(24)
        .padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MedVaultTheme.background.ignoresSafeArea())
        .onAppear { telegram.start() }
        .animation(.easeInOut(duration: 0.18), value: telegram.state)
    }
}

private struct LibraryView: View {
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(MedVaultTheme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 27, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(MedVaultTheme.secondaryText)
                }
                Spacer()
            }
            .padding(.top, 14)

            LiquidCard {
                VStack(spacing: 12) {
                    Image(systemName: "tray").font(.system(size: 30, weight: .light)).foregroundStyle(MedVaultTheme.secondaryText)
                    Text("Your \\(title.lowercased()) will appear here")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    Text("Telegram library integration is the next build milestone.")
                        .font(.system(size: 12)).foregroundStyle(MedVaultTheme.secondaryText).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}


private struct TelegramLectureLibraryView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var library: MedVaultLibrary
    let onSettings: () -> Void
    @State private var searchText = ""
    @State private var selectedLecture: TelegramLectureItem?
    @State private var downloadError: String?

    private var selectedSource: TelegramSource? {
        telegram.sources.first(where: { $0.id == telegram.selectedSourceID })
    }

    private var visibleLectures: [TelegramLectureItem] {
        guard !searchText.isEmpty else { return telegram.lectures }
        return telegram.lectures.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.fileName.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if telegram.state != .ready {
                disconnectedState
            } else if telegram.isLoadingLibrary {
                ProgressView("Loading your Telegram library…")
                    .tint(MedVaultTheme.accent)
                    .foregroundStyle(MedVaultTheme.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if selectedSource == nil {
                sourcePicker
            } else {
                lectureBrowser
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(MedVaultTheme.background)
        .onAppear {
            telegram.setLibraryContext(role: .videos, edition: library.selectedEdition)
            telegram.start()
            if let pending = telegram.pendingLectureToPlay {
                selectedLecture = pending
                telegram.consumePendingLecture()
            }
        }
        .onChange(of: telegram.pendingLectureToPlay) { lecture in
            if let lecture {
                selectedLecture = lecture
                telegram.consumePendingLecture()
            }
        }
        .onChange(of: library.selectedEdition) { edition in
            telegram.setLibraryContext(role: .videos, edition: edition)
        }
        .fullScreenCover(item: $selectedLecture) { lecture in
            TelegramPlayerView(lecture: lecture)
                .environmentObject(telegram)
        }
        .alert("Download failed", isPresented: Binding(
            get: { downloadError != nil },
            set: { if !$0 { downloadError = nil } }
        )) {
            Button("OK") { downloadError = nil }
        } message: {
            Text(downloadError ?? "The lecture could not be saved.")
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Lectures")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(selectedSource?.title ?? "Your lecture library")
                    .font(.system(size: 12))
                    .foregroundStyle(MedVaultTheme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                if telegram.state == .ready { telegram.discoverSources() } else { onSettings() }
            } label: {
                Image(systemName: telegram.state == .ready ? "arrow.clockwise" : "person.crop.circle")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(MedVaultTheme.surface, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 18)
    }

    private var disconnectedState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "paperplane.circle")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(MedVaultTheme.accent)
            Text("Connect your Telegram")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
            Text(telegram.state.label)
                .font(.system(size: 12))
                .foregroundStyle(MedVaultTheme.secondaryText)
                .multilineTextAlignment(.center)
            Button("Connect Telegram", action: onSettings)
                .buttonStyle(.borderedProminent)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("CONTENT SOURCES")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.3)
                    .foregroundStyle(MedVaultTheme.secondaryText)
                Spacer()
                Button("Discover") { telegram.discoverSources() }
                    .font(.system(size: 12, weight: .semibold))
                    .disabled(telegram.isLoadingLibrary)
            }

            if telegram.sources.isEmpty {
                LiquidCard(tint: MedVaultTheme.accent) {
                    VStack(spacing: 10) {
                        Image(systemName: "tray").font(.system(size: 27)).foregroundStyle(MedVaultTheme.secondaryText)
                        Text("No lecture groups found")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Discover your Telegram groups to choose the source for MedVault.")
                            .font(.system(size: 12))
                            .foregroundStyle(MedVaultTheme.secondaryText)
                            .multilineTextAlignment(.center)
                        Button("Find Telegram groups") { telegram.discoverSources() }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(telegram.sources) { source in
                            Button { telegram.selectSource(source) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: source.isForum ? "bubble.left.and.bubble.right.fill" : "person.3.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(MedVaultTheme.accent)
                                        .frame(width: 40, height: 40)
                                        .background(MedVaultTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(source.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                        Text(source.isForum ? "Forum · Topics available" : "Group")
                                            .font(.system(size: 11)).foregroundStyle(MedVaultTheme.secondaryText)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(MedVaultTheme.secondaryText)
                                }
                                .padding(12)
                                .background(MedVaultTheme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 17))
                                .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.07)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Spacer(minLength: 100)
        }
    }

    private var lectureBrowser: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Menu {
                    ForEach(telegram.sources) { source in
                        Button(source.title) { telegram.selectSource(source) }
                    }
                } label: {
                    Label("Change source", systemImage: "arrow.left.arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                Spacer()
                if let source = selectedSource, source.isForum, !telegram.topics.isEmpty {
                    Menu {
                        ForEach(telegram.topics) { topic in
                            Button(topic.name) { telegram.selectTopic(topic) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(telegram.topics.first(where: { $0.id == telegram.selectedTopicID })?.name ?? "Topic")
                            Image(systemName: "chevron.down")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(MedVaultTheme.raised, in: Capsule())
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(MedVaultTheme.secondaryText)
                TextField("Search lectures", text: $searchText)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(MedVaultTheme.surface, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.07)))

            HStack {
                Text("LECTURE LIST")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(MedVaultTheme.secondaryText)
                Spacer()
                Text("\(visibleLectures.count) items")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MedVaultTheme.secondaryText)
            }

            if visibleLectures.isEmpty {
                LiquidCard(tint: MedVaultTheme.secondaryText) {
                    VStack(spacing: 8) {
                        Image(systemName: "play.rectangle").font(.system(size: 26)).foregroundStyle(MedVaultTheme.secondaryText)
                        Text("No video lectures found")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        Text("Choose another topic or refresh the source.")
                            .font(.system(size: 11)).foregroundStyle(MedVaultTheme.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(visibleLectures.enumerated()), id: \.element.id) { index, lecture in
                            HStack(spacing: 8) {
                                Button { selectedLecture = lecture } label: {
                                    HStack(spacing: 11) {
                                        Text(String(format: "%02d", index + 1))
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(MedVaultTheme.accent)
                                            .frame(width: 31, height: 36)
                                            .background(MedVaultTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(lecture.title)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                            Text("\(lecture.durationLabel) · \(ByteCountFormatter.string(fromByteCount: lecture.fileSize, countStyle: .file))")
                                                .font(.system(size: 10))
                                                .foregroundStyle(MedVaultTheme.secondaryText)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "play.circle.fill")
                                            .font(.system(size: 23))
                                            .foregroundStyle(MedVaultTheme.accent.opacity(0.9))
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    telegram.downloadLecture(lecture) { result in
                                        if case .failure(let error) = result {
                                            downloadError = error.localizedDescription
                                        }
                                    }
                                } label: {
                                    if telegram.downloadingLectureID == lecture.id {
                                        ProgressView().tint(MedVaultTheme.accent)
                                    } else if telegram.offlineLectures.contains(where: { $0.id == lecture.id }) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(MedVaultTheme.teal)
                                    } else {
                                        Image(systemName: "arrow.down.to.line").foregroundStyle(MedVaultTheme.secondaryText)
                                    }
                                }
                                .frame(width: 34, height: 36)
                                .buttonStyle(.plain)
                                .disabled(telegram.downloadingLectureID != nil || telegram.offlineLectures.contains(where: { $0.id == lecture.id }))
                            }
                            .padding(11)
                            .background(MedVaultTheme.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 15))
                            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.06)))
                        }
                    }
                    .padding(.bottom, 100)
                }
            }
        }
    }
}


private struct OfflineLibraryView: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var selectedLecture: TelegramOfflineLecture?
    @State private var selectedPDF: TelegramOfflinePDF?
    @State private var pendingDeleteLecture: TelegramOfflineLecture?
    @State private var pendingDeletePDF: TelegramOfflinePDF?
    @State private var showDeleteConfirmation = false

    private var storageUsed: Int64 {
        telegram.offlineLectures.reduce(0) { $0 + $1.fileSize } +
        telegram.offlinePDFs.reduce(0) { $0 + $1.fileSize }
    }

    private var savedCount: Int {
        telegram.offlineLectures.count + telegram.offlinePDFs.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Offline")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("YOUR SAVED MATERIAL")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.3)
                        .foregroundStyle(MedVaultTheme.secondaryText)
                }
                Spacer()
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 25))
                    .foregroundStyle(MedVaultTheme.accent)
            }
            .padding(.top, 12)

            LiquidCard(tint: MedVaultTheme.accent) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Offline storage")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MedVaultTheme.secondaryText)
                        Text(ByteCountFormatter.string(fromByteCount: storageUsed, countStyle: .file))
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    Text("\(savedCount) saved")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MedVaultTheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(MedVaultTheme.accent.opacity(0.12), in: Capsule())
                }
            }

            if savedCount == 0 {
                Spacer()
                LiquidCard(tint: MedVaultTheme.secondaryText) {
                    VStack(spacing: 10) {
                        Image(systemName: "tray").font(.system(size: 30, weight: .light)).foregroundStyle(MedVaultTheme.secondaryText)
                        Text("Nothing saved offline")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Text("Save lectures and PDFs from the library to access them without an internet connection.")
                            .font(.system(size: 12)).foregroundStyle(MedVaultTheme.secondaryText).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        if !telegram.offlineLectures.isEmpty {
                            sectionTitle("VIDEO LECTURES")
                            ForEach(telegram.offlineLectures) { lecture in
                                HStack(spacing: 10) {
                                    Button { selectedLecture = lecture } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(MedVaultTheme.accent)
                                                .frame(width: 38, height: 38)
                                                .background(MedVaultTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(lecture.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                                                Text(ByteCountFormatter.string(fromByteCount: lecture.fileSize, countStyle: .file))
                                                    .font(.system(size: 10)).foregroundStyle(MedVaultTheme.secondaryText)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    deleteButton {
                                        pendingDeleteLecture = lecture
                                        pendingDeletePDF = nil
                                        showDeleteConfirmation = true
                                    }
                                }
                                .padding(11)
                                .background(MedVaultTheme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 15))
                                .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.06)))
                            }
                        }

                        if !telegram.offlinePDFs.isEmpty {
                            sectionTitle("PDF DOCUMENTS")
                            ForEach(telegram.offlinePDFs) { pdf in
                                HStack(spacing: 10) {
                                    Button { selectedPDF = pdf } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "doc.richtext.fill")
                                                .font(.system(size: 17))
                                                .foregroundStyle(MedVaultTheme.violet)
                                                .frame(width: 38, height: 38)
                                                .background(MedVaultTheme.violet.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(pdf.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                                                Text(ByteCountFormatter.string(fromByteCount: pdf.fileSize, countStyle: .file))
                                                    .font(.system(size: 10)).foregroundStyle(MedVaultTheme.secondaryText)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    deleteButton {
                                        pendingDeletePDF = pdf
                                        pendingDeleteLecture = nil
                                        showDeleteConfirmation = true
                                    }
                                }
                                .padding(11)
                                .background(MedVaultTheme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 15))
                                .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.06)))
                            }
                        }
                    }
                    .padding(.bottom, 100)
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MedVaultTheme.background)
        .fullScreenCover(item: $selectedLecture) { lecture in
            TelegramOfflinePlayerView(lecture: lecture)
        }
        .fullScreenCover(item: $selectedPDF) { pdf in
            TelegramPDFReaderView(document: pdf)
        }
        .alert("Delete saved item?", isPresented: $showDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                if let pendingDeleteLecture { telegram.deleteOfflineLecture(pendingDeleteLecture) }
                if let pendingDeletePDF { telegram.deleteOfflinePDF(pendingDeletePDF) }
                pendingDeleteLecture = nil
                pendingDeletePDF = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteLecture = nil
                pendingDeletePDF = nil
            }
        } message: {
            Text("This removes only the local copy from this device.")
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(MedVaultTheme.secondaryText)
            .padding(.top, 7)
    }

    private func deleteButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.red.opacity(0.85))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
    }
}
