import Foundation

// Partly done. A longer task (a calculus problem set) can be done a part at a time. Each part says how much is done by
// now and gets its own reflection, kept together as one entry; the task is checked off when the rest is done.
// Same rules as "partly done" in model.js and completePart in store.js.

/// What there is to do, and how much of it is done.
/// Once a task has one it keeps it, if only empty: a task without it was saved by an app that doesn't know about parts,
/// and the server puts back what it left out (keepParts in db.js).
struct TaskParts: Codable, Hashable {
    /// How many things there are ("24"), and what they are ("problems"). Without `of`, progress is a percentage.
    var of: Int?
    var unit: String?
    /// Round (see roundKey) → how much was done after each part; the last one is where it stands.
    var done: [String: [Int]]?
    /// Round → how long each part took (0 = not written down). They are added up when the task is checked off.
    var minutes: [String: [Int]]?
    /// Round → when the last part was done.
    var at: [String: Date]?

    init(of: Int? = nil, unit: String? = nil) { self.of = of; self.unit = unit }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        of = c.value(.of, nil); unit = c.value(.unit, nil); done = c.value(.done, nil)
        minutes = c.value(.minutes, nil); at = c.value(.at, nil)
    }

    static let max = 9999
    static func clean(_ n: Int?) -> Int? { n.flatMap { $0 >= 2 ? min(max, $0) : nil } }
    /// Where the form starts: halfway through what's left.
    static func guess(total: Int, had: Int) -> Int {
        let n = had + (total - had + 1) / 2
        return min(total - 1, Swift.max(1, total == 100 ? Int((Double(n) / 5).rounded()) * 5 : n))
    }
    /// The same share of a different whole (never all of it, and never nothing once something is done).
    static func rescale(_ n: Int, from: Int, to: Int) -> Int {
        n <= 0 ? 0 : min(to - 1, Swift.max(1, Int((Double(n) / Double(from) * Double(to)).rounded())))
    }
}

/// What the "Part of it" side of the reflection form says: how much is done by now, out of how many things (nil: percent).
struct PartAnswer: Hashable {
    var done: Int
    var of: Int?
    var unit = ""
    var total: Int { of ?? 100 }
    var isAll: Bool { done >= total }
}

extension PlanTask {
    /// Whether it can be done in parts (not events, bonus tasks, tasks done several times or habits with steps).
    var canDoPart: Bool { !isEvent && !isBonus && timesCount == 1 && !hasSteps }
    /// How much there is to do: a number of things, or nil for a percentage.
    var partSize: Int? { TaskParts.clean(part?.of) }
    var partUnit: String { partSize == nil ? "" : (part?.unit ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The number that means all of it.
    var partTotal: Int { partSize ?? 100 }
    private func partLog(on day: Date) -> [Int] { canDoPart ? part?.done?[roundKey(on: day)] ?? [] : [] }
    /// How much is done so far in the round `day` is in (0 = nothing yet).
    func partDone(on day: Date) -> Int { part == nil ? 0 : partLog(on: day).last.map { min(partTotal - 1, max(0, $0)) } ?? 0 }
    /// How many parts it has been done in, and the minutes written down for them.
    func partCount(on day: Date) -> Int { part == nil ? 0 : partLog(on: day).count }
    func partMinutes(on day: Date) -> Int { part == nil || !canDoPart ? 0 : (part?.minutes?[roundKey(on: day)] ?? []).reduce(0) { $0 + max(0, $1) } }
    /// "12 of 24 problems", or "40%".
    func partLabel(_ n: Int) -> String { partSize.map { "\(n) of \($0)\(partUnit.isEmpty ? "" : " \(partUnit)")" } ?? "\(n)%" }

    /// Changes what there is to do. Changing between a percentage and a number of things carries the progress over;
    /// changing the number keeps how many are done.
    mutating func setPartSize(_ of: Int?, unit: String?) {
        let size = TaskParts.clean(of), had = partSize
        guard part != nil || size != nil else { return }
        var p = part ?? TaskParts()
        let name = String((unit ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        p.of = size
        p.unit = size == nil || name.isEmpty ? nil : name
        if size != had {
            let to = size ?? 100
            p.done = p.done?.mapValues { $0.map { (size == nil) == (had == nil) ? min(to - 1, $0) : TaskParts.rescale($0, from: had ?? 100, to: to) } }
        }
        part = p
    }
    /// One more part done: `n` is how much is done by now. Rounds from more than 60 days ago are dropped.
    mutating func addPart(on day: Date, done n: Int, minutes: Int?, at now: Date = Date()) {
        let round = roundKey(on: day), cutoff = DateKey.string(now.adding(days: -60))
        let keep: (String) -> Bool = { $0 >= cutoff || $0 == round }
        var p = part ?? TaskParts()
        var done = (p.done ?? [:]).filter { keep($0.key) }, mins = (p.minutes ?? [:]).filter { keep($0.key) }, at = (p.at ?? [:]).filter { keep($0.key) }
        done[round, default: []].append(min(partTotal - 1, max(1, n)))
        mins[round, default: []].append(max(0, minutes ?? 0))
        at[round] = now
        p.done = done; p.minutes = mins; p.at = at
        part = p
    }
    /// Takes the last part back.
    mutating func dropPart(on day: Date) {
        guard var p = part else { return }
        let round = roundKey(on: day), done = Array((p.done?[round] ?? []).dropLast())
        let minutes = Array((p.minutes?[round] ?? []).prefix(done.count))
        p.done?[round] = done.isEmpty ? nil : done
        p.minutes?[round] = done.isEmpty ? nil : minutes
        // (When the part before it was done isn't known any more, so reminders carry on as usual.)
        p.at?[round] = nil
        if p.done?.isEmpty == true { p.done = nil }
        if p.minutes?.isEmpty == true { p.minutes = nil }
        if p.at?.isEmpty == true { p.at = nil }
        part = p
    }
    /// A new copy of a task starts with nothing done, but there is as much to do.
    var freshPart: TaskParts? { partSize == nil ? nil : TaskParts(of: part?.of, unit: part?.unit) }
    /// When the last part was done, if the item is still partly done.
    func partAt(_ day: Date) -> Date? { partDone(on: day) > 0 ? part?.at?[roundKey(on: day)] : nil }
    /// After a part of something that isn't due that day (and isn't urgent), its reminders stop until the next day.
    func restsAfterPart(on day: Date) -> Bool {
        guard isUntilDone, !isUrgent, let at = partAt(day), at.isSameDay(day) else { return false }
        guard let due = untilDoneDeadline(on: day) else { return true }
        return due > day.startOfDay.adding(days: 1)
    }
}

extension Occurrence {
    var partDone: Int { isDone ? 0 : task.partDone(on: day) }
    /// An open item's share done, 0 to 1.
    var partFraction: Double { Double(partDone) / Double(task.partTotal) }
    /// What a row says about how far along it is: "3 of 5", "12 of 24 problems", "40%", or nil.
    var progressLabel: String? {
        if times > 1 { return "\(unitsDone) of \(times)" }
        guard !isDone, task.canDoPart, partDone > 0 || task.partSize != nil else { return nil }
        return task.partLabel(partDone)
    }
    var progressHelp: String {
        if times > 1 { return "Done \(unitsDone) of \(times) times" }
        let n = task.partCount(on: day), m = task.partMinutes(on: day)
        guard n > 0, let progressLabel else { return "Nothing done yet" }
        return "\(progressLabel) done, in \(n) part\(n == 1 ? "" : "s")\(m > 0 ? ", \(TaskStats.format(m)) so far" : "")"
    }
}

extension Store {
    /// "I did part of it", with its own reflection, kept with the other parts'. All of it checks the task off.
    @discardableResult func completePart(_ occ: Occurrence, _ answer: PartAnswer, reflection text: String, minutes: Int? = nil) -> Bool {
        guard var t = task(occ.task.id), t.canDoPart, answer.done >= 1, countWords(text) >= settings.minReflectionWords else { return false }
        let before = t
        t.setPartSize(answer.of, unit: answer.unit)
        let o = Occurrence(task: t, day: occ.day)
        guard !o.isResolved else { return false }
        if answer.done >= t.partTotal {
            if t != before { upsert(t) }
            complete(o, reflection: text, minutes: minutes)
            return true
        }
        let had = t.partCount(on: o.day)
        t.addPart(on: o.day, done: answer.done, minutes: minutes)
        upsert(t)
        addUnits(t, key: o.key, round: t.roundKey(on: o.day), parts: ["\(t.partLabel(t.partDone(on: o.day))): \(text.trimmingCharacters(in: .whitespacesAndNewlines))"],
                 more: had > 0, at: Date(), inParts: true, outcome: "part")
        // A focus session it was ticked in keeps its time points; the ones for finishing it come when it's finished.
        focusMove(o.id, to: .dropped)
        return true
    }
    /// Takes back the last part (its reflection stays, like unchecking anything).
    func takeBackPart(_ occ: Occurrence) {
        guard var t = task(occ.task.id), t.partCount(on: occ.day) > 0 else { return }
        t.dropPart(on: occ.day)
        upsert(t)
    }
}
