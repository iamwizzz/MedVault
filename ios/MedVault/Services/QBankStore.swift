import Foundation

@MainActor
final class QBankStore: ObservableObject {
    static let shared = QBankStore()

    struct AttemptEntry: Codable {
        let id: String
        let correct: Bool
        let ts: Int64
    }

    @Published private(set) var streak: Int = 0
    @Published private(set) var dailyCompletedToday: Bool = false
    @Published private(set) var totalAttempted: Int = 0
    @Published private(set) var totalCorrect: Int = 0
    @Published private(set) var mistakeIds: Set<String> = []
    @Published private(set) var bookmarkedIds: Set<String> = []
    @Published private(set) var attemptHistory: [AttemptEntry] = []

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let streak = "qbank_streak"
        static let lastDailyDate = "qbank_last_daily_date"
        static let totalAttempted = "qbank_total_attempted"
        static let totalCorrect = "qbank_total_correct"
        static let mistakes = "qbank_mistake_ids"
        static let bookmarks = "qbank_bookmark_ids"
        static let history = "qbank_attempt_history"
    }

    var accuracyPercent: Int {
        totalAttempted <= 0 ? 0 : (totalCorrect * 100 / totalAttempted)
    }

    let starterMcqs: [MedVaultMcq] = [
        MedVaultMcq(
            id: "1",
            subject: "Pathology",
            question: "A 54-year-old smoker presents with central lung mass and hyponatremia (Na+ 121 mEq/L). Serum osmolality is low and urine osmolality is inappropriately elevated. Which tumor is most likely?",
            options: ["Adenocarcinoma", "Small cell lung carcinoma", "Squamous cell carcinoma", "Bronchial carcinoid"],
            answerIndex: 1,
            explanation: "Small cell lung carcinoma (SCLC) is classically central and associated with paraneoplastic SIADH (euvolemic hyponatremia with high urine osmolality)."
        ),
        MedVaultMcq(
            id: "2",
            subject: "Pharmacology",
            question: "Which antiarrhythmic drug causes pulmonary fibrosis, thyroid dysfunction (both hypo- and hyperthyroidism), and corneal microdeposits?",
            options: ["Sotalol", "Amiodarone", "Procainamide", "Flecainide"],
            answerIndex: 1,
            explanation: "Amiodarone has a high iodine content and long half-life, causing pulmonary fibrosis, hypo/hyperthyroidism, hepatotoxicity, and corneal whorl-like deposits."
        ),
        MedVaultMcq(
            id: "3",
            subject: "Medicine",
            question: "A patient with infective endocarditis develops new-onset PR prolongation on ECG. What is the most concerning complication?",
            options: ["Perivalvular aortic root abscess", "Cardiac tamponade", "Left atrial myxoma", "Pulmonary embolism"],
            answerIndex: 0,
            explanation: "New PR prolongation or heart block in aortic valve endocarditis indicates extension of infection into the membranous septum/AV node (perivalvular abscess)."
        ),
        MedVaultMcq(
            id: "4",
            subject: "Anatomy",
            question: "Winged scapula (medial border protrusion when pushing against a wall) results from injury to which nerve?",
            options: ["Axillary nerve", "Long thoracic nerve", "Thoracodorsal nerve", "Suprascapular nerve"],
            answerIndex: 1,
            explanation: "The long thoracic nerve (C5-C7) innervates the serratus anterior, which holds the medial border of the scapula against the thoracic wall."
        ),
        MedVaultMcq(
            id: "5",
            subject: "Microbiology",
            question: "A neonate develops meningitis 5 days after birth. CSF culture grows Gram-positive rods exhibiting tumbling motility at 25°C. What is the organism?",
            options: ["Streptococcus agalactiae", "Listeria monocytogenes", "Escherichia coli", "Haemophilus influenzae"],
            answerIndex: 1,
            explanation: "Listeria monocytogenes is a facultative intracellular Gram-positive rod showing characteristic tumbling motility at room temperature (25°C)."
        ),
        MedVaultMcq(
            id: "6",
            subject: "Biochemistry",
            question: "Which enzyme deficiency leads to accumulation of homogentisic acid, causing dark urine on standing and ochronosis?",
            options: ["Phenylalanine hydroxylase", "Homogentisate 1,2-dioxygenase", "Tyrosinase", "Cystathionine beta-synthase"],
            answerIndex: 1,
            explanation: "Alkaptonuria is caused by homogentisate 1,2-dioxygenase deficiency, leading to pigmented cartilage (ochronosis) and urine turning black upon alkalinization/standing."
        ),
        MedVaultMcq(
            id: "7",
            subject: "OBG",
            question: "A 28-year-old G1P0 at 34 weeks presents with BP 164/110 mmHg, severe headache, and epigastric pain. What is the drug of choice to prevent eclamptic seizures?",
            options: ["Labetalol", "Magnesium sulfate", "Phenytoin", "Nifedipine"],
            answerIndex: 1,
            explanation: "Magnesium sulfate is the drug of choice for seizure prophylaxis and treatment in severe preeclampsia and eclampsia."
        ),
        MedVaultMcq(
            id: "8",
            subject: "Surgery",
            question: "Charcot's triad in acute cholangitis consists of fever, jaundice, and which third finding?",
            options: ["Hypotension", "Right upper quadrant pain", "Altered mental status", "Palpable gallbladder"],
            answerIndex: 1,
            explanation: "Charcot's triad = Fever + Jaundice + RUQ pain. Adding hypotension and altered mental status forms Reynolds' pentad."
        )
    ]

    let highYieldFacts: [String] = [
        "SIADH: Urine Na+ > 40 mEq/L, Urine Osm > 100 mOsm/kg, Serum Osm < 275 mOsm/kg with clinical euvolemia.",
        "Beck's Triad (Cardiac Tamponade): Hypotension, JVD, Muffled heart sounds.",
        "Cushing's Triad (Raised ICP): Hypertension (widened pulse pressure), Bradycardia, Irregular respirations.",
        "Virchow's Triad (Thrombosis): Endothelial injury, Stasis of blood flow, Hypercoagulability.",
        "Whipple's Triad (Insulinoma): Fasting hypoglycemia, symptoms of hypoglycemia, relief with glucose administration.",
        "Parkland Formula (Burns): 4 mL × weight (kg) × %TBSA; give half in first 8 hours from time of burn."
    ]

    private init() {
        load()
    }

    func dailyMcq() -> MedVaultMcq {
        let epochDays = Int(Date().timeIntervalSince1970 / 86400)
        let idx = abs(epochDays) % starterMcqs.count
        return starterMcqs[idx]
    }

    func recordAttempt(mcqId: String, correct: Bool, dailyMode: Bool) {
        let today = Self.todayString()
        let yesterday = Self.yesterdayString()
        let lastDaily = defaults.string(forKey: Keys.lastDailyDate) ?? ""

        if dailyMode && lastDaily != today {
            streak = (lastDaily == yesterday) ? streak + 1 : 1
            defaults.set(streak, forKey: Keys.streak)
            defaults.set(today, forKey: Keys.lastDailyDate)
            dailyCompletedToday = true
        }

        totalAttempted += 1
        if correct {
            totalCorrect += 1
            mistakeIds.remove(mcqId)
        } else {
            mistakeIds.insert(mcqId)
        }

        attemptHistory.append(AttemptEntry(id: mcqId, correct: correct, ts: Int64(Date().timeIntervalSince1970 * 1000)))
        if attemptHistory.count > 200 {
            attemptHistory = Array(attemptHistory.suffix(200))
        }

        save()
    }

    @discardableResult
    func toggleBookmark(mcqId: String) -> Bool {
        let added: Bool
        if bookmarkedIds.contains(mcqId) {
            bookmarkedIds.remove(mcqId)
            added = false
        } else {
            bookmarkedIds.insert(mcqId)
            added = true
        }
        defaults.set(Array(bookmarkedIds), forKey: Keys.bookmarks)
        return added
    }

    // MARK: - Backup Support

    func exportBackupDict() -> [String: Any] {
        let historyData = (try? JSONEncoder().encode(attemptHistory)) ?? Data()
        let historyStr = String(data: historyData, encoding: .utf8) ?? "[]"
        return [
            "streak": streak,
            "lastDailyDate": defaults.string(forKey: Keys.lastDailyDate) ?? "",
            "totalAttempted": totalAttempted,
            "totalCorrect": totalCorrect,
            "mistakes": Array(mistakeIds),
            "bookmarks": Array(bookmarkedIds),
            "history": historyStr
        ]
    }

    func restoreFromBackupDict(_ dict: [String: Any]) {
        let s = (dict["streak"] as? NSNumber)?.intValue ?? 0
        let last = dict["lastDailyDate"] as? String ?? ""
        let attempted = (dict["totalAttempted"] as? NSNumber)?.intValue ?? 0
        let correct = (dict["totalCorrect"] as? NSNumber)?.intValue ?? 0
        let mistakes = dict["mistakes"] as? [String] ?? []
        let bookmarks = dict["bookmarks"] as? [String] ?? []
        let historyStr = dict["history"] as? String ?? "[]"

        defaults.set(s, forKey: Keys.streak)
        defaults.set(last, forKey: Keys.lastDailyDate)
        defaults.set(attempted, forKey: Keys.totalAttempted)
        defaults.set(correct, forKey: Keys.totalCorrect)
        defaults.set(mistakes, forKey: Keys.mistakes)
        defaults.set(bookmarks, forKey: Keys.bookmarks)
        if let data = historyStr.data(using: .utf8) {
            defaults.set(data, forKey: Keys.history)
        }
        load()
    }

    private func load() {
        let today = Self.todayString()
        let yesterday = Self.yesterdayString()
        let lastDaily = defaults.string(forKey: Keys.lastDailyDate) ?? ""
        let rawStreak = defaults.integer(forKey: Keys.streak)

        streak = (lastDaily == today || lastDaily == yesterday) ? rawStreak : 0
        dailyCompletedToday = (lastDaily == today)
        totalAttempted = defaults.integer(forKey: Keys.totalAttempted)
        totalCorrect = defaults.integer(forKey: Keys.totalCorrect)
        mistakeIds = Set(defaults.array(forKey: Keys.mistakes) as? [String] ?? [])
        bookmarkedIds = Set(defaults.array(forKey: Keys.bookmarks) as? [String] ?? [])
        if let data = defaults.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([AttemptEntry].self, from: data) {
            attemptHistory = decoded
        }
    }

    private func save() {
        defaults.set(totalAttempted, forKey: Keys.totalAttempted)
        defaults.set(totalCorrect, forKey: Keys.totalCorrect)
        defaults.set(Array(mistakeIds), forKey: Keys.mistakes)
        defaults.set(Array(bookmarkedIds), forKey: Keys.bookmarks)
        if let data = try? JSONEncoder().encode(attemptHistory) {
            defaults.set(data, forKey: Keys.history)
        }
    }

    private static func todayString() -> String {
        PlannerDatabase.dateKey(for: Date())
    }

    private static func yesterdayString() -> String {
        let y = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        return PlannerDatabase.dateKey(for: y)
    }
}
