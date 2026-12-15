import Foundation
import SwiftUI

struct PlannerTask: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var subject: String
    var dueDate: Date?
    var priority: String
    var durationMinutes: Int
    var notes: String
    var isCompleted: Bool = false
    var createdAt: Date = Date()
}

@MainActor
final class StudyPlannerStore: ObservableObject {
    @Published private(set) var tasks: [PlannerTask] = []

    private let storageKey = "medvault.planner.tasks"

    init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([PlannerTask].self, from: data) {
            tasks = saved
        }
    }

    func save(_ task: PlannerTask) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.insert(task, at: 0)
        }
        tasks.sort {
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            switch ($0.dueDate, $1.dueDate) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return $0.createdAt > $1.createdAt
            }
        }
        persist()
    }

    func toggle(_ task: PlannerTask) {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        tasks[index].isCompleted.toggle()
        persist()
    }

    func delete(_ task: PlannerTask) {
        tasks.removeAll { $0.id == task.id }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(tasks) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

struct StudyPlannerView: View {
    @EnvironmentObject private var planner: StudyPlannerStore
    @State private var selectedFilter = "All"
    @State private var editingTask: PlannerTask?
    @State private var showingNewTask = false

    private var filteredTasks: [PlannerTask] {
        switch selectedFilter {
        case "Pending": return planner.tasks.filter { !$0.isCompleted }
        case "Completed": return planner.tasks.filter { $0.isCompleted }
        default: return planner.tasks
        }
    }

    private var completion: Double {
        guard !planner.tasks.isEmpty else { return 0 }
        return Double(planner.tasks.filter(\.isCompleted).count) / Double(planner.tasks.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            header
            LiquidCard(tint: MedVaultTheme.accent) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("STUDY PROGRESS")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(MedVaultTheme.secondaryText)
                        Spacer()
                        Text("\(Int(completion * 100))%")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(MedVaultTheme.accent)
                    }
                    ProgressView(value: completion)
                        .tint(MedVaultTheme.accent)
                    Text("\(planner.tasks.filter(\.isCompleted).count) of \(planner.tasks.count) tasks completed")
                        .font(.system(size: 11))
                        .foregroundStyle(MedVaultTheme.secondaryText)
                }
            }

            Picker("Filter", selection: $selectedFilter) {
                Text("All").tag("All")
                Text("Pending").tag("Pending")
                Text("Completed").tag("Completed")
            }
            .pickerStyle(.segmented)

            if filteredTasks.isEmpty {
                Spacer()
                LiquidCard(tint: MedVaultTheme.secondaryText) {
                    VStack(spacing: 9) {
                        Image(systemName: "calendar.badge.checkmark").font(.system(size: 28)).foregroundStyle(MedVaultTheme.secondaryText)
                        Text(selectedFilter == "Completed" ? "No completed tasks" : "No study tasks yet")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Text("Add study goals, revision work and exam preparation tasks.")
                            .font(.system(size: 12)).foregroundStyle(MedVaultTheme.secondaryText).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(filteredTasks) { task in
                            taskRow(task)
                        }
                    }
                    .padding(.bottom, 100)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MedVaultTheme.background)
        .sheet(isPresented: $showingNewTask) {
            PlannerTaskEditor(task: nil)
                .environmentObject(planner)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingTask) { task in
            PlannerTaskEditor(task: task)
                .environmentObject(planner)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Study Planner")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("PLAN · TRACK · REVISE")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(MedVaultTheme.secondaryText)
            }
            Spacer()
            Button { showingNewTask = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 40, height: 40)
                    .background(MedVaultTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private func taskRow(_ task: PlannerTask) -> some View {
        HStack(spacing: 10) {
            Button { planner.toggle(task) } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21))
                    .foregroundStyle(task.isCompleted ? MedVaultTheme.teal : MedVaultTheme.secondaryText)
            }
            .buttonStyle(.plain)

            Button { editingTask = task } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(task.isCompleted ? MedVaultTheme.secondaryText : .white)
                        .strikethrough(task.isCompleted)
                        .lineLimit(2)
                    HStack(spacing: 7) {
                        if !task.subject.isEmpty {
                            Text(task.subject)
                        }
                        if let dueDate = task.dueDate {
                            Text("·")
                            Text(dueDate.formatted(date: .abbreviated, time: .omitted))
                        }
                        Text("·")
                        Text(task.priority)
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(MedVaultTheme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Menu {
                Button { editingTask = task } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) { planner.delete(task) } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MedVaultTheme.secondaryText)
                    .frame(width: 30, height: 34)
            }
        }
        .padding(12)
        .background(MedVaultTheme.surface.opacity(0.86), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.06)))
    }
}

private struct PlannerTaskEditor: View {
    @EnvironmentObject private var planner: StudyPlannerStore
    @Environment(\.dismiss) private var dismiss
    let task: PlannerTask?

    @State private var title: String
    @State private var subject: String
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var priority: String
    @State private var duration: Int
    @State private var notes: String

    init(task: PlannerTask?) {
        self.task = task
        _title = State(initialValue: task?.title ?? "")
        _subject = State(initialValue: task?.subject ?? "")
        _hasDueDate = State(initialValue: task?.dueDate != nil)
        _dueDate = State(initialValue: task?.dueDate ?? Calendar.current.startOfDay(for: Date()))
        _priority = State(initialValue: task?.priority ?? "Normal")
        _duration = State(initialValue: task?.durationMinutes ?? 45)
        _notes = State(initialValue: task?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Study task") {
                    TextField("Task title", text: $title)
                    TextField("Subject", text: $subject)
                    Picker("Priority", selection: $priority) {
                        Text("Low").tag("Low")
                        Text("Normal").tag("Normal")
                        Text("High").tag("High")
                    }
                    Stepper("Planned duration: \(duration) min", value: $duration, in: 5...600, step: 5)
                }

                Section("Due date") {
                    Toggle("Set due date", isOn: $hasDueDate)
                    if hasDueDate {
                        DatePicker("Due", selection: $dueDate, displayedComponents: .date)
                    }
                }

                Section("Notes") {
                    TextEditor(text: $notes)
                        .frame(minHeight: 90)
                }
            }
            .scrollContentBackground(.hidden)
            .background(MedVaultTheme.background)
            .navigationTitle(task == nil ? "New task" : "Edit task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let saved = PlannerTask(
                            id: task?.id ?? UUID().uuidString,
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
                            dueDate: hasDueDate ? dueDate : nil,
                            priority: priority,
                            durationMinutes: duration,
                            notes: notes,
                            isCompleted: task?.isCompleted ?? false,
                            createdAt: task?.createdAt ?? Date()
                        )
                        planner.save(saved)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct RevisionQueueView: View {
    @EnvironmentObject private var planner: StudyPlannerStore
    @State private var selectedTask: PlannerTask?

    private var revisionTasks: [PlannerTask] {
        planner.tasks.filter { !$0.isCompleted }
            .sorted {
                switch ($0.dueDate, $1.dueDate) {
                case let (a?, b?): return a < b
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return $0.createdAt < $1.createdAt
                }
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Rapid Revision")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("YOUR PENDING REVISION QUEUE")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(MedVaultTheme.secondaryText)
            }
            if revisionTasks.isEmpty {
                Spacer()
                LiquidCard(tint: MedVaultTheme.teal) {
                    VStack(spacing: 9) {
                        Image(systemName: "checkmark.seal").font(.system(size: 29)).foregroundStyle(MedVaultTheme.teal)
                        Text("Revision queue is clear")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Text("Incomplete tasks from your planner will appear here.")
                            .font(.system(size: 12)).foregroundStyle(MedVaultTheme.secondaryText).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(revisionTasks) { task in
                            HStack(spacing: 10) {
                                Button { planner.toggle(task) } label: {
                                    Image(systemName: "circle")
                                        .font(.system(size: 21))
                                        .foregroundStyle(MedVaultTheme.secondaryText)
                                }
                                .buttonStyle(.plain)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(task.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                    Text([task.subject, task.dueDate?.formatted(date: .abbreviated, time: .omitted) ?? "Unscheduled", task.priority].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.system(size: 10)).foregroundStyle(MedVaultTheme.secondaryText)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .background(MedVaultTheme.surface.opacity(0.86), in: RoundedRectangle(cornerRadius: 15))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MedVaultTheme.background)
    }
}
