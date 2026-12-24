import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var authManager: TelegramAuthManager
    @StateObject private var settings = AppSettingsStore.shared

    @State private var showingExportSheet = false
    @State private var showingImportPicker = false
    @State private var backupDoc: MedVaultBackupDocument?
    @State private var statusMessage: String?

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

            Section("Local JSON Backup") {
                Button {
                    do {
                        let data = try MedVaultBackupManager.shared.exportBackupData()
                        backupDoc = MedVaultBackupDocument(data: data)
                        showingExportSheet = true
                    } catch {
                        statusMessage = "Export failed: \(error.localizedDescription)"
                    }
                } label: {
                    Label("Export Backup JSON", systemImage: "square.and.arrow.up")
                }

                Button {
                    showingImportPicker = true
                } label: {
                    Label("Import Backup JSON", systemImage: "square.and.arrow.down")
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.accentGreen)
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
            }
        }
        .scrollContentBackground(.hidden)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle("Settings")
        .fileExporter(
            isPresented: $showingExportSheet,
            document: backupDoc,
            contentType: .json,
            defaultFilename: "medvault-backup-\(PlannerDatabase.dateKey(for: Date())).json"
        ) { result in
            switch result {
            case .success: statusMessage = "Backup exported successfully."
            case .failure(let err): statusMessage = "Export failed: \(err.localizedDescription)"
            }
        }
        .fileImporter(
            isPresented: $showingImportPicker,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    try MedVaultBackupManager.shared.importBackupData(data)
                    statusMessage = "Backup restored successfully."
                } catch {
                    statusMessage = "Import failed: \(error.localizedDescription)"
                }
            case .failure(let err):
                statusMessage = "Import failed: \(err.localizedDescription)"
            }
        }
    }
}

struct MedVaultBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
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

    var body: some View {
        List {
            Section {
                Button {
                    Task { await repository.refreshSources() }
                } label: {
                    HStack {
                        Label("Find Available Forum Groups", systemImage: "magnifyingglass")
                        Spacer()
                        if repository.isLoadingSources {
                            ProgressView()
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
                List {
                    if repository.sources.isEmpty {
                        Text("No forum supergroups loaded yet. Tap Refresh.")
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        ForEach(repository.sources) { source in
                            Button {
                                repository.selectSource(source, for: role)
                                pickingRole = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.title)
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                    if let username = source.username, !username.isEmpty {
                                        Text("@\(username)")
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle(role.displayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { pickingRole = nil }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Refresh") {
                            Task { await repository.refreshSources() }
                        }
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
}

extension MedVaultEdition: Identifiable {
    var id: String { rawValue }
}
