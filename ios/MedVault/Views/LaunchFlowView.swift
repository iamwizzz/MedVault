import SwiftUI

struct LaunchFlowView<Content: View>: View {
    enum Phase {
        case splash
        case welcome
        case profile
        case greeting
        case home
    }

    @StateObject private var settings = AppSettingsStore.shared
    @State private var phase: Phase = .splash
    @State private var greetingIndex = 0
    @State private var nameInput = ""

    private let greetings = ["Hello", "नमस्ते", "નમસ્તે", "வணக்கம்", "নমস্কার", "ਸਤ ਸ੍ਰੀ ਅਕਾਲ"]
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        ZStack {
            switch phase {
            case .splash:
                splashView
            case .welcome:
                welcomeView
            case .profile:
                profileSetupView
            case .greeting:
                ambientGreetingView
            case .home:
                content()
            }
        }
        .animation(.easeInOut(duration: 0.35), value: phase)
        .task {
            guard phase == .splash else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if settings.hasCompletedOnboarding {
                phase = .greeting
                try? await Task.sleep(nanoseconds: 1_650_000_000)
                phase = .home
            } else {
                phase = .welcome
            }
        }
    }

    private var splashView: some View {
        VStack(spacing: 16) {
            Image(systemName: "cross.case.fill")
                .font(.system(size: 56))
                .foregroundStyle(MedVaultTheme.accentPrimary)
            Text("MedVault")
                .font(.largeTitle.bold())
                .foregroundStyle(MedVaultTheme.textPrimary)
            Text("Offline-First Medical Study Suite")
                .font(.subheadline)
                .foregroundStyle(MedVaultTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
    }

    private var welcomeView: some View {
        VStack(spacing: 28) {
            Spacer()
            Text(greetings[greetingIndex % greetings.count])
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(MedVaultTheme.textPrimary)
                .id(greetingIndex)
                .transition(.opacity)

            Text("Welcome to MedVault")
                .font(.title3.weight(.medium))
                .foregroundStyle(MedVaultTheme.textSecondary)

            Spacer()

            Button {
                phase = .profile
            } label: {
                Text("Set up profile")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(MedVaultTheme.accentPrimary)
            .padding(.horizontal, 28)
            .padding(.bottom, 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .task {
            while phase == .welcome {
                try? await Task.sleep(nanoseconds: 620_000_000)
                withAnimation {
                    greetingIndex += 1
                }
            }
        }
    }

    private var profileSetupView: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            Text("What should we call you?")
                .font(.title.bold())
                .foregroundStyle(MedVaultTheme.textPrimary)
            Text("Your profile stays locally on your device.")
                .font(.subheadline)
                .foregroundStyle(MedVaultTheme.textSecondary)

            TextField("Your name (e.g. Dr. Aarav)", text: $nameInput)
                .padding(14)
                .background(MedVaultTheme.bgSurfacePrimary)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .textInputAutocapitalization(.words)

            Spacer()

            Button {
                let clean = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                settings.displayName = clean.isEmpty ? "Doctor" : clean
                settings.hasCompletedOnboarding = true
                phase = .home
            } label: {
                Text("Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(MedVaultTheme.accentPrimary)
            .padding(.bottom, 32)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
    }

    private var ambientGreetingView: some View {
        VStack(spacing: 12) {
            Text("\(timeGreeting()), \(settings.displayName.isEmpty ? "Doctor" : settings.displayName)")
                .font(.title.bold())
                .foregroundStyle(MedVaultTheme.textPrimary)
                .multilineTextAlignment(.center)
            Text("Ready for today's learning?")
                .font(.subheadline)
                .foregroundStyle(MedVaultTheme.textSecondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
    }

    private func timeGreeting() -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5...11: return "Good morning"
        case 12...16: return "Good afternoon"
        case 17...20: return "Good evening"
        default: return "Hello"
        }
    }
}
