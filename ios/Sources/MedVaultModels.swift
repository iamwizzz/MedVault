import Foundation
import SwiftUI

struct Lecture: Identifiable, Hashable {
    let id: String
    let title: String
    let subject: String
    let duration: TimeInterval
    let telegramChatID: Int64?
    let telegramMessageID: Int64?
    let telegramFileID: Int?

    var durationLabel: String {
        let total = Int(duration)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@MainActor
final class MedVaultLibrary: ObservableObject {
    @Published var lectures: [Lecture] = []
    @Published var recentLectures: [Lecture] = []
    @Published var isTelegramConnected = false
    @Published var statusMessage = "Telegram connection will be configured in the next integration step."
    @Published var selectedEdition: String {
        didSet { UserDefaults.standard.set(selectedEdition, forKey: "medvault.selectedEdition") }
    }

    init() {
        selectedEdition = UserDefaults.standard.string(forKey: "medvault.selectedEdition") ?? "M"
    }

    func connectTelegram() {
        // Native TDLib iOS bridge is isolated behind this entry point.
        // Android's TDLib JNI binary cannot be linked into iOS.
        statusMessage = "Telegram iOS engine is not linked yet."
    }

    func loadLibrary() {
        // Populated by the TDLib-backed repository in the Telegram integration milestone.
    }

    func saveProgress(for lecture: Lecture, position: TimeInterval) {
        // Local persistence and cross-device sync are added with the player milestone.
    }
}
