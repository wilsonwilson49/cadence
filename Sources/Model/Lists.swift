import Foundation

// To-do lists: one per topic, project or class, holding tasks and habits. A list is its own synced record
// ("list") with the IDs of its tasks and habits in the order they were added, so the tasks themselves don't
// change (and an older copy of the app that doesn't know about lists can't drop the link when it saves a task).
// A task or habit is in at most one list. Same rules as the web app (model.js: listSections, moveToList).

struct TaskList: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var color: TaskColor = .blue
    var notes = ""
    /// Its tasks and habits, in the order they were added.
    var taskIDs: [UUID] = []
    var createdAt = Date()
    var updatedAt: Date?
    var archived: Bool?

    init(title: String, color: TaskColor = .blue, taskIDs: [UUID] = []) {
        self.title = title; self.color = color; self.taskIDs = taskIDs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        title = c.value(.title, "")
        color = c.value(.color, TaskColor.blue)
        notes = c.value(.notes, "")
        // One unreadable ID shouldn't lose the rest.
        taskIDs = c.value(.taskIDs, [String]()).compactMap(UUID.init(uuidString:))
        createdAt = c.value(.createdAt, Date())
        updatedAt = c.value(.updatedAt, nil as Date?)
        archived = c.value(.archived, nil as Bool?)
    }

    /// The lists after putting a task in `listID` (or in none): only the lists that changed.
    static func moving(_ lists: [TaskList], task: UUID, to listID: UUID?) -> [TaskList] {
        lists.compactMap { l in
            let has = l.taskIDs.contains(task), want = l.id == listID
            var c = l
            if has && !want { c.taskIDs.removeAll { $0 == task }; return c }
            if !has && want { c.taskIDs.append(task); return c }
            return nil
        }
    }

    /// The list a task is in (the first one, if a sync ever put it in two).
    static func of(_ task: UUID, in lists: [TaskList]) -> TaskList? {
        lists.first { $0.archived != true && $0.taskIDs.contains(task) }
    }

    /// The list's page: habits (with today's item if they come up today), open tasks (each once, at the day it
    /// stands on, soonest first), tasks with no day yet (a follow-up still waiting), and finished ones.
    func sections(tasks: [UUID: PlanTask], today: Date = Date()) -> ListSections {
        var s = ListSections(), seen = Set<UUID>()
        var open: [(Int, ListSections.Entry)] = [], done: [(Int, String, PlanTask)] = []
        let t0 = today.startOfDay
        for (i, id) in taskIDs.enumerated() {
            guard let t = tasks[id], !seen.contains(id), t.archived != true, !t.isEvent else { continue }
            seen.insert(id)
            if t.isHabit {
                s.habits.append(.init(task: t, occ: t.occurs(on: t0) ? Occurrence(task: t, day: t0) : nil))
            } else if let occ = t.listEntry(today: t0) {
                open.append((i, .init(task: t, occ: occ)))
            } else if t.hasHistory || (t.isBonus && t.bonusFinished) {
                done.append((i, t.lastSettledKey, t))
            } else {
                s.waiting.append(t)
            }
        }
        s.open = open.sorted { ($0.1.occ.day, $0.0) < ($1.1.occ.day, $1.0) }.map(\.1)
        s.done = done.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.2)
        return s
    }
}

extension TaskList: SyncedRecord { var stampFallback: Date { createdAt } }

struct ListSections {
    struct Habit: Identifiable { let task: PlanTask; let occ: Occurrence?; var id: UUID { task.id } }
    struct Entry: Identifiable { let task: PlanTask; let occ: Occurrence; var id: String { occ.id } }
    var habits: [Habit] = []
    var open: [Entry] = []
    var waiting: [PlanTask] = []
    var done: [PlanTask] = []

    /// Still to do: open tasks not checked off, and habits due today.
    var left: Int { open.filter { !$0.occ.isResolved }.count + habits.filter { $0.occ.map { !$0.isResolved } ?? false }.count }
    var isEmpty: Bool { habits.isEmpty && open.isEmpty && waiting.isEmpty && done.isEmpty }
}

extension PlanTask {
    /// Where a task in a list stands: overdue, today, or the next day it comes up. nil when nothing is left.
    func listEntry(today: Date = Date()) -> Occurrence? {
        if archived == true || isEvent { return nil }
        let t0 = today.startOfDay
        if isBonus { return bonusListed(on: t0) ? Occurrence(task: self, day: t0) : nil }
        if !isUntilDone && !recurrence.isRepeating && !isOptional && !isWaiting && !hasHistory && startDate.startOfDay < t0 {
            return Occurrence(task: self, day: startDate.startOfDay)
        }
        return nextOccurrence(onOrAfter: t0).map { Occurrence(task: self, day: $0) }
    }

    /// The newest day it was checked off or marked as not done ("yyyy-MM-dd"), or "".
    var lastSettledKey: String {
        (Array(completions.keys) + Array((missed ?? [:]).keys)).map { String($0.prefix(10)) }.max() ?? ""
    }
    /// Its newest settled day was a "didn't do it".
    var lastSettledMissed: Bool {
        let k = lastSettledKey
        return !k.isEmpty && !completions.keys.contains { $0.hasPrefix(k) }
    }
}
