import SwiftUI

struct PlannerView: View {
    @StateObject private var db = PlannerDatabase.shared
    @State private var showingAddExam = false
    @State private var showingAddTask = false
    @State private var showingAddTarget = false

    var body: some View {
        NavigationStack {
            List {
                if let nextExam = db.nextUpcomingExam {
                    Section("Next Exam") {
                        let days = Calendar.current.dateComponents(
                            [.day],
                            from: Calendar.current.startOfDay(for: Date()),
                            to: Calendar.current.startOfDay(for: nextExam.examDate)
                        ).day ?? 0
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(nextExam.title)
                                    .font(.headline)
                                    .foregroundStyle(MedVaultTheme.textPrimary)
                                Text("\(nextExam.category) · \(nextExam.examDate.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption)
                                    .foregroundStyle(MedVaultTheme.textSecondary)
                            }
                            Spacer()
                            Text("\(max(days, 0))d")
                                .font(.title2.bold().monospacedDigit())
                                .foregroundStyle(MedVaultTheme.accentAmber)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    let today = db.todayTargets()
                    if today.isEmpty {
                        Text("No daily targets set for today.")
                            .font(.subheadline)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        ForEach(today) { target in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(target.title)
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text("\(target.completedMinutes)/\(target.targetMinutes)m")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                                ProgressView(
                                    value: Double(target.completedMinutes),
                                    total: Double(max(target.targetMinutes, 1))
                                )
                                .tint(MedVaultTheme.accentPrimary)
                                HStack(spacing: 10) {
                                    Button("+15m") { db.logMinutes(for: target.id, minutes: 15) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    Button("+30m") { db.logMinutes(for: target.id, minutes: 30) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { indices in
                            for index in indices {
                                db.deleteTarget(id: today[index].id)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Today's Targets")
                        Spacer()
                        Button { showingAddTarget = true } label: {
                            Image(systemName: "plus")
                        }
                    }
                }

                Section {
                    if db.tasks.isEmpty {
                        Text("No revision tasks yet.")
                            .font(.subheadline)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        ForEach(db.tasks) { task in
                            Button {
                                db.toggleTask(id: task.id)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(task.isCompleted ? MedVaultTheme.accentGreen : MedVaultTheme.textSecondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(task.title)
                                            .strikethrough(task.isCompleted)
                                            .foregroundStyle(task.isCompleted ? MedVaultTheme.textSecondary : MedVaultTheme.textPrimary)
                                        Text("\(task.subject.isEmpty ? "General" : task.subject) · \(task.dueDate.formatted(date: .abbreviated, time: .omitted))")
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                            }
                        }
                        .onDelete { indices in
                            for index in indices {
                                db.deleteTask(id: db.tasks[index].id)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Revision Tasks")
                        Spacer()
                        Button { showingAddTask = true } label: {
                            Image(systemName: "plus")
                        }
                    }
                }

                Section {
                    if db.exams.isEmpty {
                        Text("No exams scheduled.")
                            .font(.subheadline)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        ForEach(db.exams) { exam in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(exam.title)
                                        .foregroundStyle(MedVaultTheme.textPrimary)
                                    Text(exam.category)
                                        .font(.caption)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                                Spacer()
                                Text(exam.examDate.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption)
                                    .foregroundStyle(MedVaultTheme.accentAmber)
                            }
                        }
                        .onDelete { indices in
                            for index in indices {
                                db.deleteExam(id: db.exams[index].id)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Exams")
                        Spacer()
                        Button { showingAddExam = true } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Planner")
            .sheet(isPresented: $showingAddExam) { AddExamSheet() }
            .sheet(isPresented: $showingAddTask) { AddTaskSheet() }
            .sheet(isPresented: $showingAddTarget) { AddTargetSheet() }
        }
    }
}

private struct AddExamSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var category = "NEET PG"
    @State private var date = Date().addingTimeInterval(30 * 86400)

    var body: some View {
        NavigationStack {
            Form {
                TextField("Exam Name", text: $title)
                TextField("Category (e.g. NEET PG, INI-CET)", text: $category)
                DatePicker("Exam Date", selection: $date, displayedComponents: .date)
            }
            .navigationTitle("Add Exam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        PlannerDatabase.shared.addExam(title: title, examDate: date, category: category)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

private struct AddTaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var subject = ""
    @State private var dueDate = Date()

    var body: some View {
        NavigationStack {
            Form {
                TextField("Revision Topic", text: $title)
                TextField("Subject (e.g. Pathology)", text: $subject)
                DatePicker("Due Date", selection: $dueDate, displayedComponents: .date)
            }
            .navigationTitle("Add Revision Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        PlannerDatabase.shared.addTask(title: title, subject: subject, dueDate: dueDate)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

private struct AddTargetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var targetMinutes = 60

    var body: some View {
        NavigationStack {
            Form {
                TextField("Target (e.g. Pharmacology Videos)", text: $title)
                Stepper("Goal: \(targetMinutes) minutes", value: $targetMinutes, in: 15...480, step: 15)
            }
            .navigationTitle("Add Daily Target")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        PlannerDatabase.shared.addDailyTarget(title: title, targetMinutes: targetMinutes)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
