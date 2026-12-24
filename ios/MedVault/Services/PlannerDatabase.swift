import Foundation

@MainActor
final class PlannerDatabase: ObservableObject {
    static let shared = PlannerDatabase()

    @Published private(set) var exams: [ExamItem] = []
    @Published private(set) var tasks: [RevisionTask] = []
    @Published private(set) var targets: [DailyTarget] = []

    private struct Snapshot: Codable {
        var exams: [ExamItem]
        var tasks: [RevisionTask]
        var targets: [DailyTarget]
    }

    private let fileURL: URL

    private init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("planner_db.json")
        load()
    }

    var nextUpcomingExam: ExamItem? {
        let now = Calendar.current.startOfDay(for: Date())
        return exams
            .filter { $0.examDate >= now }
            .sorted { $0.examDate < $1.examDate }
            .first
    }

    // MARK: - Exams

    func addExam(title: String, examDate: Date, category: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        exams.append(ExamItem(title: trimmed, examDate: examDate, category: category))
        exams.sort { $0.examDate < $1.examDate }
        save()
    }

    func deleteExam(id: UUID) {
        exams.removeAll { $0.id == id }
        save()
    }

    // MARK: - Revision Tasks

    func addTask(title: String, subject: String, dueDate: Date, notes: String = "") {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        tasks.append(RevisionTask(title: trimmed, subject: subject.trimmingCharacters(in: .whitespacesAndNewlines), dueDate: dueDate, notes: notes))
        tasks.sort { $0.dueDate < $1.dueDate }
        save()
    }

    func toggleTask(id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].isCompleted.toggle()
        save()
    }

    func deleteTask(id: UUID) {
        tasks.removeAll { $0.id == id }
        save()
    }

    // MARK: - Daily Targets

    func todayTargets() -> [DailyTarget] {
        let key = Self.dateKey(for: Date())
        return targets.filter { $0.dateKey == key }
    }

    func addDailyTarget(title: String, targetMinutes: Int) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, targetMinutes > 0 else { return }
        targets.append(
            DailyTarget(
                title: trimmed,
                targetMinutes: targetMinutes,
                completedMinutes: 0,
                dateKey: Self.dateKey(for: Date())
            )
        )
        save()
    }

    func logMinutes(for id: UUID, minutes: Int) {
        guard let idx = targets.firstIndex(where: { $0.id == id }) else { return }
        targets[idx].completedMinutes = min(targets[idx].targetMinutes, targets[idx].completedMinutes + minutes)
        save()
    }

    func deleteTarget(id: UUID) {
        targets.removeAll { $0.id == id }
        save()
    }

    static func dateKey(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return
        }
        exams = snapshot.exams
        tasks = snapshot.tasks
        targets = snapshot.targets
    }

    private func save() {
        let snapshot = Snapshot(exams: exams, tasks: tasks, targets: targets)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
