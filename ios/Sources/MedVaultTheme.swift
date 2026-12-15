import SwiftUI

enum MedVaultTheme {
    static let background = Color(red: 0.035, green: 0.043, blue: 0.063)
    static let surface = Color(red: 0.075, green: 0.090, blue: 0.125)
    static let raised = Color(red: 0.105, green: 0.125, blue: 0.170)
    static let accent = Color(red: 0.48, green: 0.57, blue: 1.0)
    static let violet = Color(red: 0.70, green: 0.55, blue: 1.0)
    static let teal = Color(red: 0.36, green: 0.82, blue: 0.76)
    static let primaryText = Color.white
    static let secondaryText = Color(red: 0.58, green: 0.63, blue: 0.72)
    static let hairline = Color.white.opacity(0.075)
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
                            .fill(tint.opacity(0.055))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(MedVaultTheme.hairline, lineWidth: 1)
                    }
            }
    }
}
