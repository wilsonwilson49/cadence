import Foundation

// Pressure: how hard Cadence keeps after you. Onboarding asks four questions about how often you put things off and
// suggests one of four modes; Settings › Pressure changes it later. A mode is a set of ordinary settings (the checklist
// reminder, the check-in, how reminders alert you, how new tasks keep after you, blocking during focus), so changing
// any of them afterwards makes it "Custom". The same modes and questions are in model.js (PRESSURE_MODES).

enum PressureMode: String, CaseIterable, Identifiable {
    case light, steady, firm, maximum
    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Light"
        case .steady: return "Steady"
        case .firm: return "Firm"
        case .maximum: return "Maximum"
        }
    }
    /// A gauge that fills up from Light to Maximum.
    var symbol: String {
        switch self {
        case .light: return "gauge.with.dots.needle.0percent"
        case .steady: return "gauge.with.dots.needle.33percent"
        case .firm: return "gauge.with.dots.needle.67percent"
        case .maximum: return "gauge.with.dots.needle.100percent"
        }
    }
    /// Who it suits.
    var who: String {
        switch self {
        case .light: return "For people who rarely put things off and want Ostinary to stay quiet."
        case .steady: return "For people who sometimes put things off. These are Ostinary's usual settings."
        case .firm: return "For people who often put things off and find reminders easy to ignore."
        case .maximum: return "For people who put off most things and need reminders they can't brush aside."
        }
    }
    /// What it does, one sentence each.
    var does: [String] {
        switch self {
        case .light: return [
            "Task reminders come once, as a notification.",
            "There is no checklist reminder while you use your computer.",
            "A check-in opens when Ostinary starts, only if something is left.",
            "New tasks remind you once and then leave it to you.",
        ]
        case .steady: return [
            "Task reminders come as a notification and an on-screen banner.",
            "A checklist reminder comes every 30 minutes while something is left.",
            "A check-in opens when you start, wake or unlock your computer.",
            "New tasks remind you once and then leave it to you.",
        ]
        case .firm: return [
            "Task reminders come as a notification, a banner and a sound.",
            "A checklist reminder comes every 20 minutes while something is left.",
            "A check-in opens when you start, wake or unlock your computer.",
            "New tasks remind you again every 10 minutes until they are checked off (Persistent).",
        ]
        case .maximum: return [
            "Task reminders come as a notification, a banner and a sound.",
            "A checklist reminder comes every 15 minutes, with a sound, while something is left.",
            "A check-in opens when you start, wake or unlock your computer.",
            "New tasks open a window in the middle of the screen every 5 minutes until they are checked off (Pushy).",
            "On the Mac, your distracting apps and sites are blocked during focus and study sessions.",
        ]
        }
    }

    /// Sets everything the mode decides (and remembers it was picked). Tasks you already have are not changed.
    func apply(to s: inout AppSettings) {
        switch self {
        case .light:
            s.nudgeEnabled = false; s.nudgeIntervalMinutes = 60; s.nudgeChannels = [.notification]; s.nudgeOnlyWhenIncomplete = true
            s.checkInOnLaunch = true; s.checkInOnWake = false; s.checkInOnUnlock = false; s.checkInOnlyWhenIncomplete = true
            s.checkInChannels = [.checkIn]
            s.defaultChannels = [.notification]
            s.defaultNag = NagLevel.normal.rawValue; s.defaultNagEvery = 10
            s.blockDuringFocus = false
        case .steady:
            s.nudgeEnabled = true; s.nudgeIntervalMinutes = 30; s.nudgeChannels = [.notification, .banner]; s.nudgeOnlyWhenIncomplete = true
            s.checkInOnLaunch = true; s.checkInOnWake = true; s.checkInOnUnlock = true; s.checkInOnlyWhenIncomplete = false
            s.checkInChannels = [.checkIn, .sound]
            s.defaultChannels = [.notification, .banner]
            s.defaultNag = NagLevel.normal.rawValue; s.defaultNagEvery = 10
            s.blockDuringFocus = false
        case .firm:
            s.nudgeEnabled = true; s.nudgeIntervalMinutes = 20; s.nudgeChannels = [.notification, .banner]; s.nudgeOnlyWhenIncomplete = true
            s.checkInOnLaunch = true; s.checkInOnWake = true; s.checkInOnUnlock = true; s.checkInOnlyWhenIncomplete = false
            s.checkInChannels = [.checkIn, .sound]
            s.defaultChannels = [.notification, .banner, .sound]
            s.defaultNag = NagLevel.persistent.rawValue; s.defaultNagEvery = 10
            s.blockDuringFocus = false
        case .maximum:
            s.nudgeEnabled = true; s.nudgeIntervalMinutes = 15; s.nudgeChannels = [.notification, .banner, .sound]; s.nudgeOnlyWhenIncomplete = true
            s.checkInOnLaunch = true; s.checkInOnWake = true; s.checkInOnUnlock = true; s.checkInOnlyWhenIncomplete = false
            s.checkInChannels = [.checkIn, .sound]
            s.defaultChannels = [.notification, .banner, .sound]
            s.defaultNag = NagLevel.pushy.rawValue; s.defaultNagEvery = 5
            s.blockDuringFocus = true
        }
        s.pressureMode = rawValue
    }

    /// The mode the settings match now, or nil if some of them were changed by hand ("Custom").
    static func current(_ s: AppSettings) -> PressureMode? {
        allCases.first { m in var t = s; m.apply(to: &t); return signature(t) == signature(s) }
    }

    /// What a mode decides, leaving out what doesn't matter: how often and how a nudge comes when nudges are off,
    /// and how often a task keeps after you when it doesn't.
    private static func signature(_ s: AppSettings) -> [String] {
        let set = { (c: Set<AlertChannel>) in c.map(\.rawValue).sorted().joined(separator: ",") }
        let nag = NagLevel(rawValue: s.defaultNag) ?? .normal
        return [
            "\(s.nudgeEnabled)",
            s.nudgeEnabled ? "\(s.nudgeIntervalMinutes) \(set(s.nudgeChannels)) \(s.nudgeOnlyWhenIncomplete)" : "",
            "\(s.checkInOnLaunch) \(s.checkInOnWake) \(s.checkInOnUnlock) \(s.checkInOnlyWhenIncomplete) \(set(s.checkInChannels))",
            set(s.defaultChannels),
            nag.rawValue, nag == .normal ? "" : "\(s.defaultNagEvery)",
            "\(s.blockDuringFocus)",
        ]
    }
}

/// The onboarding questions. Each answer counts 0 to 3 (the first is the least prone to putting things off), and the
/// total picks the suggested mode.
enum PressureQuiz {
    struct Question: Identifiable {
        let id: Int
        let text: String
        let answers: [String]
    }
    static let questions: [Question] = [
        Question(id: 0, text: "When something is due in a week, when do you usually start it?",
                 answers: ["Within a day or two", "A few days before it's due", "The day before", "The night before, or after it's due"]),
        Question(id: 1, text: "How often do you put off something you planned to do that day?",
                 answers: ["Rarely", "Sometimes", "Often", "Almost every day"]),
        Question(id: 2, text: "When a reminder goes off while you're busy with something else, what usually happens?",
                 answers: ["I do the task soon after", "I get to it later that day", "I forget about it until much later", "I dismiss it and carry on"]),
        Question(id: 3, text: "Once you start scrolling, watching videos or gaming, how hard is it to stop?",
                 answers: ["Easy", "Usually fine", "Hard", "Very hard"]),
    ]

    /// 0–2 Light, 3–5 Steady, 6–8 Firm, 9–12 Maximum. Unanswered questions count as the middle (1.5).
    static func suggestion(_ answers: [Int?]) -> PressureMode {
        let total = questions.indices.reduce(0.0) { sum, i in sum + (i < answers.count ? answers[i].map(Double.init) ?? 1.5 : 1.5) }
        switch total {
        case ..<3: return .light
        case ..<6: return .steady
        case ..<9: return .firm
        default: return .maximum
        }
    }
}
