import Foundation

// Time management: the things that take your time regularly (sleep, school, practice, a job), each so long a day, a week
// or a month. Added up for this week or this month, they show how much time remains. Kept in the synced settings
// (timeTakers), the same JSON as timeTakers in model.js.

struct TimeTaker: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// How long it takes each `per`.
    var minutes: Int
    /// "day", "week" or "month".
    var per: String = "week"

    init(id: UUID = UUID(), name: String, minutes: Int, per: String = "week") {
        self.id = id; self.name = name; self.minutes = minutes; self.per = per
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID()); name = c.value(.name, ""); minutes = max(0, c.value(.minutes, 0))
        per = TimeBudget.pers.contains(c.value(.per, "week")) ? c.value(.per, "week") : "week"
    }
}

enum TimeBudget {
    static let pers = ["day", "week", "month"]
    /// Offered as one-click additions (the same list on the web).
    static let common: [TimeTaker] = [
        TimeTaker(name: "Sleep", minutes: 8 * 60, per: "day"), TimeTaker(name: "Meals", minutes: 90, per: "day"),
        TimeTaker(name: "School", minutes: 35 * 60, per: "week"), TimeTaker(name: "Homework", minutes: 10 * 60, per: "week"),
        TimeTaker(name: "Commute", minutes: 5 * 60, per: "week"), TimeTaker(name: "Practice", minutes: 6 * 60, per: "week"),
    ]
    static func perLabel(_ per: String) -> String { per == "day" ? "a day" : per == "month" ? "a month" : "a week" }

    /// The period it's added up for: this week (Monday to Sunday) or this calendar month.
    enum Period: String, CaseIterable, Identifiable {
        case week, month
        var id: String { rawValue }
        var title: String { self == .week ? "This week" : "This month" }
    }

    /// Days in the period that contains `now`.
    static func days(_ period: Period, now: Date = Date()) -> Int {
        period == .week ? 7 : Calendar.current.range(of: .day, in: .month, for: now)?.count ?? 30
    }

    /// Minutes one time taker uses in the period: a day's amount on every day, a week's in proportion to the days (a
    /// 31-day month has 31/7 weeks), and a month's in proportion to the weeks (12 months in 52 weeks).
    static func minutes(_ t: TimeTaker, in period: Period, now: Date = Date()) -> Double {
        let m = Double(t.minutes), days = Double(Self.days(period, now: now))
        switch t.per {
        case "day": return m * days
        case "month": return period == .month ? m : m * 12 / 52
        default: return m * days / 7
        }
    }

    struct Summary {
        var total: Double
        var taken: Double
        var items: [(taker: TimeTaker, minutes: Double)]
        var days: Int
        var left: Double { total - taken }
        var leftPerDay: Double { left / Double(max(1, days)) }
    }

    static func summary(_ takers: [TimeTaker], _ period: Period, now: Date = Date()) -> Summary {
        let days = Self.days(period, now: now)
        let items = takers.map { ($0, minutes($0, in: period, now: now)) }
        return Summary(total: Double(days * 24 * 60), taken: items.reduce(0) { $0 + $1.1 }, items: items, days: days)
    }

    /// "56 h", "1 h 30 min", "45 min" (minutes rounded).
    static func format(_ minutes: Double) -> String {
        let m = Int(abs(minutes).rounded()), h = m / 60, r = m % 60
        if h == 0 { return "\(r) min" }
        return r == 0 ? "\(h) h" : "\(h) h \(r) min"
    }

    /// "1.5", "8", "0.25" → minutes; nil if it isn't a positive number of hours (up to a month's worth).
    static func parseHours(_ text: String) -> Int? {
        guard let h = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), h > 0, h <= 744 else { return nil }
        return Int((h * 60).rounded())
    }
    /// 90 → "1.5" (for editing).
    static func hoursText(_ minutes: Int) -> String {
        let h = Double(minutes) / 60
        return h == h.rounded() ? String(Int(h)) : String(format: "%g", (h * 100).rounded() / 100)
    }
}
