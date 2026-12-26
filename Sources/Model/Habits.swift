import Foundation

// MARK: - Habits (Atomic Habits)

/// How a habit is meant to stick. Same JSON as the web app's `task.habit`.
/// One step of a habit ("Stretch", "Journal", "Make the bed").
struct HabitStep: Codable, Hashable, Identifiable {
    var id = UUID()
    var title: String

    init(title: String) { self.title = title }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID()); title = c.value(.title, "")
    }
}

extension PlanTask {
    var habitSteps: [HabitStep] { steps ?? [] }
    var hasSteps: Bool { !habitSteps.isEmpty }
    /// Steps checked off for one occurrence (all of them once the habit itself is checked off).
    func stepsDone(for occ: Occurrence) -> Set<UUID> {
        if occ.isDone { return Set(habitSteps.map(\.id)) }
        return Set(stepsDone?[occ.key] ?? []).intersection(habitSteps.map(\.id))
    }
    func stepProgress(for occ: Occurrence) -> (done: Int, total: Int) { (stepsDone(for: occ).count, habitSteps.count) }
    /// Ticks a step for one occurrence (or unticks it). Old days are dropped after 60 days.
    mutating func toggleStep(_ step: UUID, key: String) {
        var map = stepsDone ?? [:]
        var set = Set(map[key] ?? [])
        if set.contains(step) { set.remove(step) } else { set.insert(step) }
        map[key] = set.isEmpty ? nil : habitSteps.map(\.id).filter(set.contains)
        if let cutoff = Calendar.current.date(byAdding: .day, value: -60, to: Date()).map(DateKey.string) {
            map = map.filter { $0.key >= cutoff }
        }
        stepsDone = map.isEmpty ? nil : map
    }
}

struct HabitInfo: Codable, Hashable {
    /// "build" (a new habit), "stack" (after an existing one), "replace" (instead of a bad one), "break" (quit one).
    var style = "build"
    var identity: String?      // "I am someone who…"
    var cue: String?           // when and where
    var stackAfter: String?    // "After I…"
    var replaces: String?      // "Instead of…"
    var twoMinute: String?     // the 2-minute version
    var reward: String?
    var app: String?           // for a habit to break: the app to keep down (screen time)
    var limitMinutes: Int?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = c.value(.style, "build")
        identity = c.value(.identity, nil); cue = c.value(.cue, nil); stackAfter = c.value(.stackAfter, nil)
        replaces = c.value(.replaces, nil); twoMinute = c.value(.twoMinute, nil); reward = c.value(.reward, nil)
        app = c.value(.app, nil); limitMinutes = c.value(.limitMinutes, nil)
    }

    static let styles: [(id: String, label: String)] = [("build", "Build"), ("stack", "Stack on"), ("replace", "Replace"), ("break", "Break")]
    var styleLabel: String { ["build": "Building", "stack": "Stacked", "replace": "Replacing", "break": "Breaking"][style] ?? "Building" }
}

/// One line of the habit scorecard: something you already do, rated "+", "=" or "-".
struct ScoreItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var rating = "="
}

extension PlanTask {
    /// Habits are anything you repeat on a schedule (kept apart from one-off tasks): kind "habit", or any
    /// repeating non-event item, so older repeating tasks became habits. Same rule as isHabit() on the web.
    var isHabit: Bool { !isEvent && !isBonus && (kind == "habit" || recurrence.isRepeating) }

    /// Repeats less often than once a month (yearly, every 2 months, every 5 weeks…), so long gaps are normal.
    var repeatsLessThanMonthly: Bool {
        let n = max(1, recurrence.interval)
        switch recurrence.frequency {
        case .none: return false
        case .daily: return n > 31
        case .weekly: return n > 4
        case .monthly: return n > 1
        case .yearly: return true
        }
    }

    /// A habit that hasn't come up in more than a month: it ended, or it only came up once. The Habits page leaves
    /// these out unless you ask to see them. Habits that repeat less often than monthly never count. Same as
    /// habitDormant() on the web.
    func isDormantHabit(today: Date = Date()) -> Bool {
        guard isHabit, !repeatsLessThanMonthly else { return false }
        let t0 = today.startOfDay
        guard let cutoff = Calendar.current.date(byAdding: .month, value: -1, to: t0)?.startOfDay,
              startDate.startOfDay < cutoff else { return false }
        let from = DateKey.string(cutoff)
        if completions.keys.contains(where: { $0 >= from }) || (missed ?? [:]).keys.contains(where: { $0 >= from }) { return false }
        var c = cutoff
        while c <= t0 {
            // A skipped day still counts as coming up: skipping isn't stopping.
            if occursByPattern(c, ignoringSkips: true) { return false }
            c = c.adding(days: 1)
        }
        return true
    }

    /// "After I pour my coffee, I will meditate." and friends.
    var habitSentence: String? {
        let h = habit ?? HabitInfo()
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let lower = t.prefix(1).lowercased() + t.dropFirst()
        if h.style == "stack", let a = h.stackAfter, !a.isEmpty { return "After I \(a), I will \(lower)." }
        if h.style == "replace", let r = h.replaces, !r.isEmpty { return "Instead of \(r), I will \(lower)." }
        if h.style == "break" { return "I'm breaking the habit: \(lower)." }
        if let cue = h.cue, !cue.isEmpty { return "I will \(lower) \(cue)." }
        return nil
    }

    enum DayState: String { case done, missed, lapsed, open, off }

    struct HabitStats {
        var streak = 0, best = 0, votes = 0
        var rate: Int?
        var missTwice = false
        var grid: [(day: Date, state: DayState)] = []
        var today: DayState?
    }

    /// Streaks, rate and a 30-day grid. Same rules as habitStats() in the web app (model.js).
    func habitStats(today: Date = Date()) -> HabitStats {
        let t0 = today.startOfDay, start = startDate.startOfDay
        let done = Set(completions.keys), missedKeys = Set((missed ?? [:]).keys)
        func nextScheduled(after d: Date) -> Date? {
            var c = d.adding(days: 1)
            for _ in 0..<400 { if occursByPattern(c) { return c }; c = c.adding(days: 1) }
            return nil
        }
        func state(_ d: Date) -> DayState {
            let key = DateKey.string(d)
            if !isUntilDone { return done.contains(key) ? .done : missedKeys.contains(key) ? .missed : d.isSameDay(t0) ? .open : .lapsed }
            let next = nextScheduled(after: d)
            let until = next.map(DateKey.string) ?? "9999"
            if done.contains(where: { $0 >= key && $0 < until }) { return .done }
            if missedKeys.contains(where: { $0 >= key && $0 < until }) { return .missed }
            // It stays open until the next one's time, not just its day.
            return next.map { handoff(on: $0) <= today } == true ? .lapsed : .open
        }
        var states: [(day: Date, state: DayState)] = []
        var c = t0.adding(days: -365)
        for _ in 0...365 {
            if c >= start && occursByPattern(c) { states.append((c, state(c))) }
            c = c.adding(days: 1)
        }
        var s = HabitStats()
        // Not counting the ones still open (today, and the previous one until the new one's time).
        for x in states.reversed().drop(while: { $0.state == .open }) {
            if x.state != .done { break }
            s.streak += 1
        }
        var run = 0
        for x in states { run = x.state == .done ? run + 1 : 0; s.best = max(s.best, run) }
        let recent = states.filter { $0.day > t0.adding(days: -30) && $0.state != .open }
        if !recent.isEmpty { s.rate = Int((100 * Double(recent.filter { $0.state == .done }.count) / Double(recent.count)).rounded()) }
        if let last = states.last(where: { $0.state != .open }) { s.missTwice = last.state != .done && states.contains { $0.state == .open } }
        s.votes = done.count
        s.grid = (0..<30).map { i in
            let d = t0.adding(days: i - 29)
            return (d, states.first { $0.day.isSameDay(d) }?.state ?? .off)
        }
        s.today = states.first { $0.day.isSameDay(t0) }?.state
        return s
    }
}

// MARK: - Focus sessions

/// A finished focus session. Same JSON as the web app's `focus` records.
struct FocusSession: Codable, Identifiable, Hashable {
    var id = UUID()
    var startedAt: Date
    var endedAt: Date
    var plannedMinutes: Int
    var actualMinutes: Int
    var picked: Int
    var finished: Int
    var finishedTitles: [String] = []
    var finishedIds: [String] = []
    var awaySeconds = 0
    var distractingSeconds = 0
    var focusPercent = 100
    var device = "mac"
    var points: Int
    var updatedAt: Date?
    /// "work": one task, worked on until it's done (Focus › Work). nil: a sprint against the clock.
    var mode: String?
    /// Work sessions: what you worked on, and its occurrence ("taskID|yyyy-MM-dd").
    var title: String?
    var occurrenceID: String?
    var isWork: Bool { mode == "work" }
    /// "quick": no tasks in it, for work on paper or off screen (Focus › Quick focus). Only its time is scored.
    var isQuick: Bool { mode == "quick" }
    var medium: String?
    /// Bonus tasks finished during the session (each one is extra points), and which check-offs they were
    /// ("taskID|yyyy-MM-dd#n"). nil = none (and sessions from before bonus tasks).
    var bonus: Int?
    var bonusTitles: [String]?
    var bonusIds: [String]?
    var bonusCount: Int { bonus ?? 0 }
    /// Breaks, taken with Pause or automatic (not counted in actualMinutes, gaps on the calendar, and they lower the
    /// focus score: Focus.percent). nil = none.
    var pausedSeconds: Int?
    var pauses: [FocusPause]?
    /// Ticked as finished but not checked off yet: their points come with the check-off (see FocusCredit).
    var pendingIds: [String]?
    /// Tasks done several times that still had some left ("taskID|round"): not part of a cleared list.
    var partialIds: [String]?
    /// Picked before it started: the goal it's for (a FocusGoal's id), a challenge (FocusChallenge), and for the
    /// Estimate challenge the guess in minutes. `hard`: the task was priority 1 or 2 or rated Hard.
    var goal: String?
    var challenge: String?
    var guess: Int?
    var hard: Bool?

    init(id: UUID = UUID(), startedAt: Date, endedAt: Date, plannedMinutes: Int, actualMinutes: Int, picked: Int, finished: Int,
         points: Int) {
        self.id = id; self.startedAt = startedAt; self.endedAt = endedAt; self.plannedMinutes = plannedMinutes
        self.actualMinutes = actualMinutes; self.picked = picked; self.finished = finished; self.points = points
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID()); startedAt = c.value(.startedAt, Date()); endedAt = c.value(.endedAt, startedAt)
        plannedMinutes = c.value(.plannedMinutes, 25); actualMinutes = c.value(.actualMinutes, 0)
        picked = c.value(.picked, 0); finished = c.value(.finished, 0)
        finishedTitles = c.value(.finishedTitles, []); finishedIds = c.value(.finishedIds, [])
        awaySeconds = c.value(.awaySeconds, 0); distractingSeconds = c.value(.distractingSeconds, 0)
        focusPercent = c.value(.focusPercent, 100); device = c.value(.device, "web"); points = c.value(.points, 0)
        updatedAt = c.value(.updatedAt, nil)
        mode = c.value(.mode, nil); title = c.value(.title, nil); occurrenceID = c.value(.occurrenceID, nil)
        bonus = c.value(.bonus, nil); bonusTitles = c.value(.bonusTitles, nil); bonusIds = c.value(.bonusIds, nil)
        pausedSeconds = c.value(.pausedSeconds, nil); pauses = c.value(.pauses, nil)
        pendingIds = c.value(.pendingIds, nil); partialIds = c.value(.partialIds, nil); medium = c.value(.medium, nil); goal = c.value(.goal, nil); challenge = c.value(.challenge, nil)
        guess = c.value(.guess, nil); hard = c.value(.hard, nil)
    }

    /// The stretches actually spent focusing: start to end, minus the pauses.
    var segments: [(start: Date, end: Date)] { FocusPause.segments(from: startedAt, to: endedAt, pauses: pauses ?? []) }
}

/// One break in a focus session (Pause … Resume). Same JSON as the web: { start, end }.
struct FocusPause: Codable, Hashable {
    var start: Date
    var end: Date
    /// Why it paused: nil = you paused it; "away" (5 minutes with no input), "sleep" (the computer slept) or "closed"
    /// (the Mac app wasn't open).
    var reason: String?

    /// `from`–`to` with the pauses cut out.
    static func segments(from: Date, to: Date, pauses: [FocusPause]) -> [(start: Date, end: Date)] {
        var out: [(start: Date, end: Date)] = []
        var s = from
        for p in pauses.sorted(by: { $0.start < $1.start }) where p.end > s && p.start < to {
            if p.start > s { out.append((s, p.start)) }
            s = max(s, p.end)
        }
        if to > s { out.append((s, to)) }
        return out
    }
}

enum Focus {
    /// Longest focus session you can set, in minutes (8 hours).
    static let maxMinutes = 480
    static let defaultLengths = [10, 15, 25, 45, 60]
    static func clamp(_ m: Int) -> Int { min(maxMinutes, max(1, m)) }
    /// A saved length list: valid, no repeats, shortest first, at most 8.
    static func normalized(_ lengths: [Int]) -> [Int] { Array(Set(lengths.filter { $0 > 0 }.map(clamp))).sorted().prefix(8).map { $0 } }
    /// "25 min", "1h 30m", "2h".
    static func label(_ m: Int) -> String { m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m" }
    /// 10 points per task finished in time and 15 per bonus task, ×1.5 at 90% focused (×1.25 at 75%),
    /// +20 for clearing the list (bonus tasks aren't part of the list). Same as focusPoints() on the web.
    static func multiplier(_ percent: Int) -> Double { percent >= 90 ? 1.5 : percent >= 75 ? 1.25 : 1 }
    /// `items`: how many different things those are (a task done several times gives 10 points each time, but is one of the list).
    static func points(finished: Int, picked: Int, focusPercent: Int, bonus: Int = 0, items: Int? = nil) -> Int {
        Int((Double(finished * 10 + bonus * Bonus.points) * multiplier(focusPercent)).rounded()) + (picked > 0 && (items ?? finished) >= picked ? 20 : 0)
    }
    /// How much a paused second lowers the focus score, next to a second away or in a distracting app.
    static let pauseWeight = 0.5
    /// The focus score: the share of the session not lost, in seconds. `elapsed` leaves pauses out; `lost` is time away or
    /// in distracting apps; `paused` is every finished pause, the automatic ones too. Same as focusScore() on the web.
    static func percent(elapsed: Int, lost: Int, paused: Int) -> Int {
        let e = max(1, elapsed)
        return Int((100 * Double(e - min(e, max(0, lost))) / (Double(e) + Double(max(0, paused)) * pauseWeight)).rounded())
    }
    static func levelStart(_ l: Int) -> Int { 50 * (l - 1) * l }
    static func level(points: Int) -> (level: Int, into: Int, span: Int) {
        var l = 1
        while levelStart(l + 1) <= points { l += 1 }
        return (l, points - levelStart(l), levelStart(l + 1) - levelStart(l))
    }
    static func streak(_ sessions: [FocusSession]) -> Int {
        let days = Set(sessions.map { DateKey.string($0.startedAt) })
        var d = Date().startOfDay
        if !days.contains(DateKey.string(d)) { d = d.adding(days: -1) }
        var n = 0
        while days.contains(DateKey.string(d)) { n += 1; d = d.adding(days: -1) }
        return n
    }
}

// MARK: - Screen time

/// One device's screen time for one day. id is "yyyy-MM-dd|DEVICE". Same JSON as the web's `screen` records.
struct ScreenDay: Codable, Identifiable, Hashable {
    struct App: Codable, Hashable { var name: String; var seconds: Int }
    var id: String
    var date: String
    var device: String
    var totalSeconds = 0
    var apps: [App] = []
    var updatedAt: Date?
}

func durationString(seconds: Int) -> String {
    let m = Int((Double(seconds) / 60).rounded()), h = m / 60
    return h > 0 ? "\(h)h \(m % 60)m" : "\(m)m"
}
