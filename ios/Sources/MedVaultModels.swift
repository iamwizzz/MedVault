import Foundation
import SwiftUI

@MainActor
final class MedVaultLibrary: ObservableObject {
    @Published var recentLectures: [TelegramLectureItem] = []
    @Published var selectedEdition: String {
        didSet { UserDefaults.standard.set(selectedEdition, forKey: "medvault.selectedEdition") }
    }

    init() {
        selectedEdition = UserDefaults.standard.string(forKey: "medvault.selectedEdition") ?? "M"
        if let data = UserDefaults.standard.data(forKey: "medvault.recentLectures"),
           let saved = try? JSONDecoder().decode([TelegramLectureItem].self, from: data) {
            recentLectures = saved
        }
    }

    func recordLecture(_ lecture: TelegramLectureItem) {
        recentLectures.removeAll { $0.id == lecture.id }
        recentLectures.insert(lecture, at: 0)
        recentLectures = Array(recentLectures.prefix(12))
        if let data = try? JSONEncoder().encode(recentLectures) {
            UserDefaults.standard.set(data, forKey: "medvault.recentLectures")
        }
    }
}
