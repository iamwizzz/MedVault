import SwiftUI

struct TelegramAuthView: View {
    @EnvironmentObject private var authManager: TelegramAuthManager

    @State private var phoneNumber = ""
    @State private var otpCode = ""
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect Content Account")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(MedVaultTheme.textPrimary)
                    Text("Sign in with your content account to stream lectures and access study notes.")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }

                if let err = authManager.authErrorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.accentRed)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MedVaultTheme.accentRed.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                authBody
            }
            .padding(20)
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
    }

    @ViewBuilder
    private var authBody: some View {
        switch authManager.state {
        case .starting:
            HStack(spacing: 12) {
                ProgressView()
                Text("Connecting to library server...")
                    .foregroundStyle(MedVaultTheme.textSecondary)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

        case .waitingForPhone:
            VStack(alignment: .leading, spacing: 12) {
                Text("Phone Number")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textSecondary)
                TextField("+919876543210", text: $phoneNumber)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .padding(12)
                    .background(MedVaultTheme.bgSurfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button("Continue") {
                    authManager.submitPhoneNumber(phoneNumber)
                }
                .buttonStyle(.borderedProminent)
                .tint(MedVaultTheme.accentPrimary)
            }
            .padding(16)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

        case .waitingForCode:
            VStack(alignment: .leading, spacing: 12) {
                Text("Verification Code")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textSecondary)
                TextField("12345", text: $otpCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .padding(12)
                    .background(MedVaultTheme.bgSurfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button("Verify Code") {
                    authManager.submitCode(otpCode)
                }
                .buttonStyle(.borderedProminent)
                .tint(MedVaultTheme.accentPrimary)
            }
            .padding(16)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

        case .waitingForPassword:
            VStack(alignment: .leading, spacing: 12) {
                Text("Two-Step Verification Password")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textSecondary)
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .padding(12)
                    .background(MedVaultTheme.bgSurfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button("Unlock") {
                    authManager.submitPassword(password)
                }
                .buttonStyle(.borderedProminent)
                .tint(MedVaultTheme.accentPrimary)
            }
            .padding(16)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label("Authentication Error", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(MedVaultTheme.accentRed)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                Button("Retry") {
                    authManager.startIfNeeded()
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

        case .ready(let userId):
            Text("Signed in (Account #\(userId))")
                .foregroundStyle(MedVaultTheme.accentGreen)

        case .closed:
            Button("Connect Account") {
                authManager.startIfNeeded()
            }
            .buttonStyle(.borderedProminent)
        }
    }
}
