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
    @State private var searchText = ""

    var body: some View {
        ZStack {
            MedVaultTheme.background.ignoresSafeArea()

            Group {
                switch selectedTab {
                case .home: HomeView(onOpenLectures: { selectedTab = .lectures })
                case .lectures: LibraryView(title: "Lectures", subtitle: "Your lecture library", icon: "play.rectangle.on.rectangle")
                case .qbank: LibraryView(title: "QBank", subtitle: "Question bank", icon: "square.stack.3d.up")
                case .offline: LibraryView(title: "Offline", subtitle: "Saved for offline study", icon: "arrow.down.circle")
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
                        Image(systemName: tab.symbol)
                            .font(.system(size: 18, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(selectedTab == tab ? MedVaultTheme.primaryText : MedVaultTheme.secondaryText)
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
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}

private struct HomeView: View {
    @EnvironmentObject private var library: MedVaultLibrary
    let onOpenLectures: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                header

                VStack(alignment: .leading, spacing: 7) {
                    Text("YOUR STUDY SPACE")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1.5)
                        .foregroundStyle(MedVaultTheme.secondaryText)
                    Text("Everything under\none vault.")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .tracking(-1.1)
                        .foregroundStyle(.white)
                }
                .padding(.top, 10)

                Button(action: onOpenLectures) {
                    LiquidCard(tint: MedVaultTheme.accent) {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 15).fill(MedVaultTheme.accent.opacity(0.20))
                                Image(systemName: "play.fill")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(MedVaultTheme.accent)
                            }
                            .frame(width: 54, height: 54)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Continue learning")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("Open your lecture library")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MedVaultTheme.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(MedVaultTheme.secondaryText)
                        }
                    }
                }
                .buttonStyle(.plain)

                HStack {
                    Text("Your library")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("See all", action: onOpenLectures)
                        .font(.system(size: 13, weight: .semibold))
                }

                HStack(spacing: 11) {
                    quickTile(title: "Lectures", detail: "Video library", symbol: "play.rectangle.fill", tint: MedVaultTheme.accent, action: onOpenLectures)
                    quickTile(title: "QBank", detail: "Practice questions", symbol: "square.stack.3d.up.fill", tint: MedVaultTheme.violet, action: {})
                }

                LiquidCard(tint: MedVaultTheme.teal) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(MedVaultTheme.teal)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Content source")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                            Text(library.statusMessage)
                                .font(.system(size: 12))
                                .foregroundStyle(MedVaultTheme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }

                Spacer(minLength: 110)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [MedVaultTheme.accent, MedVaultTheme.violet], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "cross.case.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("MedVault")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Everything under one vault")
                    .font(.system(size: 10))
                    .foregroundStyle(MedVaultTheme.secondaryText)
            }
            Spacer()
            Button {
                library.connectTelegram()
            } label: {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 23))
                    .foregroundStyle(MedVaultTheme.secondaryText)
            }
            .accessibilityLabel("Account and Telegram connection")
        }
    }

    private func quickTile(title: String, detail: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LiquidCard(tint: tint) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Text(detail).font(.system(size: 11)).foregroundStyle(MedVaultTheme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct LibraryView: View {
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(MedVaultTheme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 27, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(MedVaultTheme.secondaryText)
                }
                Spacer()
            }
            .padding(.top, 14)

            LiquidCard {
                VStack(spacing: 12) {
                    Image(systemName: "tray")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(MedVaultTheme.secondaryText)
                    Text("Your \(title.lowercased()) will appear here")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Telegram library integration is the next build milestone.")
                        .font(.system(size: 12))
                        .foregroundStyle(MedVaultTheme.secondaryText)
                        .multilineTextAlignment(.center)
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
