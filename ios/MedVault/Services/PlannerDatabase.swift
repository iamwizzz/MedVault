import Foundation
import OSLog
import UserNotifications

@MainActor
final class PlannerDatabase: ObservableObject {
    static let shared = PlannerDatabase()
    private static let logger = Logger(subsystem: "com.medvault.app", category: "planner-db")

    @Published private(set) var subjects: [PlannerSubject] = []
    @Published private(set) var topics: [PlannerTopic] = []
    @Published private(set) var tasks: [PlannerTaskItem] = []
    @Published private(set) var sessions: [PlannerSession] = []
    @Published private(set) var exams: [PlannerExam] = []
    @Published private(set) var lastPersistenceError: String?
    @Published var reminderSettings: PlannerReminderSettings = PlannerReminderSettings() {
        didSet {
            if !isLoading {
                save()
                rescheduleAllNotifications()
            }
        }
    }

    private struct Snapshot: Codable {
        var nextId: Int64
        var subjects: [PlannerSubject]
        var topics: [PlannerTopic]
        var tasks: [PlannerTaskItem]
        var sessions: [PlannerSession]
        var exams: [PlannerExam]
        var reminderSettings: PlannerReminderSettings?
    }

    private var isLoading = false
    private var nextId: Int64 = 1
    private let fileURL: URL

    private init() {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MedVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("medvault_study_planner.json")
        load()
        rescheduleAllNotifications()
    }

    private func allocateId() -> Int64 {
        let id = nextId
        nextId += 1
        return id
    }

    // MARK: - Home / Overview Helpers

    var nextUpcomingExam: PlannerExam? {
        let today = Self.dateKey(for: Date())
        return exams
            .filter { $0.examDate >= today }
            .sorted { $0.examDate < $1.examDate }
            .first
    }

    var nextPlannedSession: PlannerSession? {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return sessions
            .filter { $0.status == .planned && $0.endAt >= nowMs }
            .sorted { $0.startAt < $1.startAt }
            .first
    }

    func activeSubjects() -> [PlannerSubject] {
        subjects.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
    }

    func subjectName(for id: Int64?) -> String? {
        guard let id else { return nil }
        return subjects.first(where: { $0.id == id })?.name
    }

    // MARK: - Subjects & Topics

    @discardableResult
    func addSubject(name: String, shortName: String = "", colorArgb: Int64 = 0xFF0A84FF) -> PlannerSubject? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if let existing = subjects.first(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            return existing
        }
        let subject = PlannerSubject(
            id: allocateId(),
            name: clean,
            shortName: shortName,
            colorArgb: colorArgb,
            sortOrder: subjects.count
        )
        subjects.append(subject)
        save()
        return subject
    }

    func setSubjectArchived(id: Int64, archived: Bool) {
        guard let idx = subjects.firstIndex(where: { $0.id == id }) else { return }
        subjects[idx].isArchived = archived
        save()
    }

    func activeTopics(subjectId: Int64) -> [PlannerTopic] {
        topics.filter { $0.subjectId == subjectId && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
    }

    func addTopic(subjectId: Int64, name: String, parentTopicId: Int64? = nil) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let topic = PlannerTopic(
            id: allocateId(),
            subjectId: subjectId,
            name: clean,
            parentTopicId: parentTopicId,
            sortOrder: topics.count
        )
        topics.append(topic)
        save()
    }

    func renameTopic(id: Int64, name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = topics.firstIndex(where: { $0.id == id }) else { return }
        topics[idx].name = clean
        save()
    }

    func archiveTopic(id: Int64) {
        guard let idx = topics.firstIndex(where: { $0.id == id }) else { return }
        topics[idx].isArchived = true
        save()
    }

    // MARK: - Tasks

    @discardableResult
    func addTask(
        title: String,
        subjectName: String = "",
        dueDate: String? = nil,
        type: String = PlannerTaskType.study.rawValue,
        priority: String = PlannerTaskPriority.normal.rawValue,
        durationMinutes: Int = 30,
        notes: String = "",
        subjectId: Int64? = nil,
        topicId: Int64? = nil
    ) -> PlannerTaskItem? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let task = PlannerTaskItem(
            id: allocateId(),
            title: clean,
            subjectName: subjectName.trimmingCharacters(in: .whitespacesAndNewlines),
            dueDate: dueDate,
            status: .pending,
            type: type,
            priority: priority,
            durationMinutes: durationMinutes,
            notes: notes,
            subjectId: subjectId,
            topicId: topicId
        )
        tasks.append(task)
        save()
        scheduleTaskNotificationIfNeeded(task)
        return task
    }

    func updateTask(_ updated: PlannerTaskItem) {
        guard let idx = tasks.firstIndex(where: { $0.id == updated.id }) else { return }
        tasks[idx] = updated
        save()
        scheduleTaskNotificationIfNeeded(updated)
    }

    func cycleTaskStatus(id: Int64) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        let next = tasks[idx].status.next
        tasks[idx].status = next
        tasks[idx].completedAt = (next == .completed) ? Int64(Date().timeIntervalSince1970 * 1000) : nil
        save()
        scheduleTaskNotificationIfNeeded(tasks[idx])
    }

    func markTaskDone(id: Int64) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].status = .completed
        tasks[idx].completedAt = Int64(Date().timeIntervalSince1970 * 1000)
        save()
        scheduleTaskNotificationIfNeeded(tasks[idx])
    }

    func deleteTask(id: Int64) {
        tasks.removeAll { $0.id == id }
        removeTaskNotifications(id: id)
        save()
    }

    func restoreTask(_ task: PlannerTaskItem) {
        if !tasks.contains(where: { $0.id == task.id }) {
            tasks.append(task)
            save()
            scheduleTaskNotificationIfNeeded(task)
        }
    }

    func scheduleSpacedRepetition(from task: PlannerTaskItem, daysAhead: Int) {
        let targetDate = Calendar.current.date(byAdding: .day, value: daysAhead, to: Date()) ?? Date()
        _ = addTask(
            title: task.title,
            subjectName: task.subjectName,
            dueDate: Self.dateKey(for: targetDate),
            type: PlannerTaskType.revision.rawValue,
            priority: task.priority,
            durationMinutes: task.durationMinutes,
            notes: task.notes,
            subjectId: task.subjectId,
            topicId: task.topicId
        )
    }

    func moveAllOverdueTasksToToday(revisionOnly: Bool = false) {
        let today = Self.dateKey(for: Date())
        for idx in tasks.indices {
            if tasks[idx].status != .completed,
               let due = tasks[idx].dueDate,
               due < today,
               (!revisionOnly || tasks[idx].type == PlannerTaskType.revision.rawValue) {
                tasks[idx].dueDate = today
            }
        }
        save()
        for task in tasks { scheduleTaskNotificationIfNeeded(task) }
    }

    // MARK: - Sessions

    func findPlannedOverlap(startAt: Int64, endAt: Int64, excludingSessionId: Int64? = nil) -> PlannerSession? {
        sessions.first { session in
            session.status == .planned &&
            session.id != excludingSessionId &&
            session.startAt < endAt &&
            session.endAt > startAt
        }
    }

    @discardableResult
    func addSession(
        title: String,
        taskId: Int64? = nil,
        subjectId: Int64? = nil,
        topicId: Int64? = nil,
        startAt: Int64,
        endAt: Int64,
        status: PlannerSessionStatus = .planned,
        actualDurationMinutes: Int? = nil,
        notes: String = ""
    ) -> PlannerSession {
        let session = PlannerSession(
            id: allocateId(),
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            taskId: taskId,
            subjectId: subjectId,
            topicId: topicId,
            startAt: startAt,
            endAt: endAt,
            status: status,
            actualDurationMinutes: actualDurationMinutes,
            notes: notes
        )
        sessions.append(session)
        save()
        if status == .planned {
            scheduleSessionNotificationIfNeeded(session)
        }
        return session
    }

    func updateSession(_ updated: PlannerSession) {
        guard let idx = sessions.firstIndex(where: { $0.id == updated.id }) else { return }
        sessions[idx] = updated
        save()
        scheduleSessionNotificationIfNeeded(updated)
    }

    func completeSession(id: Int64, actualMinutes: Int) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].status = .completed
        sessions[idx].actualDurationMinutes = max(1, min(actualMinutes, 1440))
        save()
        scheduleSessionNotificationIfNeeded(sessions[idx])
    }

    func skipSession(id: Int64) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].status = .skipped
        save()
        scheduleSessionNotificationIfNeeded(sessions[idx])
    }

    func deleteSession(id: Int64) {
        sessions.removeAll { $0.id == id }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["session_\(id)"])
        save()
    }

    func restoreSession(_ session: PlannerSession) {
        if !sessions.contains(where: { $0.id == session.id }) {
            sessions.append(session)
            save()
            scheduleSessionNotificationIfNeeded(session)
        }
    }

    // MARK: - Exams

    @discardableResult
    func addExam(name: String, type: String, examDate: String, notes: String = "", subjectIds: [Int64] = []) -> PlannerExam? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let exam = PlannerExam(
            id: allocateId(),
            name: clean,
            type: type,
            examDate: examDate,
            notes: notes,
            subjectIds: subjectIds
        )
        exams.append(exam)
        exams.sort { $0.examDate < $1.examDate }
        save()
        scheduleExamNotificationsIfNeeded(exam)
        return exam
    }

    func deleteExam(id: Int64) {
        exams.removeAll { $0.id == id }
        removeExamNotifications(id: id)
        save()
    }

    func restoreExam(_ exam: PlannerExam) {
        if !exams.contains(where: { $0.id == exam.id }) {
            exams.append(exam)
            exams.sort { $0.examDate < $1.examDate }
            save()
            scheduleExamNotificationsIfNeeded(exam)
        }
    }

    // MARK: - Quick Add from Lecture / QBank / PDF

    func quickAddRevisionTask(title: String, subject: String = "Revision") {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        _ = addTask(
            title: title,
            subjectName: subject,
            dueDate: Self.dateKey(for: tomorrow),
            type: PlannerTaskType.revision.rawValue,
            priority: PlannerTaskPriority.normal.rawValue,
            durationMinutes: 30
        )
    }

    // MARK: - Backup Support

    func replaceAll(
        subjects newSubjects: [PlannerSubject],
        topics newTopics: [PlannerTopic],
        tasks newTasks: [PlannerTaskItem],
        sessions newSessions: [PlannerSession],
        exams newExams: [PlannerExam]
    ) {
        subjects = newSubjects
        topics = newTopics
        tasks = newTasks
        sessions = newSessions
        exams = newExams
        let sMax = newSubjects.map(\.id).max() ?? 0
        let tMax = newTopics.map(\.id).max() ?? 0
        let taskMax = newTasks.map(\.id).max() ?? 0
        let sessMax = newSessions.map(\.id).max() ?? 0
        let exMax = newExams.map(\.id).max() ?? 0
        let maxId = [sMax, tMax, taskMax, sessMax, exMax].max() ?? 0
        nextId = maxId + 1
        save()
    }

    // MARK: - Date Helpers

    nonisolated static func dateKey(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func date(from key: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: key)
    }

    static func daysBetweenToday(and dateKey: String) -> Int? {
        guard let target = date(from: dateKey) else { return nil }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.startOfDay(for: target)
        return Calendar.current.dateComponents([.day], from: start, to: end).day
    }

    // MARK: - Local Notifications

    func requestNotificationPermissionIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func scheduleSessionNotificationIfNeeded(_ session: PlannerSession) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["session_\(session.id)"])
        guard session.status == .planned, reminderSettings.sessionEnabled else { return }
        let fireDate = Date(timeIntervalSince1970: Double(session.startAt) / 1000.0).addingTimeInterval(-15 * 60)
        guard fireDate > Date() else { return }
        scheduleLocalNotification(
            id: "session_\(session.id)",
            title: "Study Session in 15m",
            body: session.title,
            fireDate: fireDate
        )
    }

    private func scheduleTaskNotificationIfNeeded(_ task: PlannerTaskItem) {
        removeTaskNotifications(id: task.id)
        guard task.status != .completed, let dueKey = task.dueDate, let dueDate = Self.date(from: dueKey) else { return }
        if reminderSettings.taskEnabled,
           let nineAM = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: dueDate),
           nineAM > Date() {
            scheduleLocalNotification(id: "task_\(task.id)", title: "Task Due Today", body: task.title, fireDate: nineAM)
        }
        if reminderSettings.taskAdvanceEnabled,
           let prevDay = Calendar.current.date(byAdding: .day, value: -1, to: dueDate),
           let nineAM = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: prevDay),
           nineAM > Date() {
            scheduleLocalNotification(id: "task_adv_\(task.id)", title: "Task Due Tomorrow", body: task.title, fireDate: nineAM)
        }
    }

    private func scheduleExamNotificationsIfNeeded(_ exam: PlannerExam) {
        removeExamNotifications(id: exam.id)
        guard reminderSettings.examEnabled, let date = Self.date(from: exam.examDate) else { return }
        for daysBefore in [7, 3, 1] {
            if let d = Calendar.current.date(byAdding: .day, value: -daysBefore, to: date),
               let nineAM = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: d),
               nineAM > Date() {
                scheduleLocalNotification(
                    id: "exam_\(exam.id)_\(daysBefore)",
                    title: "\(exam.name) in \(daysBefore) day\(daysBefore == 1 ? "" : "s")",
                    body: "Review your high-yield revision tasks.",
                    fireDate: nineAM
                )
            }
        }
    }

    private func removeTaskNotifications(id: Int64) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: ["task_\(id)", "task_adv_\(id)"]
        )
    }

    private func removeExamNotifications(id: Int64) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [7, 3, 1].map { "exam_\(id)_\($0)" }
        )
    }

    private func rescheduleAllNotifications() {
        let center = UNUserNotificationCenter.current()
        let plannerPrefixes = ["session_", "task_", "task_adv_", "exam_"]
        center.getPendingNotificationRequests { [weak self] pending in
            let ids = pending.map(\.identifier).filter { id in
                plannerPrefixes.contains { id.hasPrefix($0) }
            }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                for session in self.sessions where session.status == .planned {
                    self.scheduleSessionNotificationIfNeeded(session)
                }
                for task in self.tasks {
                    self.scheduleTaskNotificationIfNeeded(task)
                }
                for exam in self.exams {
                    self.scheduleExamNotificationsIfNeeded(exam)
                }
            }
        }
    }

    private func scheduleLocalNotification(id: String, title: String, body: String, fireDate: Date) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Persistence

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let data = try Data(contentsOf: fileURL)
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            nextId = max(snapshot.nextId, 1)
            subjects = snapshot.subjects
            topics = snapshot.topics
            tasks = snapshot.tasks
            sessions = snapshot.sessions
            exams = snapshot.exams
            if let settings = snapshot.reminderSettings {
                reminderSettings = settings
            }
            lastPersistenceError = nil
        } catch {
            let stamp = Int64(Date().timeIntervalSince1970)
            let backupURL = fileURL.deletingLastPathComponent()
                .appendingPathComponent("\(fileURL.lastPathComponent).corrupt-\(stamp)")
            try? FileManager.default.copyItem(at: fileURL, to: backupURL)
            lastPersistenceError = "Failed to load planner database: \(error.localizedDescription)"
            Self.logger.error("PlannerDatabase load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func save() {
        let snapshot = Snapshot(
            nextId: nextId,
            subjects: subjects,
            topics: topics,
            tasks: tasks,
            sessions: sessions,
            exams: exams,
            reminderSettings: reminderSettings
        )
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
            lastPersistenceError = nil
        } catch {
            lastPersistenceError = "Failed to save planner database: \(error.localizedDescription)"
            Self.logger.error("PlannerDatabase save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
