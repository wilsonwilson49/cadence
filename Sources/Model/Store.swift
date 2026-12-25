import Foundation
import Combine

/// All persistent app data: tasks, reflections and settings, saved as one JSON file.
@MainActor
final class Store: ObservableObject {
    @Published var tasks: [PlanTask] = [] { didSet { stampTasks(oldValue); scheduleSave() } }
    @Published var reflections: [Reflection] = [] { didSet { stampReflections(oldValue); scheduleSave() } }
    @Published var settings = AppSettings() { didSet { stampSettings(oldValue); scheduleSave() } }
    /// Focus sessions and daily screen-time summaries: written whole, so whoever writes sets updatedAt.
    @Published var focusSessions: [FocusSession] = [] { didSet { scheduleSave() } }
    @Published var screenDays: [ScreenDay] = [] { didSet { scheduleSave() } }
    @Published var projects: [Project] = [] { didSet { stampProjects(oldValue); scheduleSave() } }
    @Published var courses: [Course] = [] { didSet { stamp(\.courses, oldValue, kind: "course"); scheduleSave() } }
    @Published var studyLogs: [StudyLog] = [] { didSet { stamp(\.studyLogs, oldValue, kind: "study"); scheduleSave() } }
    @Published var notes: [Note] = [] { didSet { stamp(\.notes, oldValue, kind: "note"); scheduleSave() } }
    @Published var customReminders: [CustomReminder] = [] { didSet { stamp(\.customReminders, oldValue, kind: "reminder"); scheduleSave() } }
    /// To-do lists (a topic, project or class) holding tasks and habits by ID. See Lists.swift.
    @Published var lists: [TaskList] = [] { didSet { stamp(\.lists, oldValue, kind: "list"); scheduleSave() } }

    /// Deleted records ("task|<id>" / "reflection|<id>") → when, so deletions sync too.
    private(set) var tombstones: [String: Date] = [:]
    private(set) var settingsUpdatedAt: Date?

    let fileURL: URL
    private var saveItem: DispatchWorkItem?
    private var isLoading = false
    private var applyingRemote = false
    private var stamping = false

    private struct Snapshot: Codable {
        var tasks: [PlanTask]
        var reflections: [Reflection]
        var settings: AppSettings
        var tombstones: [String: Date]?
        var settingsUpdatedAt: Date?
        var focusSessions: [FocusSession]?
        var screenDays: [ScreenDay]?
        var projects: [Project]?
        var courses: [Course]?
        var studyLogs: [StudyLog]?
        var notes: [Note]?
        var customReminders: [CustomReminder]?
        var lists: [TaskList]?
    }

    init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("cadence.json")
        load()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let snap = try decoder.decode(Snapshot.self, from: data)
            isLoading = true
            tasks = snap.tasks
            reflections = snap.reflections
            settings = snap.settings
            tombstones = snap.tombstones ?? [:]
            focusSessions = snap.focusSessions ?? []
            screenDays = snap.screenDays ?? []
            projects = snap.projects ?? []
            courses = snap.courses ?? []
            studyLogs = snap.studyLogs ?? []
            notes = snap.notes ?? []
            customReminders = snap.customReminders ?? []
            lists = snap.lists ?? []
            settingsUpdatedAt = snap.settingsUpdatedAt
            isLoading = false
            correctEarlySessions()
        } catch {
            // Never silently lose data: keep the unreadable file next to the new one.
            let backup = fileURL.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            NSLog("Cadence: could not read data file (%@); backed up to %@", "\(error)", backup.path)
        }
    }

    private func scheduleSave() {
        guard !isLoading else { return }
        saveItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        saveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    func saveNow() {
        saveItem?.cancel()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(Snapshot(tasks: tasks, reflections: reflections, settings: settings,
                                                   tombstones: tombstones, settingsUpdatedAt: settingsUpdatedAt,
                                                   focusSessions: focusSessions, screenDays: screenDays, projects: projects,
                                                   courses: courses, studyLogs: studyLogs, notes: notes, customReminders: customReminders,
                                                   lists: lists))
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Cadence: save failed: %@", "\(error)")
        }
    }

    // MARK: Change tracking (for sync)

    /// Every edit, from any view, passes through these didSet hooks: changed records get a fresh
    /// `updatedAt` and removed ones a tombstone. Remote changes skip this so they keep their stamps.
    private func stampTasks(_ old: [PlanTask]) {
        guard !isLoading, !applyingRemote, !stamping else { return }
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Date()
        var updated = tasks
        var changed = false
        for i in updated.indices {
            if let o = oldByID[updated[i].id] {
                var a = o, b = updated[i]
                a.updatedAt = nil; b.updatedAt = nil
                if a == b { continue }
            }
            updated[i].updatedAt = now
            changed = true
        }
        let ids = Set(tasks.map(\.id))
        for o in old where !ids.contains(o.id) { tombstones["task|\(o.id.uuidString)"] = now }
        if changed { stamping = true; tasks = updated; stamping = false }
    }

    private func stampReflections(_ old: [Reflection]) {
        guard !isLoading, !applyingRemote, !stamping else { return }
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Date()
        var updated = reflections
        var changed = false
        for i in updated.indices {
            if let o = oldByID[updated[i].id] {
                var a = o, b = updated[i]
                a.updatedAt = nil; b.updatedAt = nil
                if a == b { continue }
            }
            updated[i].updatedAt = now
            changed = true
        }
        let ids = Set(reflections.map(\.id))
        for o in old where !ids.contains(o.id) { tombstones["reflection|\(o.id.uuidString)"] = now }
        if changed { stamping = true; reflections = updated; stamping = false }
    }

    private func stampProjects(_ old: [Project]) {
        guard !isLoading, !applyingRemote, !stamping else { return }
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Date()
        var updated = projects
        var changed = false
        for i in updated.indices {
            if let o = oldByID[updated[i].id] {
                var a = o, b = updated[i]
                a.updatedAt = nil; b.updatedAt = nil
                if a == b { continue }
            }
            updated[i].updatedAt = now
            changed = true
        }
        let ids = Set(projects.map(\.id))
        for o in old where !ids.contains(o.id) { tombstones["project|\(o.id.uuidString)"] = now }
        if changed { stamping = true; projects = updated; stamping = false }
    }

    /// Same as stampProjects, for any synced record list (courses, study logs, notes).
    private func stamp<T: SyncedRecord>(_ path: ReferenceWritableKeyPath<Store, [T]>, _ old: [T], kind: String) {
        guard !isLoading, !applyingRemote, !stamping else { return }
        let current = self[keyPath: path]
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Date()
        var updated = current
        var changed = false
        for i in updated.indices {
            if let o = oldByID[updated[i].id] {
                var a = o, b = updated[i]
                a.updatedAt = nil; b.updatedAt = nil
                if a == b { continue }
            }
            updated[i].updatedAt = now
            changed = true
        }
        let ids = Set(current.map(\.id))
        for o in old where !ids.contains(o.id) { tombstones["\(kind)|\(o.id.uuidString)"] = now }
        if changed { stamping = true; self[keyPath: path] = updated; stamping = false }
    }

    private func pending<T: SyncedRecord>(_ list: [T], kind: String, since: Date?, _ newer: (Date) -> Bool, into out: inout [SyncChange]) {
        for r in list where since == nil || (r.updatedAt.map(newer) ?? false) {
            out.append(SyncChange(kind: kind, id: r.id.uuidString, updatedAt: r.updatedAt ?? r.stampFallback, deleted: false, data: Self.jsonObject(r)))
        }
    }

    private func merge<T: SyncedRecord>(_ list: inout [T], _ c: SyncChange) {
        guard let id = UUID(uuidString: c.id) else { return }
        let i = list.firstIndex { $0.id == id }
        if let i, (list[i].updatedAt ?? list[i].stampFallback) > c.updatedAt { return }
        if c.deleted {
            if let i { list.remove(at: i) }
            tombstones["\(c.kind)|\(c.id.uppercased())"] = nil
            return
        }
        guard let obj = c.data, let data = try? JSONSerialization.data(withJSONObject: obj),
              var r = try? Self.syncDecoder.decode(T.self, from: data) else { return }
        r.updatedAt = c.updatedAt
        if let i { list[i] = r } else { list.append(r) }
    }

    private func stampSettings(_ old: AppSettings) {
        guard !isLoading, !applyingRemote else { return }
        if SyncedSettings(old) != SyncedSettings(settings) { settingsUpdatedAt = Date() }
    }

    struct SyncChange {
        var kind: String
        var id: String
        var updatedAt: Date
        var deleted: Bool
        var data: Any?
    }

    private static let syncEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let syncDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private static func jsonObject<T: Encodable>(_ value: T) -> Any? {
        guard let data = try? syncEncoder.encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// Everything edited after `since` (or everything, on the first sync).
    func pendingChanges(since: Date?) -> [SyncChange] {
        func newer(_ d: Date) -> Bool { since.map { d > $0 } ?? true }
        var out: [SyncChange] = []
        for t in tasks {
            let stamp = t.updatedAt ?? t.createdAt
            if since == nil || (t.updatedAt.map(newer) ?? false) {
                out.append(SyncChange(kind: "task", id: t.id.uuidString, updatedAt: stamp, deleted: false, data: Self.jsonObject(t)))
            }
        }
        for r in reflections {
            let stamp = r.updatedAt ?? r.createdAt
            if since == nil || (r.updatedAt.map(newer) ?? false) {
                out.append(SyncChange(kind: "reflection", id: r.id.uuidString, updatedAt: stamp, deleted: false, data: Self.jsonObject(r)))
            }
        }
        for f in focusSessions where since == nil || (f.updatedAt.map(newer) ?? false) {
            out.append(SyncChange(kind: "focus", id: f.id.uuidString, updatedAt: f.updatedAt ?? f.endedAt, deleted: false, data: Self.jsonObject(f)))
        }
        for d in screenDays where since == nil || (d.updatedAt.map(newer) ?? false) {
            out.append(SyncChange(kind: "screen", id: d.id, updatedAt: d.updatedAt ?? Date(), deleted: false, data: Self.jsonObject(d)))
        }
        for p in projects where since == nil || (p.updatedAt.map(newer) ?? false) {
            out.append(SyncChange(kind: "project", id: p.id.uuidString, updatedAt: p.updatedAt ?? p.createdAt, deleted: false, data: Self.jsonObject(p)))
        }
        pending(courses, kind: "course", since: since, newer, into: &out)
        pending(studyLogs, kind: "study", since: since, newer, into: &out)
        pending(notes, kind: "note", since: since, newer, into: &out)
        pending(customReminders, kind: "reminder", since: since, newer, into: &out)
        pending(lists, kind: "list", since: since, newer, into: &out)
        for (key, when) in tombstones where newer(when) {
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count == 2 { out.append(SyncChange(kind: parts[0], id: parts[1], updatedAt: when, deleted: true, data: nil)) }
        }
        if since == nil || (settingsUpdatedAt.map(newer) ?? false) {
            out.append(SyncChange(kind: "settings", id: "main", updatedAt: settingsUpdatedAt ?? Date(timeIntervalSince1970: 0),
                                  deleted: false, data: Self.jsonObject(SyncedSettings(settings))))
        }
        return out
    }

    func hasPendingChanges(since: Date?) -> Bool { !pendingChanges(since: since).isEmpty }

    /// Applies changes from the server (last-writer-wins against our own stamps).
    func applyRemote(_ changes: [SyncChange]) {
        guard !changes.isEmpty else { return }
        applyingRemote = true
        defer { applyingRemote = false }
        var newTasks = tasks
        var newReflections = reflections
        var newSettings = settings
        var newProjects = projects
        var newCourses = courses, newLogs = studyLogs, newNotes = notes, newReminders = customReminders, newLists = lists
        for c in changes {
            switch c.kind {
            case "task":
                guard let id = UUID(uuidString: c.id) else { continue }
                let i = newTasks.firstIndex { $0.id == id }
                if let i, (newTasks[i].updatedAt ?? newTasks[i].createdAt) > c.updatedAt { continue }
                if c.deleted {
                    if let i { newTasks.remove(at: i) }
                    tombstones["task|\(c.id.uppercased())"] = nil
                    continue
                }
                guard let obj = c.data, let data = try? JSONSerialization.data(withJSONObject: obj),
                      var t = try? Self.syncDecoder.decode(PlanTask.self, from: data) else { continue }
                t.updatedAt = c.updatedAt
                if let i { newTasks[i] = t } else { newTasks.append(t) }
            case "reflection":
                guard let id = UUID(uuidString: c.id) else { continue }
                let i = newReflections.firstIndex { $0.id == id }
                if let i, (newReflections[i].updatedAt ?? newReflections[i].createdAt) > c.updatedAt { continue }
                if c.deleted {
                    if let i { newReflections.remove(at: i) }
                    tombstones["reflection|\(c.id.uppercased())"] = nil
                    continue
                }
                guard let obj = c.data, let data = try? JSONSerialization.data(withJSONObject: obj),
                      var r = try? Self.syncDecoder.decode(Reflection.self, from: data) else { continue }
                r.updatedAt = c.updatedAt
                if let i { newReflections[i] = r } else { newReflections.append(r) }
            case "focus":
                guard !c.deleted, let obj = c.data, let data = try? JSONSerialization.data(withJSONObject: obj),
                      var f = try? Self.syncDecoder.decode(FocusSession.self, from: data) else { continue }
                f.updatedAt = c.updatedAt
                if let i = focusSessions.firstIndex(where: { $0.id == f.id }) {
                    if (focusSessions[i].updatedAt ?? .distantPast) <= c.updatedAt { focusSessions[i] = f }
                } else { focusSessions.append(f) }
            case "screen":
                guard !c.deleted, let obj = c.data, let data = try? JSONSerialization.data(withJSONObject: obj),
                      var d = try? Self.syncDecoder.decode(ScreenDay.self, from: data) else { continue }
                d.updatedAt = c.updatedAt
                d.id = d.id.uppercased()
                if let i = screenDays.firstIndex(where: { $0.id == d.id }) {
                    if (screenDays[i].updatedAt ?? .distantPast) <= c.updatedAt { screenDays[i] = d }
                } else { screenDays.append(d) }
            case "settings":
                if let mine = settingsUpdatedAt, mine > c.updatedAt { continue }
                guard !c.deleted, let obj = c.data, let data = try? JSONSerialization.data(withJSONObject: obj),
                      let s = try? Self.syncDecoder.decode(SyncedSettings.self, from: data) else { continue }
                s.apply(to: &newSettings)
                settingsUpdatedAt = c.updatedAt
            case "project":
                guard let id = UUID(uuidString: c.id) else { continue }
                let i = newProjects.firstIndex { $0.id == id }
                if let i, (newProjects[i].updatedAt ?? newProjects[i].createdAt) > c.updatedAt { continue }
                if c.deleted {
                    if let i { newProjects.remove(at: i) }
                    tombstones["project|\(c.id.uppercased())"] = nil
                    continue
                }
                guard let obj = c.data, let data = try? JSONSerialization.data(withJSONObject: obj),
                      var p = try? Self.syncDecoder.decode(Project.self, from: data) else { continue }
                p.updatedAt = c.updatedAt
                if let i { newProjects[i] = p } else { newProjects.append(p) }
            case "course": merge(&newCourses, c)
            case "study": merge(&newLogs, c)
            case "note": merge(&newNotes, c)
            case "reminder": merge(&newReminders, c)
            case "list": merge(&newLists, c)
            default:
                continue
            }
        }
        tasks = newTasks
        projects = newProjects
        courses = newCourses
        studyLogs = newLogs
        notes = newNotes
        customReminders = newReminders
        lists = newLists
        reflections = newReflections.sorted { $0.createdAt > $1.createdAt }
        settings = newSettings
    }

    // MARK: Queries

    func task(_ id: UUID) -> PlanTask? { tasks.first { $0.id == id } }

    // MARK: Lists

    /// Lists in the order they were made.
    var activeLists: [TaskList] { lists.filter { $0.archived != true }.sorted { ($0.createdAt, $0.title) < ($1.createdAt, $1.title) } }
    func list(_ id: UUID?) -> TaskList? { id.flatMap { i in lists.first { $0.id == i } } }
    /// The list a task or habit is in.
    func listOf(_ taskID: UUID) -> TaskList? { TaskList.of(taskID, in: activeLists) }
    func upsert(_ l: TaskList) { if let i = lists.firstIndex(where: { $0.id == l.id }) { lists[i] = l } else { lists.append(l) } }
    /// Deletes the list only: its tasks and habits stay on Today, the calendars and Habits.
    func deleteList(_ id: UUID) { lists.removeAll { $0.id == id } }
    /// Puts a task or habit in a list (taking it out of any other), or in none.
    func setList(_ taskID: UUID, _ listID: UUID?) {
        let changed = TaskList.moving(lists, task: taskID, to: listID)
        guard !changed.isEmpty else { return }
        var all = lists
        for c in changed { if let i = all.firstIndex(where: { $0.id == c.id }) { all[i] = c } }
        lists = all
    }
    func sections(of l: TaskList, today: Date = Date()) -> ListSections {
        l.sections(tasks: Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), today: today)
    }

    // MARK: Projects

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }

    // MARK: Study and notes

    func course(_ id: UUID?) -> Course? { id.flatMap { i in courses.first { $0.id == i } } }
    var activeCourses: [Course] { courses.filter { $0.archived != true }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
    func upsert(_ c: Course) { if let i = courses.firstIndex(where: { $0.id == c.id }) { courses[i] = c } else { courses.append(c) } }
    func editCourse(_ id: UUID, _ change: (inout Course) -> Void) {
        guard let i = courses.firstIndex(where: { $0.id == id }) else { return }
        var c = courses[i]; change(&c); courses[i] = c
    }
    func deleteCourse(_ id: UUID) { courses.removeAll { $0.id == id } }
    func saveStudyLog(_ l: StudyLog) { if let i = studyLogs.firstIndex(where: { $0.id == l.id }) { studyLogs[i] = l } else { studyLogs.append(l) } }
    var sortedStudyLogs: [StudyLog] { studyLogs.sorted { $0.startedAt > $1.startedAt } }
    /// Minutes studied on a day (all modes).
    func studyMinutes(on day: Date) -> Int { studyLogs.filter { $0.startedAt.isSameDay(day) }.reduce(0) { $0 + $1.minutes } }
    /// Days in a row with some study, counting back from today (or yesterday, if nothing yet today).
    var studyStreak: Int {
        let days = Set(studyLogs.filter { $0.minutes > 0 }.map { DateKey.string($0.startedAt) })
        var d = Date().startOfDay
        if !days.contains(DateKey.string(d)) { d = d.adding(days: -1) }
        var n = 0
        while days.contains(DateKey.string(d)) { n += 1; d = d.adding(days: -1) }
        return n
    }
    var dueCardCount: Int { activeCourses.reduce(0) { $0 + $1.dueCards().count } }
    func upsert(_ n: Note) { if let i = notes.firstIndex(where: { $0.id == n.id }) { notes[i] = n } else { notes.append(n) } }
    /// Formatted text from the note editor. `docRev`: the synced version of the note it was typed in.
    func writeNote(_ id: UUID, _ blocks: [RichBlock], docRev: String?) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        var n = notes[i]
        n.rich = blocks; n.body = blocks.plainText; n.docRev = docRev
        if n != notes[i] { notes[i] = n }
    }
    func deleteNote(_ id: UUID) { notes.removeAll { $0.id == id } }
    func upsert(_ r: CustomReminder) { if let i = customReminders.firstIndex(where: { $0.id == r.id }) { customReminders[i] = r } else { customReminders.append(r) } }
    func deleteCustomReminder(_ id: UUID) { customReminders.removeAll { $0.id == id } }
    /// Next time each reminder goes off (looks two weeks ahead).
    func nextFire(_ r: CustomReminder, after now: Date = Date()) -> Date? {
        for d in 0..<15 { if let t = r.fireTimes(on: now.startOfDay.adding(days: d)).first(where: { $0 > now }) { return t } }
        return nil
    }
    var sortedNotes: [Note] {
        notes.sorted { a, b in
            if (a.pinned == true) != (b.pinned == true) { return a.pinned == true }
            return (a.updatedAt ?? a.createdAt) > (b.updatedAt ?? b.createdAt)
        }
    }
    func upsert(_ p: Project) {
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p } else { projects.append(p) }
    }
    func deleteProject(_ id: UUID) { projects.removeAll { $0.id == id } }
    /// Edits one project in place.
    func editProject(_ id: UUID, _ change: (inout Project) -> Void) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        var p = projects[i]; change(&p); projects[i] = p
    }
    /// Unfinished project deadlines up to `days` ahead, plus any overdue, soonest first.
    func projectDeadlines(within days: Int = 7, today: Date = Date()) -> [ProjectDeadline] {
        projects.flatMap { $0.deadlines(within: days, today: today) }.sorted(by: Store.deadlineOrder)
    }
    var activeProjects: [Project] { projects.filter { $0.archived != true }.sorted { ($0.due ?? "9999", $0.title) < ($1.due ?? "9999", $1.title) } }

    func saveFocusSession(_ s: FocusSession) {
        var s = s
        s.updatedAt = Date()
        if let i = focusSessions.firstIndex(where: { $0.id == s.id }) { focusSessions[i] = s } else { focusSessions.append(s) }
    }
    var sortedFocusSessions: [FocusSession] { focusSessions.sorted { $0.startedAt > $1.startedAt } }
    func screenDays(on day: Date) -> [ScreenDay] { let k = DateKey.string(day); return screenDays.filter { $0.date == k } }

    func occurrences(on day: Date) -> [Occurrence] {
        let d = day.startOfDay
        return tasks.filter { $0.occurs(on: d) }
            .map { Occurrence(task: $0, day: d) }
            .sorted(by: Store.order)
    }

    /// One-off tasks from earlier days that were never checked off.
    func overdue(today: Date = Date()) -> [Occurrence] {
        let t = today.startOfDay
        return tasks.filter { $0.archived != true && !$0.isEvent && !$0.isBonus && !$0.isOptional && !$0.isUntilDone && !$0.recurrence.isRepeating && $0.startDate.startOfDay < t && !$0.hasHistory && !$0.isWaiting }
            .map { Occurrence(task: $0, day: $0.startDate.startOfDay) }
            .sorted { $0.day < $1.day }
    }

    /// Everything that belongs on today's checklist: overdue items first, then today.
    /// Checklist items (tasks) on a day.
    func checklist(on day: Date) -> [Occurrence] { occurrences(on: day).filter { !$0.isEvent } }
    /// Cadence events on a day (your own + imported).
    func events(on day: Date) -> [Occurrence] { occurrences(on: day).filter(\.isEvent) }

    func todayChecklist() -> [Occurrence] { overdue() + checklist(on: Date()) }
    /// Everything on today's list you can start working on (Focus tab, decision wall): most important first, then in
    /// checklist order. Bonus tasks are listed apart (openBonusTasks).
    func workList() -> [Occurrence] {
        todayChecklist().filter { !$0.isResolved && !$0.isEvent }.enumerated()
            .sorted { ($0.element.task.priorityLevel?.rank ?? 5, $0.offset) < ($1.element.task.priorityLevel?.rank ?? 5, $1.offset) }
            .map(\.element)
    }

    var remainingToday: Int { DayCount(countedToday()).left + projectToday().filter { $0.item?.isDone == false }.count }

    /// Today's list as it counts in the progress ring: until-done items that aren't due yet are left out
    /// (they're under "Due later") unless marked urgent. Same window as project tasks ("On today").
    func countedToday(_ items: [Occurrence]? = nil, today: Date = Date()) -> [Occurrence] {
        (items ?? todayChecklist()).filter { $0.countsToday(window: settings.projectTodayDays, today: today) }
    }
    /// Until-done items on the list that aren't due yet: shown apart, not counted. (Optional items and ones with no
    /// deadline have their own lists, see Deadlines.swift.)
    func dueLater(_ items: [Occurrence]? = nil, today: Date = Date()) -> [Occurrence] {
        (items ?? todayChecklist()).filter { !$0.countsToday(window: settings.projectTodayDays, today: today) && !$0.task.isOptional && !$0.task.isNoDeadline }
            .sorted { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }
    }
    func setUrgent(_ taskID: UUID, _ on: Bool) {
        guard var t = task(taskID) else { return }
        t.urgent = on ? true : nil
        upsert(t)
    }

    /// Project subtasks on today's list and in its progress ring (urgent, or due within the setting's window).
    func projectToday(today: Date = Date()) -> [ProjectDeadline] {
        projects.flatMap { $0.todayItems(window: settings.projectTodayDays, today: today).today }.sorted(by: Store.deadlineOrder)
    }
    /// Project deadlines in the next week that aren't on today's list: shown apart, not counted.
    func projectUpcoming(today: Date = Date()) -> [ProjectDeadline] {
        projects.flatMap { $0.todayItems(window: settings.projectTodayDays, today: today).upcoming }.sorted(by: Store.deadlineOrder)
    }
    static func deadlineOrder(_ a: ProjectDeadline, _ b: ProjectDeadline) -> Bool {
        let ad = a.item?.isDone == true, bd = b.item?.isDone == true
        if ad != bd { return !ad }
        return (a.due ?? "0000", a.title) < (b.due ?? "0000", b.title)
    }
    /// Ticks a habit step for one occurrence. Returns true when that was the last one (time to check it off).
    @discardableResult func toggleStep(_ occ: Occurrence, _ step: UUID) -> Bool {
        guard var t = task(occ.task.id) else { return false }
        t.toggleStep(step, key: occ.key)
        upsert(t)
        let o = Occurrence(task: t, day: occ.day)
        return !o.isResolved && t.stepsDone(for: o).count == t.habitSteps.count && t.hasSteps
    }

    /// Checks a project subtask off (or back on). No reflection: these are steps, not daily tasks.
    func toggleProjectItem(_ d: ProjectDeadline) {
        guard let item = d.item else { return }
        editProject(d.project.id) { p in p.update(item.id) { $0.setDone(!item.isDone) } }
    }

    static func order(_ a: Occurrence, _ b: Occurrence) -> Bool {
        // Timed items by time; "any time" ones after them, higher priority first. (Same order on the web.)
        let pa = a.task.priorityLevel?.rank ?? 5, pb = b.task.priorityLevel?.rank ?? 5
        switch (a.task.timeMinutes, b.task.timeMinutes) {
        case let (x?, y?): return x != y ? x < y : pa != pb ? pa < pb : a.task.title < b.task.title
        case (nil, _?): return false
        case (_?, nil): return true
        case (nil, nil): return pa != pb ? pa < pb : a.task.createdAt < b.task.createdAt
        }
    }

    /// The check-off reflection, or with `missed` the "why it didn't happen" one.
    func reflection(for occ: Occurrence, missed: Bool = false) -> Reflection? {
        reflections.first { $0.taskID == occ.task.id && $0.occurrenceKey == occ.key && $0.isMissed == missed }
    }

    /// Consecutive days (ending today or yesterday) with at least one reflection.
    var reflectionStreak: Int {
        let days = Set(reflections.flatMap { $0.units ?? [$0.createdAt] }.map(\.startOfDay))
        var day = Date().startOfDay
        if !days.contains(day) { day = day.adding(days: -1) }
        var streak = 0
        while days.contains(day) { streak += 1; day = day.adding(days: -1) }
        return streak
    }

    // MARK: Mutations

    func upsert(_ task: PlanTask) {
        if let i = tasks.firstIndex(where: { $0.id == task.id }) { tasks[i] = task } else { tasks.append(task) }
    }

    /// Imported items are archived (hidden) so re-importing doesn't resurrect them.
    func delete(taskID: UUID) {
        if let i = tasks.firstIndex(where: { $0.id == taskID }), tasks[i].isImported {
            tasks[i].archived = true
        } else {
            tasks.removeAll { $0.id == taskID }
            setList(taskID, nil)
        }
    }

    /// Creates or refreshes imported tasks for one source within [from, to), and archives ones
    /// that vanished upstream (cancelled meetings). Completions, skips and alert choices are kept.
    @discardableResult
    func applyImport(source: String, items: [PlanTask], from: Date, to: Date, archiveMissing: Bool = true,
                     archiveIDs: Set<UUID> = []) -> (added: Int, updated: Int, removed: Int) {
        var list = tasks
        var added = 0, updated = 0, removed = 0
        let incoming = Set(items.map(\.id))
        for item in items {
            if let i = list.firstIndex(where: { $0.id == item.id }) {
                guard list[i].archived != true else { continue }
                var t = list[i]
                t.title = item.title; t.notes = item.notes; t.startDate = item.startDate
                t.timeMinutes = item.timeMinutes; t.durationMinutes = item.durationMinutes
                t.externalURL = item.externalURL; t.googleEventID = item.googleEventID
                t.sourceCalendar = item.sourceCalendar ?? t.sourceCalendar
                // Google also decides open/closed ("show as free/busy"); Calendly keeps what you chose.
                if source == "google" { t.busy = item.busy }
                if t != list[i] { list[i] = t; updated += 1 }
            } else {
                list.append(item); added += 1
            }
        }
        for i in list.indices where list[i].source == source && list[i].archived != true && !list[i].hasHistory {
            let missing = archiveMissing && !incoming.contains(list[i].id)
                && list[i].startDate >= from.startOfDay && list[i].startDate < to
            if missing || archiveIDs.contains(list[i].id) { list[i].archived = true; removed += 1 }
        }
        if added + updated + removed > 0 { tasks = list }
        return (added, updated, removed)
    }

    /// Checking something off always goes through here, and always records a reflection.
    /// `minutes`: how long it took, if you wrote it down.
    func complete(_ occ: Occurrence, reflection text: String, minutes: Int? = nil) {
        guard countWords(text) >= settings.minReflectionWords,
              let i = tasks.firstIndex(where: { $0.id == occ.task.id }) else { return }
        var t = tasks[i]
        if t.timesCount > 1 { completeSome(occ, reflections: [text], minutes: minutes); return }
        var key = occ.key
        if t.isBonus {
            // A bonus task goes under its next free check-off that day, and stops at its limit.
            guard !t.bonusUsedUp(on: occ.day) else { return }
            if t.completions[key] != nil { key = t.nextBonusKey(on: occ.day) }
        }
        t.completions[key] = Date()
        t.missed?[key] = nil
        // Done in parts: the time is for all of them, and this reflection joins theirs.
        let parts = t.partCount(on: occ.day), took = max(0, minutes ?? 0) + (parts > 0 ? t.partMinutes(on: occ.day) : 0)
        if took > 0 { t.timeTaken = (t.timeTaken ?? [:]).merging([key: took]) { $1 } }
        tasks[i] = t
        armFollowUps(of: t.id, key: key)
        if parts > 0 {
            addUnits(t, key: key, round: t.roundKey(on: occ.day), parts: ["The rest: \(text.trimmingCharacters(in: .whitespacesAndNewlines))"], more: true, at: Date(), inParts: true)
        } else {
            reflections.insert(Reflection(taskID: occ.task.id, taskTitle: occ.task.title,
                                          occurrenceKey: key, text: text), at: 0)
        }
        if tasks[i].source == "gtasks" { onGoogleTaskChange?(tasks[i], "completed") }
        focusMove(occ.id, to: .finished, as: ["\(t.id.uuidString)|\(key)"])
        onComplete?(tasks[i], key)
    }

    /// Set by the app: a check-off just happened (a bonus task finished during a focus session counts for it).
    var onComplete: ((PlanTask, String) -> Void)?
    /// Some of a task's several times were checked off (its occurrence id, and the unit ids), or one was taken back.
    var onUnits: ((PlanTask, String, [String]) -> Void)?
    var onUnitBack: ((String) -> Void)?

    /// Set by the app: pushes a Google Tasks item's status ("completed" / "needsAction") to Google.
    var onGoogleTaskChange: ((PlanTask, String) -> Void)?

    /// "Didn't do it / couldn't": settles the item without checking it off, with a reflection on why.
    func miss(_ occ: Occurrence, reflection text: String) {
        guard countWords(text) >= settings.minReflectionWords,
              let i = tasks.firstIndex(where: { $0.id == occ.task.id }) else { return }
        var t = tasks[i]
        t.completions[occ.key] = nil
        t.missed = (t.missed ?? [:]).merging([occ.key: Date()]) { $1 }
        tasks[i] = t
        reflections.insert(Reflection(taskID: occ.task.id, taskTitle: occ.task.title,
                                      occurrenceKey: occ.key, text: text, outcome: "missed"), at: 0)
        focusMove(occ.id, to: .dropped)
    }

    /// Undoing "didn't do it" keeps the reflection, like unchecking.
    func unmiss(_ occ: Occurrence) {
        guard let i = tasks.firstIndex(where: { $0.id == occ.task.id }) else { return }
        tasks[i].missed?[occ.key] = nil
    }

    /// Unchecking keeps the reflection: it is part of the record.
    func uncomplete(_ occ: Occurrence) {
        guard let i = tasks.firstIndex(where: { $0.id == occ.task.id }) else { return }
        if tasks[i].timesCount > 1 { takeBack(occ); return }
        tasks[i].completions[occ.key] = nil
        disarmFollowUps(of: occ.task.id, key: occ.key)
        if tasks[i].source == "gtasks" { onGoogleTaskChange?(tasks[i], "needsAction") }
        focusMove(occ.id, to: .pending)
    }

    enum DeleteScope { case one, fromHere, all }

    /// Deletes a repeating item's occurrence: just this one (its day is skipped; for an until-done task, the whole
    /// round), this one and every later one (the repeat ends the day before; past check-offs stay), or all of it.
    func delete(_ occ: Occurrence, scope: DeleteScope) {
        guard var t = task(occ.task.id) else { return }
        let day = (t.isUntilDone ? t.currentRepStart(on: occ.day) : nil) ?? occ.day.startOfDay
        switch scope {
        case .all:
            delete(taskID: t.id)
        case .one:
            guard t.recurrence.isRepeating else { delete(taskID: t.id); return }
            t.skipped.insert(DateKey.string(day))
            upsert(t)
        case .fromHere:
            guard t.recurrence.isRepeating, day > t.startDate.startOfDay else { delete(taskID: t.id); return }
            t.recurrence.end = .onDate(day.adding(days: -1))
            upsert(t)
        }
    }

    func skip(_ occ: Occurrence) {
        guard let i = tasks.firstIndex(where: { $0.id == occ.task.id }) else { return }
        tasks[i].skipped.insert(occ.key)
    }

    func deleteReflection(_ id: UUID) { reflections.removeAll { $0.id == id } }
}
