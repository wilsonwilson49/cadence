import Foundation

// Quick add: "Essay outline tomorrow 3pm for 45m !high x3 #school". The date, time, length, priority, number of times,
// tags, "optional" and "someday" (no deadline) are taken out of what was typed; the rest is the title. English only.
// Same rules as parseQuickAdd in model.js.

struct QuickAdd {
    var title = ""
    var day: Date?
    var timeMinutes: Int?
    var durationMinutes: Int?
    var priority: String?
    var times: Int?
    var tags: [String] = []
    var optional = false
    var noDeadline = false

    private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let wd = "(sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(?:day|nesday|rsday|urday|sday)?"
    private static let mo = "(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*"

    /// "3", "15", "3:30" with am/pm or not → minutes after midnight. A bare hour from 1 to 6 is taken as afternoon.
    private static func clock(_ h: Int, _ m: Int, _ ap: String?) -> Int? {
        guard m <= 59 else { return nil }
        var h = h
        if let ap {
            guard (1...12).contains(h) else { return nil }
            h = h % 12 + (ap.lowercased() == "pm" ? 12 : 0)
        } else if h > 23 { return nil } else if (1...6).contains(h) && m == 0 { h += 12 }
        return h * 60 + m
    }

    init(_ text: String, now: Date = Date()) {
        let cal = Calendar.current, today = now.startOfDay
        var s = " " + text.split(whereSeparator: \.isWhitespace).joined(separator: " ") + " "
        /// Runs `fn` on the first match (every match with `all`); where it returns true, the match is taken out.
        func take(_ pattern: String, all: Bool = false, _ fn: ([String?]) -> Bool) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            let ns = s as NSString
            let found = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for m in (all ? found : Array(found.prefix(1))).reversed() {
                let groups = (0..<m.numberOfRanges).map { i -> String? in m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
                if fn(groups) { s = (s as NSString).replacingCharacters(in: m.range, with: " ") }
            }
        }
        func n(_ x: String?) -> Int { Int(x ?? "") ?? 0 }
        func setDay(_ d: Date) { day = d.startOfDay }

        var tags: [String] = []
        take(" #([\\p{L}\\p{N}_-]+)(?= )", all: true) { g in
            let t = g[1]!.lowercased(); if !tags.contains(t) { tags.insert(t, at: 0) }; return true
        }
        self.tags = tags
        // Priority 1 (the highest) to 5: !1 … !5 or p1 … p5; !high, !medium and !low (or !!!, !! and !) are 1, 3 and 5.
        take(" (?:!(high|medium|med|low|[1-5])|p([1-5])|(!{1,3}))(?= )") { g in
            let k = (g[1] ?? g[2] ?? "").lowercased(), bangs = g[3]?.count ?? 0
            priority = k == "high" ? "1" : k == "medium" || k == "med" ? "3" : k == "low" ? "5" : !k.isEmpty ? k
                : bangs == 3 ? "1" : bangs == 2 ? "3" : "5"
            return true
        }
        take(" \\(?optional\\)?(?= )") { _ in optional = true; return true }
        take(" (?:someday|no deadline|no due date)(?= )") { _ in noDeadline = true; return true }
        take(" (?:[x×](\\d{1,2})|(\\d{1,2})[x×])(?= )") { g in
            let v = n(g[1] ?? g[2]); guard v >= 2 else { return false }; times = v; return true
        }
        take(" for (\\d+(?:\\.\\d+)?) ?(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)(?: ?(\\d+) ?(m|min|mins|minutes))?(?= )") { g in
            let m = Int((Double(g[1]!)! * (g[2]!.lowercased().hasPrefix("h") ? 60 : 1) + Double(n(g[3]))).rounded())
            guard (5...1440).contains(m) else { return false }
            durationMinutes = m; return true
        }
        take(" (?:at )?(\\d{1,2})(?::(\\d{2}))? ?(am|pm)(?= )") { g in
            guard let t = Self.clock(n(g[1]), n(g[2]), g[3]) else { return false }; timeMinutes = t; return true
        }
        if timeMinutes == nil {
            take(" (?:at )?(\\d{1,2}):(\\d{2})(?= )") { g in
                guard Self.clock(n(g[1]), n(g[2]), nil) != nil else { return false }; timeMinutes = n(g[1]) * 60 + n(g[2]); return true
            }
        }
        if timeMinutes == nil { take(" at (\\d{1,2})(?= )") { g in guard let t = Self.clock(n(g[1]), 0, nil) else { return false }; timeMinutes = t; return true } }
        if timeMinutes == nil { take(" (?:at )?(noon|midday)(?= )") { _ in timeMinutes = 720; return true } }
        take(" (?:on )?(today|tod)(?= )") { _ in setDay(today); return true }
        take(" (?:on )?(tonight)(?= )") { _ in setDay(today); if timeMinutes == nil { timeMinutes = 20 * 60 }; return true }
        take(" (?:on )?(tomorrow|tmrw|tmr)(?= )") { _ in setDay(today.adding(days: 1)); return true }
        take(" (?:on )?(?:the )?day after tomorrow(?= )") { _ in setDay(today.adding(days: 2)); return true }
        take(" in (\\d{1,3}) (day|days|week|weeks)(?= )") { g in setDay(today.adding(days: n(g[1]) * (g[2]!.lowercased().hasPrefix("w") ? 7 : 1))); return true }
        let todayWeekday = cal.component(.weekday, from: today) - 1
        take(" next week(?= )") { _ in let k = (8 - todayWeekday) % 7; setDay(today.adding(days: k == 0 ? 7 : k)); return true }
        take(" (?:on |by |due |this |next )?\(Self.wd)(?= )") { g in
            guard let i = Self.weekdays.firstIndex(of: String(g[1]!.lowercased().prefix(3))) else { return false }
            let k = (i - todayWeekday + 7) % 7; setDay(today.adding(days: k == 0 ? 7 : k)); return true
        }
        func ok(_ mo: Int, _ d: Int) -> Bool {
            guard (0..<12).contains(mo), d >= 1 else { return false }
            return d <= cal.range(of: .day, in: .month, for: cal.date(from: DateComponents(year: 2000, month: mo + 1, day: 1))!)!.count
        }
        func yearOf(_ mo: Int, _ d: Int) -> Date {
            let y = cal.component(.year, from: today)
            let x = cal.date(from: DateComponents(year: y, month: mo + 1, day: d))!
            return x < today ? cal.date(from: DateComponents(year: y + 1, month: mo + 1, day: d))! : x
        }
        func month(_ s: String?) -> Int { Self.months.firstIndex(of: String((s ?? "").lowercased().prefix(3))) ?? -1 }
        take(" (?:on |by |due )?\(Self.mo) (\\d{1,2})(?:st|nd|rd|th)?(?= )") { g in
            let m = month(g[1]), d = n(g[2]); guard ok(m, d) else { return false }; setDay(yearOf(m, d)); return true
        }
        take(" (?:on |by |due )?(\\d{1,2})(?:st|nd|rd|th)? \(Self.mo)(?= )") { g in
            let m = month(g[2]), d = n(g[1]); guard ok(m, d) else { return false }; setDay(yearOf(m, d)); return true
        }
        take(" (?:on |by |due )?(\\d{1,2})/(\\d{1,2})(?= )") { g in
            let m = n(g[1]) - 1, d = n(g[2]); guard ok(m, d) else { return false }; setDay(yearOf(m, d)); return true
        }
        var t = s.split(separator: " ").joined(separator: " ")
        if let r = t.range(of: "\\s+(on|at|by|for)$", options: [.regularExpression, .caseInsensitive]) { t.removeSubrange(r) }
        title = t
    }

    /// What it understood, in words: "Wed, Dec 2 · 3:00 PM · Priority 1 · 3 times · #school".
    var summary: String {
        var parts: [String] = []
        if let day { parts.append(day.isToday ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) }
        if let timeMinutes { parts.append(timeString(minutes: timeMinutes)) }
        if let durationMinutes { parts.append(TaskStats.format(durationMinutes)) }
        if let priority { parts.append("Priority \(priority)") }
        if let times { parts.append("\(times) times") }
        if noDeadline { parts.append("No deadline") }
        if optional { parts.append("Optional") }
        parts += tags.map { "#\($0)" }
        return parts.joined(separator: " · ")
    }

    /// A new task from it (title as typed if nothing else was left), with the usual defaults.
    func task(fallback: String, settings: AppSettings, quiet: Bool = false) -> PlanTask {
        var t = PlanTask(title: title.isEmpty ? fallback : title, startDate: (day ?? Date()).startOfDay, timeMinutes: timeMinutes,
                         channels: quiet ? [] : settings.defaultChannels)
        t.kind = "task"
        if let durationMinutes { t.durationMinutes = durationMinutes }
        t.priority = priority
        t.times = times
        t.tags = tags.isEmpty ? nil : tags
        t.applyDefaults(settings)
        if noDeadline { t.mode = "untilDone"; t.dueDate = nil }
        if optional { t.optional = true }
        return t
    }
}

extension PlanTask {
    /// Lowercase, without "#".
    var tagList: [String] { tags ?? [] }
    /// "school, Lab #reading" → ["school", "lab", "reading"].
    static func parseTags(_ text: String) -> [String] {
        var out: [String] = []
        for x in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let t = x.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased()
            if !t.isEmpty && !out.contains(t) { out.append(t) }
        }
        return out
    }
    /// On one day: not a repeat, a habit, a bonus task, an import or a follow-up still waiting.
    var canMove: Bool { !isBonus && !isHabit && !recurrence.isRepeating && !isCycle && !isLongTerm && !isWaiting && source == nil }
    /// Moved to `day`; a due date moves with it by the same number of days.
    func moved(to day: Date) -> PlanTask {
        var t = self
        let shift = Calendar.current.dateComponents([.day], from: startDate.startOfDay, to: day.startOfDay).day ?? 0
        t.startDate = day.startOfDay
        t.dueDate = dueDate.map { $0.startOfDay.adding(days: shift) }
        return t
    }
    /// The Monday after `now`.
    static func nextWeekStart(_ now: Date = Date()) -> Date {
        let d = now.startOfDay, k = (9 - Calendar.current.component(.weekday, from: d)) % 7
        return d.adding(days: k == 0 ? 7 : k)
    }
}

extension Store {
    /// Every tag in use, most used first.
    var allTags: [String] {
        var n: [String: Int] = [:]
        for t in tasks where t.archived != true { for x in t.tagList { n[x, default: 0] += 1 } }
        return n.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }
    func move(_ occ: Occurrence, to day: Date) {
        guard let t = task(occ.task.id), t.canMove else { return }
        upsert(t.moved(to: day))
    }
}
