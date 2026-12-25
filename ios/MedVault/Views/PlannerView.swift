import SwiftUI

struct PlannerView: View {
    enum Destination: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case myDay = "My Day"
        case calendar = "Calendar"
        case tasks = "Tasks"
        case subjects = "Subjects"
        case exams = "Exams"
        case revision = "Revision"
        case insights = "Insights"
        var id: String { rawValue }
    }

    @ObservedObject private var db = PlannerDatabase.shared
    @State private var destination: Destination = .overview
    @State private var showingReminders = false
    @State private var showingNewTask = false
    @State private var showingNewSubject = false
    @State private var showingNewSession = false
    @State private var showingNewExam = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Destination.allCases) { dest in
                        Button(dest.rawValue) {
                            destination = dest
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(destination == dest ? MedVaultTheme.accentPrimary : MedVaultTheme.bgSurfacePrimary)
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            Group {
                switch destination {
                case .overview: PlannerOverviewTab(destination: $destination)
                case .myDay: PlannerMyDayTab()
                case .calendar: PlannerCalendarTab()
                case .tasks: PlannerTasksTab(revisionOnly: false)
                case .subjects: PlannerSubjectsTab()
                case .exams: PlannerExamsTab()
                case .revision: PlannerTasksTab(revisionOnly: true)
                case .insights: PlannerInsightsTab()
                }
            }
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle("Study Planner")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    db.requestNotificationPermissionIfNeeded()
                    showingReminders = true
                } label: {
                    Image(systemName: "bell.badge")
                }

                if destination != .insights {
                    Menu {
                        Button("New Task") { showingNewTask = true }
                        Button("New Subject") { showingNewSubject = true }
                        Button("Plan Study Session") { showingNewSession = true }
                        Button("Add Exam") { showingNewExam = true }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showingReminders) { PlannerReminderSettingsSheet() }
        .sheet(isPresented: $showingNewTask) { PlannerTaskEditorSheet(task: nil) }
        .sheet(isPresented: $showingNewSubject) { PlannerNewSubjectSheet() }
        .sheet(isPresented: $showingNewSession) { PlannerSessionEditorSheet() }
        .sheet(isPresented: $showingNewExam) { PlannerExamEditorSheet() }
    }
}

// MARK: - Overview

private struct PlannerOverviewTab: View {
    @Binding var destination: PlannerView.Destination
    @ObservedObject private var db = PlannerDatabase.shared

    var body: some View {
        List {
            Section("Progress") {
                let total = db.tasks.count
                let done = db.tasks.filter { $0.status == .completed }.count
                let pending = db.tasks.filter { $0.status == .pending }.count
                let inProg = db.tasks.filter { $0.status == .inProgress }.count
                let pct = total > 0 ? Int((Double(done) / Double(total)) * 100) : 0

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(pct)% Completed")
                            .font(.headline)
                        Spacer()
                        Text("\(done)/\(total) tasks")
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    }
                    ProgressView(value: Double(done), total: Double(max(total, 1)))
                        .tint(MedVaultTheme.accentGreen)
                    HStack(spacing: 16) {
                        Text("Pending: \(pending)")
                        Text("In progress: \(inProg)")
                        Text("Subjects: \(db.activeSubjects().count)")
                    }
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                }
                .padding(.vertical, 4)
            }

            Section("Up Next") {
                let upNext = db.tasks.filter { $0.status != .completed }.prefix(4)
                if upNext.isEmpty {
                    Text("All caught up! Add a task using +.")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else {
                    ForEach(Array(upNext)) { task in
                        Button {
                            db.cycleTaskStatus(id: task.id)
                        } label: {
                            HStack {
                                Image(systemName: task.status == .inProgress ? "clock.fill" : "circle")
                                    .foregroundStyle(MedVaultTheme.accentPrimary)
                                Text(task.title)
                                    .foregroundStyle(MedVaultTheme.textPrimary)
                                Spacer()
                                if let due = task.dueDate {
                                    Text(due)
                                        .font(.caption2)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                            }
                        }
                    }
                }
            }

            Section("Your Subjects") {
                let subs = db.activeSubjects().prefix(4)
                if subs.isEmpty {
                    Button("Add your first subject") {
                        destination = .subjects
                    }
                } else {
                    ForEach(Array(subs)) { sub in
                        Button(sub.name) {
                            destination = .subjects
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

// MARK: - My Day + Pomodoro

private struct PlannerMyDayTab: View {
    @ObservedObject private var db = PlannerDatabase.shared
    @State private var presetMinutes = 25
    @State private var remainingSeconds = 25 * 60
    @State private var isRunning = false
    @State private var timerTitle = "Focus Session"

    var body: some View {
        List {
            Section("Focus / Pomodoro Timer") {
                VStack(spacing: 12) {
                    Text(String(format: "%02d:%02d", remainingSeconds / 60, remainingSeconds % 60))
                        .font(.system(size: 42, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(MedVaultTheme.accentPrimary)

                    HStack(spacing: 10) {
                        ForEach([15, 25, 50], id: \.self) { mins in
                            Button("\(mins)m") {
                                presetMinutes = mins
                                remainingSeconds = mins * 60
                                isRunning = false
                            }
                            .buttonStyle(.bordered)
                            .tint(presetMinutes == mins ? MedVaultTheme.accentPrimary : MedVaultTheme.textSecondary)
                        }
                    }

                    HStack(spacing: 12) {
                        Button(isRunning ? "Pause" : "Start") {
                            isRunning.toggle()
                        }
                        .buttonStyle(.borderedProminent)

                        let elapsed = presetMinutes * 60 - remainingSeconds
                        if elapsed >= 60 {
                            Button("Log \(elapsed / 60)m") {
                                logFocus(minutes: max(1, elapsed / 60))
                            }
                            .buttonStyle(.bordered)
                            .tint(MedVaultTheme.accentGreen)
                        }

                        Button("Reset") {
                            isRunning = false
                            remainingSeconds = presetMinutes * 60
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            let today = PlannerDatabase.dateKey(for: Date())
            let todaySessions = db.sessions.filter {
                let d = Date(timeIntervalSince1970: Double($0.startAt) / 1000.0)
                return PlannerDatabase.dateKey(for: d) == today
            }.sorted { $0.startAt < $1.startAt }

            Section("Today's Sessions (\(todaySessions.count))") {
                if todaySessions.isEmpty {
                    Text("No study sessions planned for today.")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else {
                    ForEach(todaySessions) { session in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title)
                                    .font(.subheadline.weight(.medium))
                                let start = Date(timeIntervalSince1970: Double(session.startAt) / 1000.0)
                                let end = Date(timeIntervalSince1970: Double(session.endAt) / 1000.0)
                                Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened)) · \(session.status.rawValue)")
                                    .font(.caption)
                                    .foregroundStyle(MedVaultTheme.textSecondary)
                            }
                            Spacer()
                            if session.status == .planned {
                                Button("Done") {
                                    let mins = max(1, Int((session.endAt - session.startAt) / 60000))
                                    db.completeSession(id: session.id, actualMinutes: mins)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Button("Skip") {
                                    db.skipSession(id: session.id)
                                }
                                .font(.caption)
                            }
                        }
                    }
                    .onDelete { indices in
                        for index in indices {
                            db.deleteSession(id: todaySessions[index].id)
                        }
                    }
                }
            }

            let dueToday = db.tasks.filter { $0.status != .completed && $0.dueDate == today }
            Section("Due Today (\(dueToday.count))") {
                ForEach(dueToday) { task in
                    Button {
                        db.markTaskDone(id: task.id)
                    } label: {
                        HStack {
                            Image(systemName: "circle")
                            Text(task.title)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .task(id: isRunning) {
            while isRunning {
                do {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    return
                }
                guard !Task.isCancelled, isRunning else { return }
                if remainingSeconds > 1 {
                    remainingSeconds -= 1
                } else {
                    logFocus(minutes: presetMinutes)
                }
            }
        }
    }

    private func logFocus(minutes: Int) {
        isRunning = false
        let endMs = Int64(Date().timeIntervalSince1970 * 1000)
        let startMs = endMs - Int64(minutes) * 60_000
        _ = db.addSession(
            title: timerTitle,
            startAt: startMs,
            endAt: endMs,
            status: .completed,
            actualDurationMinutes: minutes
        )
        remainingSeconds = presetMinutes * 60
    }
}

// MARK: - Calendar

private struct PlannerCalendarTab: View {
    @ObservedObject private var db = PlannerDatabase.shared
    @State private var selectedDate = Date()

    var body: some View {
        let key = PlannerDatabase.dateKey(for: selectedDate)
        List {
            Section {
                DatePicker("Select Date", selection: $selectedDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(MedVaultTheme.accentPrimary)
            }

            let dayExams = db.exams.filter { $0.examDate == key }
            if !dayExams.isEmpty {
                Section("Exams") {
                    ForEach(dayExams) { exam in
                        Text("\(exam.name) (\(exam.type))")
                            .foregroundStyle(MedVaultTheme.accentAmber)
                    }
                }
            }

            let daySessions = db.sessions.filter {
                PlannerDatabase.dateKey(for: Date(timeIntervalSince1970: Double($0.startAt) / 1000.0)) == key
            }
            Section("Sessions (\(daySessions.count))") {
                if daySessions.isEmpty {
                    Text("No sessions on this day.")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else {
                    ForEach(daySessions) { s in
                        Text("\(s.title) · \(s.status.rawValue)")
                    }
                }
            }

            let dayTasks = db.tasks.filter { $0.dueDate == key }
            Section("Tasks Due (\(dayTasks.count))") {
                if dayTasks.isEmpty {
                    Text("No tasks due on this day.")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else {
                    ForEach(dayTasks) { t in
                        Button {
                            db.cycleTaskStatus(id: t.id)
                        } label: {
                            HStack {
                                Image(systemName: t.status == .completed ? "checkmark.circle.fill" : "circle")
                                Text(t.title)
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Tasks & Revision

private struct PlannerTasksTab: View {
    let revisionOnly: Bool

    @ObservedObject private var db = PlannerDatabase.shared
    @State private var quickTitle = ""
    @State private var statusFilter: PlannerTaskStatus? = nil
    @State private var editingTask: PlannerTaskItem?

    var body: some View {
        let today = PlannerDatabase.dateKey(for: Date())
        let base = db.tasks.filter { !revisionOnly || $0.type == PlannerTaskType.revision.rawValue }
        let filtered = base.filter { statusFilter == nil || $0.status == statusFilter }
        let hasOverdue = base.contains { $0.status != .completed && ($0.dueDate ?? "9999-99-99") < today }

        List {
            Section {
                HStack {
                    TextField(revisionOnly ? "Quick add revision task..." : "Quick add task due today...", text: $quickTitle)
                    Button("Add") {
                        _ = db.addTask(
                            title: quickTitle,
                            dueDate: today,
                            type: revisionOnly ? PlannerTaskType.revision.rawValue : PlannerTaskType.study.rawValue
                        )
                        quickTitle = ""
                    }
                    .disabled(quickTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                Picker("Status", selection: $statusFilter) {
                    Text("All").tag(Optional<PlannerTaskStatus>.none)
                    Text("Pending").tag(Optional(PlannerTaskStatus.pending))
                    Text("Active").tag(Optional(PlannerTaskStatus.inProgress))
                    Text("Done").tag(Optional(PlannerTaskStatus.completed))
                }
                .pickerStyle(.segmented)

                if hasOverdue {
                    Button("Move all overdue to today") {
                        db.moveAllOverdueTasksToToday(revisionOnly: revisionOnly)
                    }
                    .foregroundStyle(MedVaultTheme.accentAmber)
                }
            }

            Section(revisionOnly ? "Revision Tasks (\(filtered.count))" : "Tasks (\(filtered.count))") {
                if filtered.isEmpty {
                    Text("No tasks match this filter.")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else {
                    ForEach(filtered) { task in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button {
                                    db.cycleTaskStatus(id: task.id)
                                } label: {
                                    Image(systemName: task.status == .completed ? "checkmark.circle.fill" : (task.status == .inProgress ? "clock.fill" : "circle"))
                                        .foregroundStyle(task.status == .completed ? MedVaultTheme.accentGreen : MedVaultTheme.accentPrimary)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    editingTask = task
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(task.title)
                                            .strikethrough(task.status == .completed)
                                            .foregroundStyle(task.status == .completed ? MedVaultTheme.textSecondary : MedVaultTheme.textPrimary)
                                        Text("\(task.type) · \(task.dueDate ?? "Unscheduled")")
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }

                            if task.status == .completed {
                                HStack(spacing: 8) {
                                    Text("Repeat:")
                                        .font(.caption2)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                    ForEach([1, 3, 7, 14], id: \.self) { days in
                                        Button("+\(days)d") {
                                            db.scheduleSpacedRepetition(from: task, daysAhead: days)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { indices in
                        for index in indices {
                            db.deleteTask(id: filtered[index].id)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .sheet(item: $editingTask) { task in
            PlannerTaskEditorSheet(task: task)
        }
    }
}

// MARK: - Subjects & Topics

private struct PlannerSubjectsTab: View {
    @ObservedObject private var db = PlannerDatabase.shared

    var body: some View {
        let active = db.activeSubjects()
        List {
            if active.isEmpty {
                Text("No subjects yet. Tap + → New Subject to add one.")
                    .foregroundStyle(MedVaultTheme.textSecondary)
            } else {
                ForEach(active) { subject in
                    NavigationLink {
                        SubjectTopicsDetailView(subject: subject)
                    } label: {
                        HStack {
                            Image(systemName: "book.fill")
                                .foregroundStyle(MedVaultTheme.accentPrimary)
                            Text(subject.name)
                            Spacer()
                            Text("\(db.activeTopics(subjectId: subject.id).count) topics")
                                .font(.caption)
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        }
                    }
                }
                .onDelete { indices in
                    for index in indices {
                        db.setSubjectArchived(id: active[index].id, archived: true)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

private struct SubjectTopicsDetailView: View {
    let subject: PlannerSubject
    @ObservedObject private var db = PlannerDatabase.shared
    @State private var newTopicName = ""

    var body: some View {
        let topics = db.activeTopics(subjectId: subject.id)
        List {
            Section {
                HStack {
                    TextField("New topic name...", text: $newTopicName)
                    Button("Add") {
                        db.addTopic(subjectId: subject.id, name: newTopicName)
                        newTopicName = ""
                    }
                    .disabled(newTopicName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            Section("Topics (\(topics.count))") {
                ForEach(topics) { topic in
                    Text(topic.name)
                }
                .onDelete { indices in
                    for index in indices {
                        db.archiveTopic(id: topics[index].id)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(subject.name)
    }
}

// MARK: - Exams

private struct PlannerExamsTab: View {
    @ObservedObject private var db = PlannerDatabase.shared

    var body: some View {
        List {
            if db.exams.isEmpty {
                Text("No exams scheduled. Tap + → Add Exam.")
                    .foregroundStyle(MedVaultTheme.textSecondary)
            } else {
                ForEach(db.exams) { exam in
                    let days = PlannerDatabase.daysBetweenToday(and: exam.examDate) ?? 0
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(exam.name)
                                .font(.headline)
                            Text("\(exam.type) · \(exam.examDate)")
                                .font(.caption)
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        }
                        Spacer()
                        Text(days == 0 ? "TODAY" : (days > 0 ? "\(days)d left" : "Past"))
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(days >= 0 ? MedVaultTheme.accentAmber : MedVaultTheme.textTertiary)
                    }
                }
                .onDelete { indices in
                    for index in indices {
                        db.deleteExam(id: db.exams[index].id)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Insights

private struct PlannerInsightsTab: View {
    @ObservedObject private var db = PlannerDatabase.shared

    var body: some View {
        let total = db.tasks.count
        let done = db.tasks.filter { $0.status == .completed }.count
        let completedSessions = db.sessions.filter { $0.status == .completed }
        let totalMinutes = completedSessions.reduce(0) { $0 + ($1.actualDurationMinutes ?? 0) }
        let revTasks = db.tasks.filter { $0.type == PlannerTaskType.revision.rawValue }
        let revDone = revTasks.filter { $0.status == .completed }.count

        List {
            Section("Study Summary") {
                LabeledContent("Task Completion", value: "\(total > 0 ? (done * 100 / total) : 0)% (\(done)/\(total))")
                LabeledContent("Completed Sessions", value: "\(completedSessions.count)")
                LabeledContent("Recorded Study Time", value: "\(totalMinutes / 60)h \(totalMinutes % 60)m")
                LabeledContent("Revision Progress", value: "\(revDone)/\(revTasks.count)")
            }

            Section("Top Subjects by Study Time") {
                let grouped = Dictionary(grouping: completedSessions, by: { $0.subjectId ?? -1 })
                let ranked = grouped.map { (id, list) -> (String, Int) in
                    let name = db.subjectName(for: id) ?? "General"
                    let mins = list.reduce(0) { $0 + ($1.actualDurationMinutes ?? 0) }
                    return (name, mins)
                }.sorted { $0.1 > $1.1 }.prefix(5)

                if ranked.isEmpty {
                    Text("Complete a study session or Pomodoro timer to see insights.")
                        .foregroundStyle(MedVaultTheme.textSecondary)
                } else {
                    ForEach(Array(ranked), id: \.0) { name, mins in
                        LabeledContent(name, value: "\(mins)m")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Editors & Reminder Settings

private struct PlannerTaskEditorSheet: View {
    let task: PlannerTaskItem?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var db = PlannerDatabase.shared

    @State private var title: String
    @State private var subjectName: String
    @State private var dueDate: Date
    @State private var type: String
    @State private var priority: String
    @State private var durationMinutes: Int
    @State private var notes: String

    init(task: PlannerTaskItem?) {
        self.task = task
        _title = State(initialValue: task?.title ?? "")
        _subjectName = State(initialValue: task?.subjectName ?? "")
        _dueDate = State(initialValue: task?.dueDate.flatMap(PlannerDatabase.date(from:)) ?? Date())
        _type = State(initialValue: task?.type ?? PlannerTaskType.study.rawValue)
        _priority = State(initialValue: task?.priority ?? PlannerTaskPriority.normal.rawValue)
        _durationMinutes = State(initialValue: task?.durationMinutes ?? 30)
        _notes = State(initialValue: task?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Task Title", text: $title)
                TextField("Subject", text: $subjectName)
                DatePicker("Due Date", selection: $dueDate, displayedComponents: .date)
                Picker("Type", selection: $type) {
                    ForEach(PlannerTaskType.allCases, id: \.rawValue) { t in
                        Text(t.rawValue).tag(t.rawValue)
                    }
                }
                Picker("Priority", selection: $priority) {
                    ForEach(PlannerTaskPriority.allCases, id: \.rawValue) { p in
                        Text(p.rawValue).tag(p.rawValue)
                    }
                }
                Stepper("Duration: \(durationMinutes)m", value: $durationMinutes, in: 10...360, step: 10)
                TextField("Notes", text: $notes, axis: .vertical)
            }
            .navigationTitle(task == nil ? "New Task" : "Edit Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let dateStr = PlannerDatabase.dateKey(for: dueDate)
                        if var existing = task {
                            existing.title = title
                            existing.subjectName = subjectName
                            existing.dueDate = dateStr
                            existing.type = type
                            existing.priority = priority
                            existing.durationMinutes = durationMinutes
                            existing.notes = notes
                            db.updateTask(existing)
                        } else {
                            _ = db.addTask(
                                title: title,
                                subjectName: subjectName,
                                dueDate: dateStr,
                                type: type,
                                priority: priority,
                                durationMinutes: durationMinutes,
                                notes: notes
                            )
                        }
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

private struct PlannerNewSubjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Subject Name (e.g. Pathology)", text: $name)
            }
            .navigationTitle("New Subject")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        _ = PlannerDatabase.shared.addSubject(name: name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

private struct PlannerSessionEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var db = PlannerDatabase.shared
    @State private var title = ""
    @State private var startDate = Date()
    @State private var durationMinutes = 60
    @State private var selectedSubjectId: Int64?
    @State private var showConflictAlert = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Session Title", text: $title)
                DatePicker("Start Time", selection: $startDate)
                Stepper("Duration: \(durationMinutes)m", value: $durationMinutes, in: 15...360, step: 15)
                Picker("Subject", selection: $selectedSubjectId) {
                    Text("None").tag(Optional<Int64>.none)
                    ForEach(db.activeSubjects()) { sub in
                        Text(sub.name).tag(Optional(sub.id))
                    }
                }
            }
            .navigationTitle("Plan Study Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let startMs = Int64(startDate.timeIntervalSince1970 * 1000)
                        let endMs = startMs + Int64(durationMinutes) * 60_000
                        if db.findPlannedOverlap(startAt: startMs, endAt: endMs) != nil {
                            showConflictAlert = true
                        } else {
                            _ = db.addSession(title: title, subjectId: selectedSubjectId, startAt: startMs, endAt: endMs)
                            dismiss()
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .alert("Time Conflict", isPresented: $showConflictAlert) {
                Button("Save Anyway") {
                    let startMs = Int64(startDate.timeIntervalSince1970 * 1000)
                    let endMs = startMs + Int64(durationMinutes) * 60_000
                    _ = db.addSession(title: title, subjectId: selectedSubjectId, startAt: startMs, endAt: endMs)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This overlaps with another planned study session.")
            }
        }
    }
}

private struct PlannerExamEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var db = PlannerDatabase.shared
    @State private var name = ""
    @State private var type = "University"
    @State private var examDate = Date().addingTimeInterval(30 * 86400)
    @State private var selectedSubjects: Set<Int64> = []

    var body: some View {
        NavigationStack {
            Form {
                TextField("Exam Name", text: $name)
                Picker("Type", selection: $type) {
                    ForEach(["Internal", "University", "Practical", "Viva", "Custom"], id: \.self) { t in
                        Text(t).tag(t)
                    }
                }
                DatePicker("Date", selection: $examDate, displayedComponents: .date)
                if !db.activeSubjects().isEmpty {
                    Section("Linked Subjects") {
                        ForEach(db.activeSubjects()) { sub in
                            Button {
                                if selectedSubjects.contains(sub.id) {
                                    selectedSubjects.remove(sub.id)
                                } else {
                                    selectedSubjects.insert(sub.id)
                                }
                            } label: {
                                HStack {
                                    Text(sub.name)
                                    Spacer()
                                    if selectedSubjects.contains(sub.id) {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add Exam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        _ = db.addExam(
                            name: name,
                            type: type,
                            examDate: PlannerDatabase.dateKey(for: examDate),
                            subjectIds: Array(selectedSubjects)
                        )
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

private struct PlannerReminderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var db = PlannerDatabase.shared

    var body: some View {
        NavigationStack {
            Form {
                Toggle("Session Reminder (15m before)", isOn: $db.reminderSettings.sessionEnabled)
                Toggle("Task Due Today (9:00 AM)", isOn: $db.reminderSettings.taskEnabled)
                Toggle("Task 1-Day Advance (9:00 AM)", isOn: $db.reminderSettings.taskAdvanceEnabled)
                Toggle("Exam Countdown (7d, 3d, 1d)", isOn: $db.reminderSettings.examEnabled)
            }
            .navigationTitle("Planner Reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
