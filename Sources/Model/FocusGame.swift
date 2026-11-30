import Foundation

/// A long-term goal focus sessions can be for (Meaning). Same JSON on the web.
struct FocusGoal: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var title: String
}

/// Focus as a game, after Yu-kai Chou's Octalysis framework: eight core drives, one thing for each. Everything is worked
/// out from the focus sessions themselves (nothing else is stored, except goals and which drives are hidden), so every
/// device agrees and nothing can be won by anything but sessions. Same rules as web/public/js/game.js.
enum FocusGame {
    /// Quests, finds and their points start here; sessions before it count for badges, streaks and the piece.
    static let since = "2026-11-29"

    enum Drive: String, CaseIterable, Identifiable {
        case meaning, accomplishment, creativity, ownership, social, scarcity, curiosity, avoidance
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var sub: String {
            switch self {
            case .meaning: "Epic meaning and calling"
            case .accomplishment: "Development and accomplishment"
            case .creativity: "Empowerment of creativity and feedback"
            case .ownership: "Ownership and possession"
            case .social: "Social influence and relatedness"
            case .scarcity: "Scarcity and impatience"
            case .curiosity: "Unpredictability and curiosity"
            case .avoidance: "Loss and avoidance"
            }
        }
        var thing: String {
            switch self {
            case .meaning: "Goals"; case .accomplishment: "Badges"; case .creativity: "Challenges"; case .ownership: "Your piece"
            case .social: "Pace"; case .scarcity: "Daily quests"; case .curiosity: "Finds"; case .avoidance: "Streak"
            }
        }
        var text: String {
            switch self {
            case .meaning: "A session can be for a long-term goal. The hours add up toward it."
            case .accomplishment: "Badges are for totals and records in your sessions."
            case .creativity: "You choose a challenge for a session, and see during it whether it still holds."
            case .ownership: "Each session writes a note of a piece of music, and the terms you find are kept in a collection."
            case .social: "This week is compared with your last week at the same point, and a summary can be copied to share."
            case .scarcity: "Three quests a day, gone at midnight."
            case .curiosity: "A focused session of 15 minutes or more may turn up a musical term."
            case .avoidance: "Days in a row with a session. Every 7 days earns a rest day, which covers a missed day."
            }
        }
        var symbol: String {
            switch self {
            case .meaning: "flag"; case .accomplishment: "rosette"; case .creativity: "slider.horizontal.3"; case .ownership: "music.note"
            case .social: "person.2"; case .scarcity: "hourglass"; case .curiosity: "questionmark.diamond"; case .avoidance: "flame"
            }
        }
    }

    /// 32-bit FNV-1a of a string: the same on every device, so "random" picks agree everywhere.
    static func hash(_ s: String) -> UInt32 {
        s.utf8.reduce(UInt32(0x811c9dc5)) { ($0 ^ UInt32($1)) &* 0x01000193 }
    }

    private static func day(_ s: FocusSession) -> String { DateKey.string(s.startedAt) }
    private static func mins(_ l: [FocusSession]) -> Int { l.reduce(0) { $0 + $1.actualMinutes } }
    private static func hour(_ s: FocusSession) -> Int { Calendar.current.component(.hour, from: s.startedAt) }

    // MARK: 6. Scarcity: daily quests

    struct Quest: Identifiable, Hashable {
        let id: String, title: String, points: Int, target: Int, value: Int
        var done: Bool { value >= target }
    }
    struct QuestDay { let key: String; let quests: [Quest]; let done: Int; let points: Int }
    static let questAll = 15

    private typealias QuestKind = (id: String, title: String, points: Int, target: Int, value: ([FocusSession]) -> Int)
    private static let questKinds: [[QuestKind]] = [
        [("m25", "Focus for 25 minutes", 10, 25, mins), ("m60", "Focus for 60 minutes", 15, 60, mins), ("m120", "Focus for 2 hours", 25, 120, mins)],
        [("s2", "Do 2 sessions of 15 minutes or more", 10, 2, { $0.filter { $0.actualMinutes >= 15 }.count }),
         ("s3", "Do 3 sessions of 15 minutes or more", 15, 3, { $0.filter { $0.actualMinutes >= 15 }.count }),
         ("t1", "Finish a task in a session", 10, 1, { $0.reduce(0) { $0 + $1.finishedIds.count } }),
         ("t3", "Finish 3 tasks in sessions", 20, 3, { $0.reduce(0) { $0 + $1.finishedIds.count } })],
        [("p90", "Stay 90% focused for 25 minutes", 15, 1, { $0.filter { $0.actualMinutes >= 25 && $0.focusPercent >= 90 }.count }),
         ("am", "Start a session of 15 minutes before noon", 10, 1, { $0.filter { $0.actualMinutes >= 15 && hour($0) < 12 }.count }),
         ("np", "Focus for 25 minutes without a pause", 10, 1, { $0.filter { $0.actualMinutes >= 25 && ($0.pauses ?? []).isEmpty }.count }),
         ("ch", "Keep a challenge", 15, 1, { $0.filter(\.challengeMet).count })],
    ]

    /// The three quests of a day ("yyyy-MM-dd"), with how far along that day's sessions are.
    static func quests(on key: String, _ sessions: [FocusSession]) -> QuestDay {
        let list = sessions.filter { day($0) == key }
        let quests = questKinds.enumerated().map { i, group -> Quest in
            let q = group[Int(hash("\(key)|quest|\(i)") % UInt32(group.count))]
            return Quest(id: q.id, title: q.title, points: q.points, target: q.target, value: min(q.value(list), q.target))
        }
        let done = quests.filter(\.done).count
        let points = key >= since ? quests.reduce(0) { $0 + ($1.done ? $1.points : 0) } + (done == 3 ? questAll : 0) : 0
        return QuestDay(key: key, quests: quests, done: done, points: points)
    }
    static func questPoints(_ sessions: [FocusSession]) -> Int {
        Dictionary(grouping: sessions.filter { day($0) >= since }, by: day).reduce(0) { $0 + quests(on: $1.key, $1.value).points }
    }

    // MARK: 7. Curiosity and 4. Ownership: finds

    enum Tier: String { case common, uncommon, rare
        var title: String { rawValue.capitalized }
        var points: Int { switch self { case .common: 0; case .uncommon: 5; case .rare: 15 } }
    }
    struct Card: Identifiable, Hashable { let id: String, title: String, tier: Tier, text: String }
    private static let cardList: [(String, String, Tier, String)] = [
        ("largo", "Largo", .common, "Very slow and broad."), ("adagio", "Adagio", .common, "Slow and at ease."), ("andante", "Andante", .common, "At a walking pace."),
        ("moderato", "Moderato", .common, "At a moderate speed."), ("allegro", "Allegro", .common, "Fast and bright."), ("presto", "Presto", .common, "Very fast."),
        ("legato", "Legato", .common, "Notes joined smoothly."), ("staccato", "Staccato", .common, "Notes short and separate."), ("piano", "Piano", .common, "Soft."),
        ("forte", "Forte", .common, "Loud."), ("crescendo", "Crescendo", .common, "Gradually louder."), ("diminuendo", "Diminuendo", .common, "Gradually softer."),
        ("rubato", "Rubato", .uncommon, "Time taken freely from one note and given to another."), ("sforzando", "Sforzando", .uncommon, "A sudden strong accent."),
        ("fermata", "Fermata", .uncommon, "A note held longer than written."), ("arpeggio", "Arpeggio", .uncommon, "A chord played one note at a time."),
        ("ostinato", "Ostinato", .uncommon, "A short pattern repeated throughout."), ("glissando", "Glissando", .uncommon, "A slide from one pitch to another."),
        ("tremolo", "Tremolo", .uncommon, "A note repeated very quickly."), ("cantabile", "Cantabile", .uncommon, "In a singing style."),
        ("cadence", "Cadence", .rare, "The close of a phrase, where the harmony comes to rest."), ("coda", "Coda", .rare, "The passage that ends a piece."),
        ("dacapo", "Da capo", .rare, "From the beginning once more."), ("opus", "Opus", .rare, "A finished work, numbered by its composer."),
    ]
    static let cards: [Card] = cardList.map { Card(id: $0.0, title: $0.1, tier: $0.2, text: $0.3) }

    /// What a session turned up, or nil. Decided by the session's id, so it's the same everywhere and can't be rerolled.
    static func find(_ s: FocusSession) -> Card? {
        guard day(s) >= since, s.actualMinutes >= 15, s.focusPercent >= 75 else { return nil }
        let id = s.id.uuidString, roll = hash("\(id)|find") % 100
        guard let tier: Tier = roll < 8 ? .rare : roll < 30 ? .uncommon : roll < 75 ? .common : nil else { return nil }
        let pool = cards.filter { $0.tier == tier }
        return pool[Int(hash("\(id)|card") % UInt32(pool.count))]
    }
    static func findPoints(_ sessions: [FocusSession]) -> Int { sessions.reduce(0) { $0 + (find($1)?.tier.points ?? 0) } }
    /// Card id → how many times it was found.
    static func collection(_ sessions: [FocusSession]) -> [String: Int] {
        sessions.compactMap(find).reduce(into: [:]) { $0[$1.id, default: 0] += 1 }
    }

    /// All points: the sessions' own, plus quests and finds.
    static func totalPoints(_ sessions: [FocusSession]) -> Int {
        sessions.reduce(0) { $0 + $1.points } + questPoints(sessions) + findPoints(sessions)
    }

    // MARK: 8. Avoidance: streak with rest days

    static let maxRest = 2
    struct Streak { var current = 0, best = 0, rest = 0; var rested: [String] = []; var doneToday = false
        var atRisk: Bool { current > 0 && !doneToday }
    }
    /// Days in a row with a session. Every 7 earns a rest day (2 at most), and a missed day uses one up instead of ending it.
    static func streak(_ sessions: [FocusSession], now: Date = Date()) -> Streak {
        var st = Streak()
        let days = Set(sessions.map(day)), today = DateKey.string(now)
        st.doneToday = days.contains(today)
        guard let first = days.min(), var d = DateKey.date(first) else { return st }
        while DateKey.string(d) <= today {
            let k = DateKey.string(d)
            if days.contains(k) {
                st.current += 1; st.best = max(st.best, st.current)
                if st.current % 7 == 0 && st.rest < maxRest { st.rest += 1 }
            } else if k == today { break }   // not over yet
            else if st.current > 0 && st.rest > 0 { st.rest -= 1; st.rested.append(k) }
            else { st.current = 0; st.rest = 0 }
            d = d.adding(days: 1)
        }
        return st
    }

    // MARK: 1. Meaning: goals

    static func goalMinutes(_ sessions: [FocusSession]) -> [String: Int] {
        sessions.reduce(into: [:]) { if let g = $1.goal { $0[g, default: 0] += $1.actualMinutes } }
    }

    // MARK: 2. Accomplishment: badges

    struct Badge: Identifiable, Hashable { let id: String, title: String, text: String, value: Int, target: Int
        var earned: Bool { value >= target }
        var symbol: String {
            switch id {
            case "first": "flag.checkered"; case "n25", "n100": "number"; case "h10", "h50", "h200": "clock"
            case "streak7", "streak30": "flame"; case "deep10": "scope"; case "long90": "hourglass"; case "clear5": "checklist"
            case "tasks50": "checkmark.circle"; case "kept10": "slider.horizontal.3"; case "bonus10": "star"; case "early5": "sunrise"
            default: "calendar"
            }
        }
    }
    static func badges(_ sessions: [FocusSession], now: Date = Date()) -> [Badge] {
        let h = mins(sessions) / 60, n = sessions.filter { $0.actualMinutes >= 1 }.count
        let best = streak(sessions, now: now).best, tasks = sessions.reduce(0) { $0 + $1.finishedIds.count }
        let deep = sessions.filter { $0.actualMinutes >= 25 && $0.focusPercent >= 90 }.count
        let cleared = sessions.filter { !$0.isWork && $0.picked >= 3 && $0.finished >= $0.picked }.count
        let kept = sessions.filter(\.challengeMet).count, bonus = sessions.reduce(0) { $0 + $1.bonusCount }
        let early = sessions.filter { $0.actualMinutes >= 15 && hour($0) < 8 }.count
        let long = sessions.filter { $0.focusPercent >= 90 }.map(\.actualMinutes).max() ?? 0
        let full = Set(sessions.map(day)).filter { $0 >= since && quests(on: $0, sessions).done == 3 }.count
        let list: [(String, String, String, Int, Int)] = [
            ("first", "First session", "Finish a session.", n, 1), ("n25", "25 sessions", "Finish 25 sessions.", n, 25), ("n100", "100 sessions", "Finish 100 sessions.", n, 100),
            ("h10", "10 hours", "Focus for 10 hours in all.", h, 10), ("h50", "50 hours", "Focus for 50 hours in all.", h, 50), ("h200", "200 hours", "Focus for 200 hours in all.", h, 200),
            ("streak7", "One week", "Keep a streak of 7 days.", best, 7), ("streak30", "One month", "Keep a streak of 30 days.", best, 30),
            ("deep10", "Steady", "Do 10 sessions of 25 minutes at 90% focused.", deep, 10), ("long90", "Long haul", "Focus for 90 minutes in one session at 90%.", long, 90),
            ("clear5", "Cleared", "Finish every task of a sprint of 3 or more, 5 times.", cleared, 5), ("tasks50", "50 tasks", "Finish 50 tasks in sessions.", tasks, 50),
            ("kept10", "As agreed", "Keep 10 challenges.", kept, 10), ("bonus10", "Extra", "Finish 10 bonus tasks in sessions.", bonus, 10),
            ("early5", "Early", "Start 5 sessions before 8 in the morning.", early, 5), ("quest10", "Full days", "Finish all three quests on 10 days.", full, 10),
        ]
        return list.map { Badge(id: $0.0, title: $0.1, text: $0.2, value: min($0.3, $0.4), target: $0.4) }
    }

    // MARK: 5. Social: your own pace

    /// Minutes this week so far, last week by this same point, and all of last week.
    static func pace(_ sessions: [FocusSession], now: Date = Date()) -> (now: Int, then: Int, lastWeek: Int) {
        let week = now.startOfWeek, last = week.adding(days: -7), same = now.addingTimeInterval(-7 * 86_400)
        func between(_ a: Date, _ b: Date) -> Int { mins(sessions.filter { $0.startedAt >= a && $0.startedAt < b }) }
        return (between(week, now.addingTimeInterval(0.001)), between(last, same), between(last, week))
    }

    // MARK: 4. Ownership: your piece

    struct Note: Identifiable, Hashable { let id: UUID; let midi: Int, step: Int, beats: Int; let at: Date }
    private static let scale: [(Int, Int)] = [(60, 0), (62, 1), (64, 2), (67, 4), (69, 5), (72, 7), (74, 8), (76, 9), (79, 11), (81, 12)]
    /// One note per session of 5 minutes or more, oldest first: the more focused, the higher; the longer, the longer.
    static func piece(_ sessions: [FocusSession], max: Int = 48) -> [Note] {
        sessions.sorted { $0.startedAt < $1.startedAt }.filter { $0.actualMinutes >= 5 }.suffix(max).map { s in
            let p = s.focusPercent, m = s.actualMinutes
            let (midi, step) = scale[Int(hash("\(s.id.uuidString)|note") % 5) + (p >= 90 ? 5 : p >= 75 ? 2 : 0)]
            return Note(id: s.id, midi: midi, step: step, beats: m < 20 ? 1 : m < 45 ? 2 : m < 75 ? 3 : 4, at: s.startedAt)
        }
    }

    // MARK: The octagon

    /// How much each drive has been at work lately, 0…1, in Drive order.
    static func levels(_ sessions: [FocusSession], now: Date = Date()) -> [Double] {
        let from = now.startOfDay.adding(days: -30), recent = sessions.filter { $0.startedAt >= from }
        let b = badges(sessions, now: now), p = pace(sessions, now: now), st = streak(sessions, now: now)
        var done = 0
        for i in 0..<7 { let k = DateKey.string(now.adding(days: -i)); if k >= since { done += quests(on: k, sessions).done } }
        func clamp(_ x: Double) -> Double { Swift.max(0, Swift.min(1, x)) }
        return [
            recent.isEmpty ? 0 : Double(recent.filter { $0.goal != nil }.count) / Double(recent.count),
            Double(b.filter(\.earned).count) / Double(b.count),
            clamp(Double(recent.filter(\.challengeMet).count) / 8),
            Double(collection(sessions).count) / Double(cards.count),
            p.lastWeek > 0 ? clamp(Double(p.now) / Double(Swift.max(1, p.then > 0 ? p.then : p.lastWeek))) : 0,
            clamp(Double(done) / 21),
            clamp(Double(recent.filter { find($0) != nil }.count) / 12),
            clamp(Double(st.current) / 14),
        ]
    }

    /// A few lines about the week, to copy and share.
    static func summary(_ sessions: [FocusSession], now: Date = Date()) -> String {
        let p = pace(sessions, now: now), st = streak(sessions, now: now), wk = sessions.filter { $0.startedAt >= now.startOfWeek }
        func dur(_ m: Int) -> String { m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min" }
        return "My focus this week: \(dur(p.now)) in \(wk.count) session\(wk.count == 1 ? "" : "s"), \(wk.reduce(0) { $0 + $1.finishedIds.count }) tasks finished.\n"
            + "Last week: \(dur(p.lastWeek)). Streak: \(st.current) day\(st.current == 1 ? "" : "s"). Level \(Focus.level(points: totalPoints(sessions)).level)."
    }
}

extension AppSettings {
    func driveOn(_ d: FocusGame.Drive) -> Bool { !focusDrivesOff.contains(d.rawValue) }
}
