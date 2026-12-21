import Foundation

// Done several times ("×5"): a task you do several times before it's checked off. Each time gets its own reflection,
// kept together as one entry. `timesDone` counts the ones done so far of the current round, under its round key, and
// `completions` is only set by the last one. Same as "done several times" in model.js and store.js.

enum Times { static let max = 99 }

extension PlanTask {
    /// How many times it's done before it's checked off (1 for most; never for events or bonus tasks).
    var timesCount: Int {
        guard let n = times, n > 1, !isEvent, !isBonus else { return 1 }
        return min(Times.max, n)
    }
    /// What one time around is counted under: the day it repeats on (an until-done task's current one started on), or
    /// "once" for a task that doesn't repeat, so moving it to another day keeps the count.
    func roundKey(on day: Date) -> String {
        if !recurrence.isRepeating && !isCycle { return "once" }
        return DateKey.string((isUntilDone ? currentRepStart(on: day) : nil) ?? day)
    }
    /// The focus id of one of its times ("task|round#3"): the same one whichever day it was done.
    func unitID(on day: Date, _ k: Int) -> String { "\(id.uuidString)|\(roundKey(on: day))#\(k)" }

    /// The ordinary kind of task: for one day (it's due that day), and kept on the list until it's done. New tasks are
    /// this by default (settings.defaultUntilDone). Same as isDayTask() on the web.
    var isDayTask: Bool {
        guard isUntilDone, !isCycle, after == nil || armedAt != nil, !recurrence.isRepeating, let due = dueDate else { return false }
        return due.startOfDay == startDate.startOfDay
    }
    /// Makes a new task that kind, unless it's turned off in Settings, and has it keep after you as the pressure
    /// mode says (Settings › New tasks).
    mutating func applyDefaults(_ settings: AppSettings) {
        guard !isEvent, !isBonus, !isHabit else { return }
        applyNagDefault(settings)
        guard settings.defaultUntilDone else { return }
        mode = "untilDone"
        dueDate = after == nil ? startDate.startOfDay : nil
    }
    /// A new task's nag level from Settings (a silent task, an event, a habit or a bonus task keeps quiet).
    mutating func applyNagDefault(_ settings: AppSettings) {
        guard nag == nil, !channels.isEmpty, !isEvent, !isBonus, !isHabit,
              let level = NagLevel(rawValue: settings.defaultNag), level != .normal else { return }
        nag = level.rawValue
        nagEvery = max(1, settings.defaultNagEvery)
    }
    func withDefaults(_ settings: AppSettings) -> PlanTask { var t = self; t.applyDefaults(settings); return t }
}

extension Occurrence {
    var times: Int { task.timesCount }
    /// How many of its times are done: all of them once it's checked off.
    var unitsDone: Int {
        let n = times
        if isDone { return n }
        return n > 1 ? min(n - 1, Swift.max(0, task.timesDone?[task.roundKey(on: day)] ?? 0)) : 0
    }
    var unitsLeft: Int { times - unitsDone }
    /// An until-done item listed apart from the day's own: everything but an ordinary task on its own day.
    var isOngoing: Bool { isUntilDone && !(task.isDayTask && day.startOfDay <= task.startDate.startOfDay) }
}

/// The ring and "x of y" counts: every item counts as many times as it's done. `part`: what the open ones that are
/// partly done add up to (0.4 for a task that is 40% done), which moves the ring but not the counts.
struct DayCount {
    var done = 0, settled = 0, total = 0, part = 0.0
    var left: Int { total - settled }
    init(_ items: [Occurrence]) {
        for o in items {
            total += o.times
            done += o.unitsDone
            settled += o.isMissed ? o.times : o.unitsDone
            if !o.isResolved { part += o.partFraction }
        }
    }
}

extension Store {
    /// One reflection for each time done now; the last time checks the task off. `minutes` is for all of them, split
    /// evenly. Every reflection needs the minimum number of words, or nothing is saved. `part`: only part of it was done.
    @discardableResult func completeSome(_ occ: Occurrence, reflections texts: [String], minutes: Int? = nil, part: PartAnswer? = nil) -> Bool {
        guard var t = task(occ.task.id) else { return false }
        if let part { return completePart(occ, part, reflection: texts.joined(separator: "\n\n"), minutes: minutes) }
        if t.timesCount == 1 {
            let before = reflections.count
            complete(occ, reflection: texts.joined(separator: "\n\n"), minutes: minutes)
            return reflections.count > before
        }
        let o = Occurrence(task: t, day: occ.day), n = o.times, had = o.unitsDone
        let texts = Array(texts.prefix(n - had))
        guard !o.isResolved, !texts.isEmpty, texts.allSatisfy({ countWords($0) >= settings.minReflectionWords }) else { return false }
        let now = Date(), key = o.key, round = t.roundKey(on: o.day), upTo = had + texts.count, all = upTo >= n
        let ids = (had + 1...upTo).map { t.unitID(on: o.day, $0) }
        if let minutes, minutes > 0 {
            let each = Swift.max(1, Int((Double(minutes) / Double(texts.count)).rounded()))
            for k in had + 1...upTo { t.timeTaken = (t.timeTaken ?? [:]).merging(["\(key)#\(k)": each]) { $1 } }
        }
        if all {
            t.timesDone?[round] = nil
            t.completions[key] = now
            t.missed?[key] = nil
        } else {
            t.timesDone = (t.timesDone ?? [:]).merging([round: upTo]) { $1 }
            // A habit's steps start over for the next time.
            t.stepsDone?[key] = nil
            if t.stepsDone?.isEmpty == true { t.stepsDone = nil }
        }
        if t.timesDone?.isEmpty == true { t.timesDone = nil }
        upsert(t)
        if all { armFollowUps(of: t.id, key: key) }
        addUnits(t, key: key, round: round, parts: texts.enumerated().map { "\(had + 1 + $0.offset) of \(n): \($0.element.trimmingCharacters(in: .whitespacesAndNewlines))" }, more: had > 0, at: now)
        if all, t.source == "gtasks" { onGoogleTaskChange?(t, "completed") }
        focusMove(o.id, to: .finished, as: ids, settled: all)
        onUnits?(t, o.id, ids)
        if all { onComplete?(t, key) }
        return true
    }

    /// Adds to this round's reflection (the first time starts one). It's filed under the day of its latest time.
    /// `inParts`: one task done in parts, with outcome "part" until all of it is done.
    func addUnits(_ t: PlanTask, key: String, round: String, parts: [String], more: Bool, at now: Date, inParts: Bool = false, outcome: String? = nil) {
        let text = parts.joined(separator: "\n\n"), at = parts.map { _ in now }
        let same = reflections.indices.filter { reflections[$0].taskID == t.id && reflections[$0].round == round && (reflections[$0].outcome == nil || reflections[$0].isPart) }
        if more, let i = same.max(by: { reflections[$0].createdAt < reflections[$1].createdAt }) {
            var r = reflections[i]
            r.text += "\n\n" + text
            r.occurrenceKey = key
            r.units = (r.units ?? [r.createdAt]) + at
            if inParts { r.inParts = true }
            r.outcome = outcome
            reflections[i] = r
        } else {
            var r = Reflection(taskID: t.id, taskTitle: t.title, occurrenceKey: key, text: text, createdAt: now)
            r.round = round
            r.units = at
            if inParts { r.inParts = true }
            r.outcome = outcome
            reflections.insert(r, at: 0)
        }
    }

    /// Takes back the last of the times done (its reflection stays, like unchecking anything).
    func takeBack(_ occ: Occurrence) {
        guard var t = task(occ.task.id) else { return }
        let o = Occurrence(task: t, day: occ.day, fixedKey: occ.fixedKey), n = o.unitsDone
        guard o.times > 1 else { uncomplete(occ); return }
        guard n > 0 else { return }
        let round = t.roundKey(on: o.day), id = t.unitID(on: o.day, n), key = o.key
        let wasDone = o.isDone
        t.completions[key] = nil
        t.timesDone = (t.timesDone ?? [:]).merging([round: n - 1]) { $1 }
        if n == 1 { t.timesDone?[round] = nil }
        if t.timesDone?.isEmpty == true { t.timesDone = nil }
        upsert(t)
        if wasDone {
            disarmFollowUps(of: t.id, key: key)
            if t.source == "gtasks" { onGoogleTaskChange?(t, "needsAction") }
        }
        focusMove(id, to: .pending, as: ["\(t.id.uuidString)|\(key)"])
        onUnitBack?(id)
    }
}
