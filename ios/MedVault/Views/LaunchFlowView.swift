import SwiftUI

struct LaunchFlowView<Content: View>: View {
    enum Phase {
        case splash
        case welcome
        case profile
        case greeting
        case home
    }

    @ObservedObject private var settings = AppSettingsStore.shared
    @State private var phase: Phase = .splash
    @State private var greetingIndex = 0
    @State private var nameInput = ""
    @State private var splashReveal: CGFloat = 0
    @State private var ambientPulse: CGFloat = 0.92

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
            try? await Task.sleep(nanoseconds: 1_650_000_000)
            if settings.hasCompletedOnboarding {
                phase = .greeting
                try? await Task.sleep(nanoseconds: 1_850_000_000)
                phase = .home
            } else {
                phase = .welcome
            }
        }
    }

    private var splashView: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: Color(hex: 0x020611), location: 0.0),
                    .init(color: Color(hex: 0x07172D), location: 0.34),
                    .init(color: Color(hex: 0x061329), location: 0.68),
                    .init(color: Color(hex: 0x02050D), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            RadialGradient(
                colors: [
                    Color(hex: 0x1C69B5, opacity: 0.16 * ambientPulse),
                    Color(hex: 0x0A2A50, opacity: 0.07 * ambientPulse),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.405),
                startRadius: 10,
                endRadius: 260
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(hex: 0x3D9FFF, opacity: 0.27 * ambientPulse),
                                    Color(hex: 0x236BC0, opacity: 0.09 * ambientPulse),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: 90
                            )
                        )
                        .frame(width: 172, height: 172)

                    Image("MedVaultEmblem")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 166, height: 182)
                }
                .opacity(splashReveal)
                .scaleEffect(0.94 + 0.06 * splashReveal)

                Spacer().frame(height: 30)

                HStack(spacing: 0) {
                    Text("Med")
                        .foregroundStyle(Color(hex: 0xF5F8FF))
                    Text("Vault")
                        .foregroundStyle(Color(hex: 0x69BEFF))
                }
                .font(.system(size: 42, weight: .semibold))
                .tracking(-1.5)
                .opacity(splashReveal)

                Spacer().frame(height: 9)

                Text("YOUR MEDICAL LEARNING LIBRARY")
                    .font(.system(size: 9, weight: .medium))
                    .tracking(2.45)
                    .foregroundStyle(Color(hex: 0xC7D9EE, opacity: 0.88 * splashReveal))

                Spacer().frame(height: 48)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(hex: 0x17385B))
                        .frame(width: 116, height: 2)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(hex: 0x238FFF),
                                    Color(hex: 0xDDF6FF),
                                    Color(hex: 0x55B8FF)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 116 * splashReveal, height: 2)
                }
                .opacity(splashReveal)

                Spacer().frame(height: 30)

                Text("Made with ❤️ by Aftab")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(hex: 0x8BAAD0, opacity: 0.9 * splashReveal))
            }
            .padding(.horizontal, 26)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.55)) {
                splashReveal = 1.0
            }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                ambientPulse = 1.0
            }
        }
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
            while phase == .welcome && !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 620_000_000)
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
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
