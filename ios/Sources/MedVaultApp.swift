import SwiftUI

@main
struct MedVaultApp: App {
    @StateObject private var library = MedVaultLibrary()
    @StateObject private var telegram = TelegramService()

    var body: some Scene {
        WindowGroup {
            MedVaultRootView()
                .environmentObject(library)
                .environmentObject(telegram)
                .preferredColorScheme(.dark)
        }
    }
}
