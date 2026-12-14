import SwiftUI

// To-do lists on iPhone (To-Do List › Lists): a list's page, and the sheets to make or edit a list and to
// add tasks and habits you already have. Same sections as the Mac and web (TaskList.sections).

/// A list's name and color, with how many things are left on it.
struct ListLabel: View {
    @EnvironmentObject private var store: Store
    let list: TaskList
    var body: some View {
        let left = store.sections(of: list).left
        HStack(spacing: 10) {
            Circle().fill(list.color.color).frame(width: 10, height: 10)
            Text(list.title.isEmpty ? "Untitled list" : list.title)
            Spacer()
            if left > 0 { Text("\(left)").foregroundStyle(.secondary).monospacedDigit() }
        }
    }
}

struct ListScreen: View {
    @EnvironmentObject private var model: MobileModel
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let listID: UUID
    @State private var quick = ""
    @State private var editing: TaskList?
    @State private var adding = false
    @State private var showDone = false

    var body: some View {
        if let list = store.list(listID) {
            page(list)
        } else {
            // Deleted (here or on another device).
            Text("This list was deleted.").foregroundStyle(.secondary)
        }
    }

    private func page(_ list: TaskList) -> some View {
        let s = store.sections(of: list)
        let due = s.habits.compactMap(\.occ)
        return List {
            Section {
                HStack {
                    Image(systemName: "plus").foregroundStyle(Theme.accent)
                    TextField("Add a task, e.g. Lab report friday !2", text: $quick)
                        .submitLabel(.done)
                        .onSubmit { add(to: list) }
                }
            } footer: {
                let parsed = QuickAdd(quick)
                Text(quick.isEmpty || parsed.summary.isEmpty ? (list.notes.isEmpty ? "Type a day, a time, a priority or tags, as on Today." : list.notes)
                     : "\(parsed.title.isEmpty ? quick : parsed.title) · \(parsed.summary)")
            }
            if !s.habits.isEmpty {
                Section {
                    ForEach(s.habits) { h in
                        if let o = h.occ { MobileRow(occ: o, inList: true) } else { habitInfo(h.task) }
                    }
                } header: {
                    Text("Habits · \(due.isEmpty ? "none today" : "\(due.filter(\.isResolved).count)/\(due.count) done today")")
                }
            }
            if !s.open.isEmpty {
                Section("Tasks") {
                    ForEach(s.open) { e in MobileRow(occ: e.occ, showDate: !e.occ.day.isToday, inList: true) }
                }
            }
            if !s.waiting.isEmpty {
                Section("Not scheduled yet") {
                    ForEach(s.waiting) { t in
                        info(t) {
                            if let trig = t.after.flatMap({ store.task($0) }) { Text("Comes up after “\(trig.title)” is checked off") }
                            else { Text("Nothing to check off for now") }
                        }
                    }
                }
            }
            if !s.done.isEmpty {
                Section {
                    DisclosureGroup("Finished (\(s.done.count))", isExpanded: $showDone) {
                        ForEach(s.done) { t in
                            info(t) {
                                if let d = DateKey.date(t.lastSettledKey) {
                                    let day = d.formatted(.dateTime.month(.abbreviated).day())
                                    Text(t.lastSettledMissed ? "Not done \(day)" : "Done \(day)").foregroundStyle(t.lastSettledMissed ? .red : .green)
                                } else {
                                    Text("All done").foregroundStyle(.green)
                                }
                            }
                        }
                    }
                }
            }
            if s.isEmpty {
                Section {
                    Text("This list is empty. Add a task above, make a new habit for this list, or add tasks and habits you already have with the + menu.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(list.title.isEmpty ? "Untitled list" : list.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { model.newTask(list: list.id) } label: { Label("New Task", systemImage: "checklist") }
                    Button { model.newHabit(list: list.id) } label: { Label("New Habit", systemImage: "arrow.triangle.2.circlepath") }
                    Button { adding = true } label: { Label("Add Existing", systemImage: "text.badge.plus") }
                    Divider()
                    Button { editing = list } label: { Label("Edit List", systemImage: "pencil") }
                } label: { Image(systemName: "plus.circle.fill").font(.app(.title3)) }
            }
        }
        .sheet(item: $editing) { MobileListEditor(list: $0, isNew: false) }
        .sheet(isPresented: $adding) { MobileAddToList(list: list) }
    }

    private func add(to list: TaskList) {
        let text = quick.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let t = QuickAdd(text).task(fallback: text, settings: store.settings)
        store.upsert(t)
        store.setList(t.id, list.id)
        quick = ""
    }

    private func habitInfo(_ t: PlanTask) -> some View {
        info(t) {
            Text(t.planSummary ?? "Repeats")
            if let next = t.nextOccurrence(onOrAfter: Date().startOfDay.adding(days: 1)) {
                Text("Next: " + next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
            }
            if case let n = t.habitStats().streak, n > 0 { Label("\(n) in a row", systemImage: "flame") }
        }
    }

    private func info<Status: View>(_ t: PlanTask, @ViewBuilder status: () -> Status) -> some View {
        HStack(spacing: 12) {
            // Where the check and X boxes are on a row you can check off, so the titles line up.
            Color.clear.frame(width: 56, height: 1)
            RoundedRectangle(cornerRadius: 2).fill(t.color.color.opacity(0.55)).frame(width: 3, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).lineLimit(2)
                HStack(spacing: 8) { status() }.font(.app(.caption)).foregroundStyle(.secondary).labelStyle(TightLabel())
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.editing = store.task(t.id) ?? t }
    }
}

/// Make a list, or change its name, color and notes (and delete it).
struct MobileListEditor: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var list: TaskList
    let isNew: Bool
    @State private var confirmDelete = false

    var body: some View {
        let n = list.taskIDs.filter { store.task($0) != nil }.count
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. AP Chemistry", text: $list.title)
                    TextField("Notes (optional)", text: $list.notes, axis: .vertical).lineLimit(1...4)
                } footer: {
                    Text("A list for one topic, project or class. It holds tasks and habits, which also appear on Today, the calendar and Habits as usual.")
                }
                Section("Color") {
                    HStack(spacing: 10) {
                        ForEach(TaskColor.allCases) { c in
                            Circle().fill(c.color).frame(width: 26, height: 26)
                                .overlay(Circle().strokeBorder(.white, lineWidth: list.color == c ? 2.5 : 0))
                                .onTapGesture { list.color = c }
                                .accessibilityLabel(c.rawValue.capitalized)
                                .accessibilityAddTraits(list.color == c ? .isSelected : [])
                        }
                    }
                }
                if !isNew {
                    Section {
                        Button("Delete List", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? "New List" : "Edit List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Create" : "Save") { save() }
                        .disabled(list.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Delete “\(list.title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete List", role: .destructive) { store.deleteList(list.id); dismiss() }
            } message: {
                Text(n == 1 ? "Only the list is deleted. The one task or habit in it stays on Today, the calendar and Habits."
                     : n > 0 ? "Only the list is deleted. The \(n) tasks and habits in it stay on Today, the calendar and Habits." : "Only the list is deleted. It is empty.")
            }
        }
    }

    private func save() {
        var l = list
        l.title = l.title.trimmingCharacters(in: .whitespacesAndNewlines)
        l.notes = l.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep any tasks a sync added while this was open.
        if let cur = store.list(l.id) { l.taskIDs = cur.taskIDs }
        store.upsert(l)
        dismiss()
    }
}

/// Pick tasks and habits you already have to put in a list. One in another list moves.
struct MobileAddToList: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let list: TaskList
    @State private var search = ""
    @State private var picked: Set<UUID> = []

    var body: some View {
        let (habits, tasks) = candidates
        NavigationStack {
            List {
                if habits.isEmpty && tasks.isEmpty {
                    Text(search.isEmpty ? "Every task and habit you have is already in this list." : "No matches.").foregroundStyle(.secondary)
                }
                if !habits.isEmpty { Section("Habits") { ForEach(habits) { row($0) } } }
                if !tasks.isEmpty {
                    Section {
                        ForEach(tasks) { row($0) }
                    } header: { Text("Tasks") } footer: { Text("Finished tasks are not shown. One that is in another list moves to this one.") }
                }
            }
            .searchable(text: $search, prompt: "Search by title or tag")
            .navigationTitle("Add to \(list.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(picked.isEmpty ? "Add" : "Add \(picked.count)") {
                        // Everything picked, also what the search hides now.
                        for t in store.tasks.filter({ picked.contains($0.id) }).sorted(by: { $0.title < $1.title }) { store.setList(t.id, list.id) }
                        dismiss()
                    }
                    .disabled(picked.isEmpty)
                }
            }
        }
    }

    private var candidates: ([PlanTask], [PlanTask]) {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "#", with: "")
        let inThis = Set(store.list(list.id)?.taskIDs ?? list.taskIDs)
        let all = store.tasks.filter { t in
            t.archived != true && !t.isEvent && !inThis.contains(t.id)
                && (t.isHabit || t.listEntry() != nil || (!t.hasHistory && t.isWaiting))
                && (q.isEmpty || t.title.lowercased().contains(q) || t.tagList.contains { $0.contains(q) })
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        return (all.filter(\.isHabit), all.filter { !$0.isHabit })
    }

    private func row(_ t: PlanTask) -> some View {
        let on = picked.contains(t.id)
        return Button {
            if on { picked.remove(t.id) } else { picked.insert(t.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(on ? Theme.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).foregroundStyle(.primary)
                    HStack(spacing: 8) {
                        Text(t.isHabit ? (t.planSummary ?? "Habit") : (t.planSummary ?? t.startDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())))
                        if let other = store.listOf(t.id) { Text("moves from \(other.title)") }
                    }
                    .font(.app(.caption)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Circle().fill(t.color.color).frame(width: 9, height: 9)
            }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
