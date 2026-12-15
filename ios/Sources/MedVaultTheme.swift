import SwiftUI

enum MedVaultTheme {
    // Exact semantic palette from Android's MedVaultIOSTheme.kt.
    static let background = Color(red: 7.0 / 255.0, green: 8.0 / 255.0, blue: 18.0 / 255.0)
    static let surface = Color(red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 30.0 / 255.0)
    static let raised = Color(red: 44.0 / 255.0, green: 44.0 / 255.0, blue: 46.0 / 255.0)
    static let accent = Color(red: 10.0 / 255.0, green: 132.0 / 255.0, blue: 255.0 / 255.0)
    static let violet = Color(red: 177.0 / 255.0, green: 140.0 / 255.0, blue: 255.0 / 255.0)
    static let teal = Color(red: 98.0 / 255.0, green: 215.0 / 255.0, blue: 200.0 / 255.0)
    static let primaryText = Color.white
    static let secondaryText = Color(red: 142.0 / 255.0, green: 142.0 / 255.0, blue: 147.0 / 255.0)
    static let tertiaryText = Color(red: 99.0 / 255.0, green: 99.0 / 255.0, blue: 102.0 / 255.0)
    static let hairline = Color.white.opacity(0.08)
}

struct LiquidCard<Content: View>: View {
    var tint: Color = MedVaultTheme.accent
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 40.0 / 255.0, green: 43.0 / 255.0, blue: 58.0 / 255.0).opacity(0.52),
                                        Color(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 34.0 / 255.0).opacity(0.70)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(tint.opacity(0.055))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.22), .white.opacity(0.08), .white.opacity(0.035)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    }
            }
    }
}
