import Foundation
import CryptoKit

/// Same input → same UUID on every device (SHA-256 based, v5-style). Used for imported
/// events so the Mac and the web never create two copies of one meeting.
func stableUUID(_ key: String) -> UUID {
    var b = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
    b[6] = (b[6] & 0x0F) | 0x50
    b[8] = (b[8] & 0x3F) | 0x80
    return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
}

// MARK: - Date helpers

enum DateKey {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func string(_ date: Date) -> String {
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    /// Also reads a bonus task's extra check-offs on a day ("yyyy-MM-dd#2").
    static func date(_ key: String) -> Date? {
        formatter.timeZone = .current
        return formatter.date(from: key.split(separator: "#", maxSplits: 1).first.map(String.init) ?? key)
    }
}

extension Date {
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }
    var startOfWeek: Date { Calendar.current.dateInterval(of: .weekOfYear, for: self)?.start ?? startOfDay }
    var startOfMonth: Date { Calendar.current.dateInterval(of: .month, for: self)?.start ?? startOfDay }
    var minutesSinceMidnight: Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: self)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
    func adding(days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: self) ?? self }
    func adding(months: Int) -> Date { Calendar.current.date(byAdding: .month, value: months, to: self) ?? self }
    func adding(minutes: Int) -> Date { addingTimeInterval(TimeInterval(minutes * 60)) }
    func isSameDay(_ other: Date) -> Bool { Calendar.current.isDate(self, inSameDayAs: other) }
    var isToday: Bool { Calendar.current.isDateInToday(self) }
}

/// The wall-clock time `minutes` after midnight on `day` (DST-safe).
func dayAt(_ day: Date, minutes: Int) -> Date {
    Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day.startOfDay)
        ?? day.startOfDay.adding(minutes: minutes)
}

func timeString(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

func timeString(minutes: Int) -> String {
    timeString(dayAt(Date(), minutes: minutes))
}

func offsetString(_ minutes: Int) -> String {
    // Negative offsets fire after the start, i.e. partway through the task.
    if minutes < 0 {
        let m = -minutes
        return m % 60 == 0 ? "\(m / 60) hr into task" : "\(m) min into task"
    }
    switch minutes {
    case 0: return "At start"
    case let m where m % 1440 == 0: return m == 1440 ? "1 day before" : "\(m / 1440) days before"
    case let m where m % 60 == 0: return m == 60 ? "1 hour before" : "\(m / 60) hours before"
    default: return "\(minutes) min before"
    }
}

/// Notes for an imported Google event: its description as plain text, else its location.
/// Identical to eventNotes() in the web app (model.js) and the server importer, so devices agree.
func eventNotes(_ description: String?, _ location: String?) -> String {
    var t = description ?? ""
    let rules: [(String, String)] = [
        ("(?i)<br\\s*/?>", "\n"), ("(?i)</p>", "\n"), ("<[^>]+>", ""),
        ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&"),
    ]
    for (pattern, replacement) in rules {
        t = t.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
    t = t.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? (location ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : t
}

/// Open time on `day`: your open hours minus closed items (padded by the buffer) and time already
/// past. Same rule as openRanges() in the web app (model.js).
func openRanges(on day: Date, hours: Availability, blocked: [DateInterval], now: Date = Date()) -> [DateInterval] {
    guard hours.weekdays.contains(Calendar.current.component(.weekday, from: day)),
          hours.endMinutes > hours.startMinutes else { return [] }
    let buffer = TimeInterval(hours.bufferMinutes * 60)
    var free = [DateInterval(start: dayAt(day, minutes: hours.startMinutes), end: dayAt(day, minutes: hours.endMinutes))]
    // The past, up to the next 5 minutes.
    let pastEnd = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300).rounded(.up) * 300)
    let cuts = blocked.map { ($0.start.addingTimeInterval(-buffer), $0.end.addingTimeInterval(buffer)) } + [(Date.distantPast, pastEnd)]
    for (cs, ce) in cuts {
        free = free.flatMap { f -> [DateInterval] in
            if ce <= f.start || cs >= f.end { return [f] }
            var out: [DateInterval] = []
            if cs > f.start { out.append(DateInterval(start: f.start, end: cs)) }
            if ce < f.end { out.append(DateInterval(start: ce, end: f.end)) }
            return out
        }
    }
    return free.filter { $0.duration >= 5 * 60 }
}

/// Counts words the way a person would: whitespace-separated chunks containing a letter or digit.
func countWords(_ text: String) -> Int {
    text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        .filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }
        .count
}

// MARK: - Recurrence expansion

extension PlanTask {
    /// Whether this task has an occurrence on `day`.
    func occurs(on day: Date) -> Bool {
        if archived == true { return false }
        // A follow-up that hasn't been set off yet is on no list.
        if after != nil && armedAt == nil { return false }
        // Bonus tasks aren't on any day: they have their own list (Store.bonusTasks), so nothing reminds or counts them.
        if isBonus { return false }
        let d = day.startOfDay
        guard d >= startDate.startOfDay else { return false }
        guard isUntilDone else { return occursByPattern(d) }
        // Until done: shows every day from its repeat day until it's settled (checked off or "didn't do it");
        // the next repeat replaces it. Past days only keep the day it was settled. Same rule as model.js.
        guard let rep = repStart(on: d) else { return false }
        // A deleted round (its repeat day is in `skipped`) is gone: don't fall back to the round before it.
        if let raw = repStart(on: d, ignoringSkips: true), raw != rep { return false }
        let key = DateKey.string(d), from = DateKey.string(rep)
        if settledKeys.contains(where: { $0 >= from && $0 < key }) { return false }
        let today = Date().startOfDay
        // An optional task leaves the list after its due date.
        if d < today || optionalLapsed(on: d) { return completions[key] != nil || missed?[key] != nil }
        // An ordinary task is ahead only on its own day: it isn't on the days after until it's actually carried over.
        if d > today, isDayTask, d != startDate.startOfDay { return false }
        return true
    }

    /// Check-off and "didn't do it" day keys.
    var settledKeys: [String] { Array(completions.keys) + Array((missed ?? [:]).keys) }

    /// A cycle task's rounds so far (start day, and the day key it was settled, if it was). Same as cycleRounds() on the web.
    func cycleRounds() -> [(start: Date, settled: String?)] {
        let keys = settledKeys.sorted()
        let times = max(1, cycleTimes ?? 1)
        var rounds: [(start: Date, settled: String?)] = []
        var start = startDate.startOfDay
        for _ in 0..<times {
            let from = DateKey.string(start)
            let settled = keys.first { $0 >= from }
            rounds.append((start, settled))
            guard let k = settled, let d = DateKey.date(k) else { break }
            start = d.adding(days: max(0, cycleGapDays ?? 0))
        }
        return rounds
    }

    /// Where a cycle task stands: its round, the break before the next one, or finished.
    func cycleStatus(on day: Date = Date()) -> (round: Int, times: Int, nextStart: Date?, finished: Bool) {
        let rounds = cycleRounds(), times = max(1, cycleTimes ?? 1)
        guard let last = rounds.last else { return (1, times, nil, false) }
        if last.settled != nil && rounds.count >= times { return (times, times, nil, true) }
        if let k = last.settled, let d = DateKey.date(k) { return (rounds.count + 1, times, d.adding(days: cycleGapDays ?? 0), false) }
        if last.start > day.startOfDay { return (rounds.count, times, last.start, false) }
        return (rounds.count, times, nil, false)
    }

    /// Where an until-done task's current one started: the latest repeat day on or before `day`.
    func repStart(on day: Date, ignoringSkips: Bool = false) -> Date? {
        if isCycle { return cycleRounds().last { $0.start <= day.startOfDay }?.start }
        let s = startDate.startOfDay
        var c = day.startOfDay
        for _ in 0..<400 {
            guard c >= s else { return nil }
            if occursByPattern(c, ignoringSkips: ignoringSkips) { return c }
            c = c.adding(days: -1)
        }
        return nil
    }

    /// How the current one (as of `day`) was settled: the first check-off or "didn't do it" since it started.
    func finish(on day: Date = Date()) -> (key: String, missed: Bool)? {
        guard let rep = repStart(on: day) else { return nil }
        let from = DateKey.string(rep)
        guard let k = settledKeys.filter({ $0 >= from }).min() else { return nil }
        return (k, completions[k] == nil)
    }

    /// When the next one of a repeating until-done task takes over on its day: at its time (midnight if it has none).
    func handoff(on day: Date) -> Date { timeMinutes.map { dayAt(day, minutes: $0) } ?? day.startOfDay }

    /// Until the new one's time arrives, the previous one stays on your list (today only): if it's still open,
    /// or you settled it earlier today. Checking it off then is filed under yesterday, so it counts for the old
    /// one and not the new one. Same rule as heldOver() in model.js.
    func heldOver(on day: Date, now: Date = Date()) -> (rep: Date, key: String, until: Date)? {
        guard isUntilDone, !isCycle, recurrence.isRepeating, timeMinutes != nil else { return nil }
        let d = day.startOfDay
        guard d.isSameDay(now), occursByPattern(d) else { return nil }
        let until = handoff(on: d)
        guard now < until, let prev = repStart(on: d.adding(days: -1)) else { return nil }
        let from = DateKey.string(prev), key = DateKey.string(d.adding(days: -1)), today = DateKey.string(d)
        let settled = settledKeys.filter { $0 >= from && $0 < today }
        if settled.isEmpty { return (prev, key, until) }
        guard settled == [key], let at = completions[key] ?? missed?[key], at.isSameDay(d) else { return nil }
        return (prev, key, until)
    }

    /// Whether an until-done task was (or will be) on your list on `day`, past days included: for drawing its whole stretch.
    func untilDoneActive(on day: Date) -> Bool {
        if archived != true, heldOver(on: day) != nil { return true }
        guard archived != true, let rep = repStart(on: day) else { return false }
        if let raw = repStart(on: day, ignoringSkips: true), raw != rep { return false }
        let key = DateKey.string(day.startOfDay), from = DateKey.string(rep)
        if optionalLapsed(on: day) { return completions[key] != nil || missed?[key] != nil }
        return !settledKeys.contains { $0 >= from && $0 < key }
    }

    /// For an until-done occurrence: "On your list since Mon · day 3", so carried-over items read as one task.
    func carryLabel(on day: Date) -> String {
        let held = heldOver(on: day)
        guard let rep = held?.rep ?? repStart(on: day) else { return "" }
        let n = (Calendar.current.dateComponents([.day], from: rep, to: day.startOfDay).day ?? 0) + 1
        let label = n <= 1 ? "New today" : "On your list since \(rep.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · day \(n)"
        guard let held else { return label }
        return "\(label) · until \(held.until.formatted(date: .omitted, time: .shortened))"
    }

    /// The day an until-done stretch on `day` belongs to (the held-over one before the new one's time).
    func currentRepStart(on day: Date) -> Date? { heldOver(on: day)?.rep ?? repStart(on: day) }

    var isUrgent: Bool { urgent == true }

    /// When an until-done item is due: when the next one takes over (repeating), or the end of its due date.
    /// nil = no deadline (a cycle, or no due date).
    func untilDoneDeadline(on day: Date, now: Date = Date()) -> Date? {
        guard isUntilDone, !isCycle else { return nil }
        if let held = heldOver(on: day, now: now) { return held.until }
        if recurrence.isRepeating {
            var d = day.startOfDay.adding(days: 1)
            for _ in 0..<400 {
                if occursByPattern(d) { return handoff(on: d) }
                d = d.adding(days: 1)
            }
            return nil
        }
        return dueDate.map { $0.startOfDay.adding(days: 1) }
    }

    /// The plain repeat schedule (no until-done carry-over).
    func occursByPattern(_ d: Date, ignoringSkips: Bool = false) -> Bool {
        if archived == true { return false }
        let s = startDate.startOfDay
        guard d >= s else { return false }
        if case .onDate(let end) = recurrence.end, recurrence.isRepeating, d > end.startOfDay { return false }
        guard matchesPattern(d, start: s) else { return false }
        if case .afterCount(let limit) = recurrence.end, recurrence.isRepeating {
            guard patternIndex(of: d, start: s) < limit else { return false }
        }
        return ignoringSkips || !skipped.contains(DateKey.string(d))
    }

    private func matchesPattern(_ d: Date, start s: Date) -> Bool {
        let cal = Calendar.current
        let n = max(1, recurrence.interval)
        switch recurrence.frequency {
        case .none:
            return d == s
        case .daily:
            let days = cal.dateComponents([.day], from: s, to: d).day ?? 0
            return days % n == 0
        case .weekly:
            guard recurrence.effectiveWeekdays(start: s).contains(cal.component(.weekday, from: d)) else { return false }
            let days = cal.dateComponents([.day], from: s.startOfWeek, to: d.startOfWeek).day ?? 0
            return (days / 7) % n == 0
        case .monthly:
            guard cal.component(.day, from: d) == cal.component(.day, from: s) else { return false }
            let months = cal.dateComponents([.month], from: s.startOfMonth, to: d.startOfMonth).month ?? 0
            return months % n == 0
        case .yearly:
            guard cal.component(.day, from: d) == cal.component(.day, from: s),
                  cal.component(.month, from: d) == cal.component(.month, from: s) else { return false }
            let years = cal.dateComponents([.year], from: s, to: d).year ?? 0
            return years % n == 0
        }
    }

    /// Zero-based index of `d` among the rule's occurrences (skips still count, as in iCal).
    private func patternIndex(of d: Date, start s: Date) -> Int {
        var count = 0
        var cursor = s
        var guardRail = 0
        while cursor < d && guardRail < 20_000 {
            if matchesPattern(cursor, start: s) { count += 1 }
            cursor = cursor.adding(days: 1)
            guardRail += 1
        }
        return count
    }

    /// The first occurrence on or after `from`, searching about a year ahead.
    func nextOccurrence(onOrAfter from: Date = Date()) -> Date? {
        var day = max(from.startOfDay, startDate.startOfDay)
        for _ in 0..<400 {
            if occurs(on: day) { return day }
            if !recurrence.isRepeating && !isUntilDone { return nil }
            day = day.adding(days: 1)
        }
        return nil
    }
}
