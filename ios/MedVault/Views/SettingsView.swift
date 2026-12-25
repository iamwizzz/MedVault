import CryptoKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var authManager: TelegramAuthManager
    @StateObject private var settings = AppSettingsStore.shared

    var body: some View {
        List {
            Section("Profile") {
                TextField("Display Name", text: $settings.displayName)
                    .textInputAutocapitalization(.words)
            }

            Section("Content Account") {
                NavigationLink {
                    TelegramAuthView()
                } label: {
                    HStack {
                        Label("Content Account", systemImage: "person.crop.circle.fill")
                        Spacer()
                        Text(authManager.state.isReady ? "Connected" : "Sign In")
                            .font(.caption)
                            .foregroundStyle(authManager.state.isReady ? MedVaultTheme.accentGreen : MedVaultTheme.textSecondary)
                    }
                }

                NavigationLink {
                    LibraryAccessLockView()
                } label: {
                    Label("Library Sources", systemImage: "lock.shield.fill")
                }
            }

            Section("Playback Preferences") {
                Toggle("Auto-play next lecture", isOn: $settings.autoPlayNext)
                Picker("Default Speed", selection: $settings.playbackSpeed) {
                    ForEach([Float(1.0), 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                        Text(String(format: "%.2gx", rate)).tag(rate)
                    }
                }
            }

            Section("About MedVault") {
                Text("MedVault is a personal medical learning library for lectures, question banks, tests and revision.")
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                HStack {
                    Text("Version")
                    Spacer()
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
                Text("Developed by Aftab Khan")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.accentPrimary)

                Text("Share your feedback")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textSecondary)

                if let igUrl = URL(string: "https://www.instagram.com/iamaaaftab?bqrl=NjJmYTNtcm80YXJw") {
                    Link(destination: igUrl) {
                        HStack {
                            Label("Instagram", systemImage: "camera.circle.fill")
                                .foregroundStyle(MedVaultTheme.textPrimary)
                            Spacer()
                            Text("@iamaaaftab")
                                .font(.caption)
                                .foregroundStyle(MedVaultTheme.accentPrimary)
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(MedVaultTheme.textTertiary)
                        }
                    }
                }

                if let tgUrl = URL(string: "https://t.me/lamaaaftab") {
                    Link(destination: tgUrl) {
                        HStack {
                            Label("Telegram", systemImage: "paperplane.circle.fill")
                                .foregroundStyle(MedVaultTheme.textPrimary)
                            Spacer()
                            Text("t.me/lamaaaftab")
                                .font(.caption)
                                .foregroundStyle(MedVaultTheme.accentPrimary)
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(MedVaultTheme.textTertiary)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle("Settings")
    }
}

struct LibraryAccessLockView: View {
    private let expectedHash = "2277f816d34ae3bce45f2f2b4d50fa2eb1a3b1b00c00e03d3bffec8315d2510c"

    @State private var password = ""
    @State private var showPassword = false
    @State private var isUnlocked = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if isUnlocked {
                StudySourcesSettingsView()
            } else {
                VStack(spacing: 18) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(MedVaultTheme.accentPrimary)
                    Text("Library Sources Locked")
                        .font(.title3.bold())
                    Text("Enter the MedVault access password to configure library sources.")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    HStack {
                        if showPassword {
                            TextField("Access Password", text: $password)
                        } else {
                            SecureField("Access Password", text: $password)
                        }
                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        }
                    }
                    .padding(12)
                    .background(MedVaultTheme.bgSurfacePrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 24)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.accentRed)
                    }

                    Button("Unlock") {
                        verifyPassword()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
                .navigationTitle("Library Access")
            }
        }
    }

    private func verifyPassword() {
        let digest = SHA256.hash(data: Data(password.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        if hex == expectedHash {
            errorMessage = nil
            isUnlocked = true
        } else {
            errorMessage = "Incorrect password."
        }
    }
}

struct StudySourcesSettingsView: View {
    @StateObject private var repository = TelegramLibraryRepository.shared
    @State private var pickingRole: MedVaultEdition?
    @State private var selectedFolderFilter: String = "ALL"

    private var filteredSources: [TelegramSourceCandidate] {
        switch selectedFolderFilter {
        case "ALL":
            return repository.sources
        case "MAIN":
            return repository.sources.filter { !$0.inArchive }
        case "ARCHIVE":
            return repository.sources.filter { $0.inArchive }
        default:
            if selectedFolderFilter.hasPrefix("FOLDER:"),
               let folderId = Int(selectedFolderFilter.dropFirst("FOLDER:".count)) {
                return repository.sources.filter { $0.folderIds.contains(folderId) }
            }
            return repository.sources
        }
    }

    private var folderChipOptions: [(id: String, title: String)] {
        var items: [(id: String, title: String)] = [
            ("ALL", "All (\(repository.sources.count))"),
            ("MAIN", "Main"),
            ("ARCHIVE", "Archived")
        ]
        for folder in repository.folders {
            items.append(("FOLDER:\(folder.id)", folder.title))
        }
        return items
    }

    var body: some View {
        List {
            Section {
                Button {
                    Task { await repository.refreshSources(forceRefresh: true) }
                } label: {
                    HStack {
                        Label("Find Supergroups", systemImage: "magnifyingglass")
                        Spacer()
                        if repository.isLoadingSources {
                            ProgressView()
                        }
                    }
                }
                .disabled(repository.isLoadingSources)
            }

            if let errorMessage = repository.lastError, !errorMessage.isEmpty {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(MedVaultTheme.accentAmber)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(MedVaultTheme.textPrimary)
                            Button("Retry") {
                                Task { await repository.refreshSources(forceRefresh: true) }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MedVaultTheme.accentPrimary)
                        }
                    }
                }
            }

            Section("Source Assignments") {
                ForEach(MedVaultEdition.sourceRoles, id: \.self) { role in
                    let bound = repository.selectedSourcesByEdition[role]
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(role.displayName)
                                .font(.subheadline.weight(.medium))
                            Text(bound?.title ?? "Not configured")
                                .font(.caption)
                                .foregroundStyle(bound != nil ? MedVaultTheme.accentPrimary : MedVaultTheme.textSecondary)
                        }
                        Spacer()
                        if bound != nil {
                            Button("Clear", role: .destructive) {
                                repository.clearSource(for: role)
                            }
                            .font(.caption)
                        }
                        Button("Select") {
                            if !folderChipOptions.contains(where: { $0.id == selectedFolderFilter }) {
                                selectedFolderFilter = "ALL"
                            }
                            pickingRole = role
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle("Library Sources")
        .sheet(item: $pickingRole) { role in
            NavigationStack {
                VStack(spacing: 0) {
                    if !repository.folders.isEmpty || repository.sources.contains(where: { $0.inArchive }) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(folderChipOptions, id: \.id) { chip in
                                    let isSelected = selectedFolderFilter == chip.id
                                    Button {
                                        selectedFolderFilter = chip.id
                                    } label: {
                                        Text(chip.title)
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(isSelected ? MedVaultTheme.accentPrimary : MedVaultTheme.bgSurfaceSecondary)
                                            .foregroundStyle(isSelected ? Color.white : MedVaultTheme.textSecondary)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                        .background(MedVaultTheme.bgSurfacePrimary)
                    }

                    List {
                        if let errorMessage = repository.lastError, !errorMessage.isEmpty {
                            Section {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(MedVaultTheme.accentAmber)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(errorMessage)
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                        Button("Retry") {
                                            Task { await repository.refreshSources(forceRefresh: true) }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(MedVaultTheme.accentPrimary)
                                    }
                                }
                            }
                        }

                        if repository.isLoadingSources && repository.sources.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Scanning folders and supergroups…")
                                    .foregroundStyle(MedVaultTheme.textSecondary)
                            }
                        } else if repository.sources.isEmpty {
                            Text("No supergroups loaded yet. Tap Refresh.")
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        } else if filteredSources.isEmpty {
                            Text("No supergroups match this folder filter.")
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        } else {
                            ForEach(filteredSources) { source in
                                Button {
                                    if repository.selectSource(source, for: role) {
                                        pickingRole = nil
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(source.title)
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                        if let username = source.username, !username.isEmpty {
                                            Text("@\(username)")
                                                .font(.caption)
                                                .foregroundStyle(MedVaultTheme.textSecondary)
                                        }
                                        let badges = Self.badges(for: source)
                                        if !badges.isEmpty {
                                            ScrollView(.horizontal, showsIndicators: false) {
                                                HStack(spacing: 6) {
                                                    ForEach(badges, id: \.self) { badge in
                                                        Text(badge)
                                                            .font(.caption2.weight(.medium))
                                                            .padding(.horizontal, 6)
                                                            .padding(.vertical, 2)
                                                            .background(MedVaultTheme.bgSurfaceSecondary)
                                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                                            .clipShape(Capsule())
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(MedVaultTheme.bgCanvas)
                }
                .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
                .navigationTitle(role.displayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { pickingRole = nil }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            Task { await repository.refreshSources(forceRefresh: true) }
                        } label: {
                            if repository.isLoadingSources {
                                ProgressView()
                            } else {
                                Text("Refresh")
                            }
                        }
                        .disabled(repository.isLoadingSources)
                    }
                }
                .task {
                    if repository.sources.isEmpty {
                        await repository.refreshSources()
                    }
                }
            }
        }
    }

    private static func badges(for source: TelegramSourceCandidate) -> [String] {
        var result: [String] = []
        if source.isForum { result.append("Forum") }
        if source.inArchive { result.append("Archived") }
        result.append(contentsOf: source.folderNames)
        return result
    }
}

extension MedVaultEdition: Identifiable {
    var id: String { rawValue }
}
