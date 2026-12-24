import SwiftUI

/// Single source of truth for MedVault's dark minimalist iOS visual system.
enum MedVaultTheme {
    static let bgCanvas = Color(hex: 0x070812)
    static let bgSurfacePrimary = Color(hex: 0x1C1C1E)
    static let bgSurfaceSecondary = Color(hex: 0x2C2C2E)
    static let borderHairline = Color.white.opacity(0.08)
    static let textPrimary = Color.white
    static let textSecondary = Color(hex: 0x8E8E93)
    static let textTertiary = Color(hex: 0x636366)
    static let accentPrimary = Color(hex: 0x0A84FF)
    static let accentAmber = Color(hex: 0xFF9F0A)
    static let accentGreen = Color(hex: 0x30D158)
    static let accentRed = Color(hex: 0xFF453A)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
