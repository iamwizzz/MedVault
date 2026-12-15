import SwiftUI

@main
struct MedVaultApp: App {
    @StateObject private var library = MedVaultLibrary()
    @StateObject private var telegram = TelegramService()
    @StateObject private var planner = StudyPlannerStore()

    var body: some Scene {
        WindowGroup {
            MedVaultRootView()
                .environmentObject(library)
                .environmentObject(telegram)
                .environmentObject(planner)
                .preferredColorScheme(.dark)
        }
    }
}
