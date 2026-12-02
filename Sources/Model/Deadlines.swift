import Foundation

// Optional tasks and tasks with no deadline. Same rules as isOptional and isNoDeadline in model.js.
//
// Optional: worth doing, but not required. It is on its day's list in a section of its own and never counts in today's
// progress. It is never overdue or past due, it has no "didn't do it" box, and it doesn't keep after you. If it isn't
// done by its due date (its own day, for most), it leaves the list and nothing is recorded against you.
//
// No deadline: an until-done task without a due date. It stays on the list from the day it starts until it is checked
// off, and it isn't counted in today's progress unless you mark it urgent.

extension PlanTask {
    /// Only tasks can be optional (events, habits and bonus tasks have their own rules).
    var isOptional: Bool { optional == true && !isEvent && !isBonus && !isHabit }
    /// A one-off until-done task with no due date (a follow-up gets its due date when it is set off).
    var isNoDeadline: Bool { isUntilDone && !isCycle && !recurrence.isRepeating && dueDate == nil && after == nil }
    /// An optional task after its due date: it is no longer on the list.
    func optionalLapsed(on day: Date) -> Bool {
        guard isOptional else { return false }
        if let due = dueDate { return day.startOfDay > due.startOfDay }
        return !isUntilDone && day.startOfDay > startDate.startOfDay
    }
}

extension Store {
    func setOptional(_ taskID: UUID, _ on: Bool) {
        guard var t = task(taskID) else { return }
        t.optional = on ? true : nil
        if on { t.nag = nil; t.nagEvery = nil; t.urgent = nil }
        upsert(t)
    }
    /// Optional items on today's list: never counted in its progress.
    func optionalToday(_ items: [Occurrence]? = nil) -> [Occurrence] {
        (items ?? todayChecklist()).filter(\.task.isOptional)
    }
    /// Tasks with no deadline on today's list that aren't counted (not urgent, not settled today).
    func noDeadlineToday(_ items: [Occurrence]? = nil, today: Date = Date()) -> [Occurrence] {
        (items ?? todayChecklist()).filter { $0.task.isNoDeadline && !$0.task.isOptional && !$0.countsToday(window: settings.projectTodayDays, today: today) }
            .sorted { $0.task.startDate < $1.task.startDate }
    }
}
