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
                        onShortcut: { selectedShortcut = $0 }
                    )
                case .lectures:
                    LibraryView(title: "Lectures", subtitle: "Your lecture library", icon: "play.rectangle.on.rectangle")
                case .qbank:
                    LibraryView(title: "QBank", subtitle: "Question bank", icon: "square.stack.3d.up")
                case .offline:
                    LibraryView(title: "Offline", subtitle: "Saved for offline study", icon: "arrow.down.circle")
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
                RadialGradient(colors: [Color.blue.opacity(0.18), .clear], center: .topLeading, startRadius: 8, endRadius: proxy.size.width * 0.9)
                RadialGradient(colors: [MedVaultTheme.violet.opacity(0.13), .clear], center: .topTrailing, startRadius: 8, endRadius: proxy.size.width * 0.85)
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
    let onOpenLectures: () -> Void
    let onOpenQBank: () -> Void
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
                Button(action: onOpenLectures) {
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
        }
    }
}

private struct ShortcutSheet: View {
    @EnvironmentObject private var telegram: TelegramService
    let title: String
    let symbol: String

    var body: some View {
        Group {
            if title == "Settings" {
                TelegramSettingsPanel()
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
