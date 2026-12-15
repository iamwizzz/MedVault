import SwiftUI

@main
struct MedVaultApp: App {
    @StateObject private var library = MedVaultLibrary()

    var body: some Scene {
        WindowGroup {
            MedVaultRootView()
                .environmentObject(library)
                .preferredColorScheme(.dark)
        }
    }
}
