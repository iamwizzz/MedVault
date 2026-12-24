import SwiftUI

struct QBankPracticeView: View {
    enum Pool: String, CaseIterable, Identifiable {
        case all = "All"
        case mistakes = "Mistakes"
        case saved = "Saved"
        var id: String { rawValue }
    }

    let dailyMode: Bool

    @StateObject private var store = QBankStore.shared
    @State private var pool: Pool = .all
    @State private var selectedSubject: String = "All"
    @State private var timedMode = false
    @State private var secondsRemaining = 30
    @State private var currentIndex = 0
    @State private var selectedOption: Int?
    @State private var revealed = false
    @State private var factIndex = 0
    @State private var timerActive = true
    @State private var plannerToast = false

    private var subjects: [String] {
        ["All"] + Array(Set(store.starterMcqs.map(\.subject))).sorted()
    }

    private var filteredQuestions: [MedVaultMcq] {
        if dailyMode {
            return [store.dailyMcq()]
        }
        var base = store.starterMcqs
        switch pool {
        case .all: break
        case .mistakes: base = base.filter { store.mistakeIds.contains($0.id) }
        case .saved: base = base.filter { store.bookmarkedIds.contains($0.id) }
        }
        if selectedSubject != "All" {
            base = base.filter { $0.subject == selectedSubject }
        }
        return base
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statsHeader

                if !dailyMode {
                    Picker("Pool", selection: $pool) {
                        Text("All").tag(Pool.all)
                        Text("Mistakes (\(store.mistakeIds.count))").tag(Pool.mistakes)
                        Text("Saved (\(store.bookmarkedIds.count))").tag(Pool.saved)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: pool) { _ in resetQuestionState() }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(subjects, id: \.self) { subject in
                                Button(subject) {
                                    selectedSubject = subject
                                    resetQuestionState()
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selectedSubject == subject ? MedVaultTheme.accentPrimary : MedVaultTheme.bgSurfacePrimary)
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                            }
                        }
                    }

                    Toggle("Timed Mode (30s / question)", isOn: $timedMode)
                        .font(.subheadline)
                        .onChange(of: timedMode) { _ in resetTimer() }
                }

                if filteredQuestions.isEmpty {
                    Text("No MCQs match this filter yet.")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                        .padding(.vertical, 24)
                } else {
                    let q = filteredQuestions[currentIndex % filteredQuestions.count]
                    questionCard(q)
                }

                highYieldFactCard
            }
            .padding(16)
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(dailyMode ? "Daily Dose" : "QBank Practice")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            while timerActive {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if timedMode && !revealed && !filteredQuestions.isEmpty {
                    if secondsRemaining > 0 {
                        secondsRemaining -= 1
                    } else {
                        let q = filteredQuestions[currentIndex % filteredQuestions.count]
                        submitAnswer(for: q)
                    }
                }
            }
        }
        .onDisappear { timerActive = false }
    }

    private var statsHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(dailyMode ? "Streak: \(store.streak)d" : "Solved: \(store.totalAttempted)")
                    .font(.headline)
                Text("Accuracy: \(store.accuracyPercent)%")
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
            }
            Spacer()
            if dailyMode && store.dailyCompletedToday {
                Label("Done", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(MedVaultTheme.accentGreen)
            }
        }
        .padding(14)
        .background(MedVaultTheme.bgSurfacePrimary)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func questionCard(_ q: MedVaultMcq) -> some View {
        let isBookmarked = store.bookmarkedIds.contains(q.id)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(q.subject.uppercased())
                    .font(.caption.bold())
                    .foregroundStyle(MedVaultTheme.accentPrimary)
                Spacer()
                if timedMode && !revealed {
                    Text("\(secondsRemaining)s")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(secondsRemaining <= 8 ? MedVaultTheme.accentRed : MedVaultTheme.accentAmber)
                }
                Text("MCQ \((currentIndex % filteredQuestions.count) + 1)/\(filteredQuestions.count)")
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                Button {
                    store.toggleBookmark(mcqId: q.id)
                } label: {
                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(isBookmarked ? MedVaultTheme.accentAmber : MedVaultTheme.textSecondary)
                }
            }

            Text(q.question)
                .font(.body.weight(.medium))
                .foregroundStyle(MedVaultTheme.textPrimary)

            VStack(spacing: 8) {
                ForEach(Array(q.options.enumerated()), id: \.offset) { idx, opt in
                    Button {
                        guard !revealed else { return }
                        selectedOption = idx
                    } label: {
                        HStack {
                            Text(opt)
                                .font(.subheadline)
                                .foregroundStyle(MedVaultTheme.textPrimary)
                                .multilineTextAlignment(.leading)
                            Spacer()
                        }
                        .padding(12)
                        .background(optionBackground(idx: idx, answerIndex: q.answerIndex))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(selectedOption == idx ? MedVaultTheme.accentPrimary : MedVaultTheme.borderHairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if !revealed {
                Button("Check Answer") {
                    submitAnswer(for: q)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedOption == nil)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Explanation")
                        .font(.caption.bold())
                        .foregroundStyle(MedVaultTheme.accentGreen)
                    Text(q.explanation)
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)

                    if selectedOption != q.answerIndex {
                        Button {
                            PlannerDatabase.shared.quickAddRevisionTask(
                                title: "Review MCQ: \(q.subject)",
                                subject: q.subject
                            )
                            plannerToast = true
                        } label: {
                            Label(plannerToast ? "Added to Revision Planner" : "Add to Revision Planner", systemImage: "calendar.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .tint(MedVaultTheme.accentAmber)
                    }

                    if !dailyMode {
                        Button("Next Question") {
                            currentIndex += 1
                            selectedOption = nil
                            revealed = false
                            plannerToast = false
                            resetTimer()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(16)
        .background(MedVaultTheme.bgSurfacePrimary)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var highYieldFactCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("High-Yield Fact", systemImage: "lightbulb.fill")
                    .font(.caption.bold())
                    .foregroundStyle(MedVaultTheme.accentAmber)
                Spacer()
                Button("Another fact") {
                    factIndex = (factIndex + 1) % store.highYieldFacts.count
                }
                .font(.caption)
            }
            Text(store.highYieldFacts[factIndex % store.highYieldFacts.count])
                .font(.subheadline)
                .foregroundStyle(MedVaultTheme.textPrimary)
        }
        .padding(14)
        .background(MedVaultTheme.bgSurfacePrimary)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func optionBackground(idx: Int, answerIndex: Int) -> Color {
        guard revealed else {
            return selectedOption == idx ? MedVaultTheme.accentPrimary.opacity(0.22) : MedVaultTheme.bgSurfaceSecondary
        }
        if idx == answerIndex {
            return MedVaultTheme.accentGreen.opacity(0.25)
        }
        if idx == selectedOption {
            return MedVaultTheme.accentRed.opacity(0.25)
        }
        return MedVaultTheme.bgSurfaceSecondary
    }

    private func submitAnswer(for q: MedVaultMcq) {
        revealed = true
        let isCorrect = (selectedOption == q.answerIndex)
        store.recordAttempt(mcqId: q.id, correct: isCorrect, dailyMode: dailyMode)
    }

    private func resetQuestionState() {
        currentIndex = 0
        selectedOption = nil
        revealed = false
        plannerToast = false
        resetTimer()
    }

    private func resetTimer() {
        secondsRemaining = 30
    }
}
