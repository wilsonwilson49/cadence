import SwiftUI

// To-do lists (a topic, project or class) on the To-Do List screen: the row of lists, a list's page,
// and the sheets to make or edit a list and to add tasks and habits you already have.

/// "Everything", each list (with how many things are left on it) and "New list".
struct ListBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    @State private var creating: TaskList?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(nil, title: "Everything", color: nil, left: 0)
                    .help("Tasks from every list, and ones in no list")
                ForEach(store.activeLists) { l in
                    chip(l.id, title: l.title.isEmpty ? "Untitled list" : l.title, color: l.color.color, left: store.sections(of: l).left)
                }
                Button {
                    creating = TaskList(title: "", color: TaskColor.allCases[store.activeLists.count % TaskColor.allCases.count])
                } label: { Label("New List", systemImage: "plus") }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .padding(.leading, 4)
            }
            .padding(.horizontal, 22)
        }
        .sheet(item: $creating) { ListEditorSheet(list: $0, isNew: true) }
    }

    private func chip(_ id: UUID?, title: String, color: Color?, left: Int) -> some View {
        let on = model.todoListID == id
        return Button { model.todoListID = id } label: {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) } else { Image(systemName: "checklist").foregroundStyle(.secondary) }
                Text(title).fontWeight(on ? .semibold : .regular)
                if left > 0 { Text("\(left)").font(.app(.caption).weight(.semibold)).monospacedDigit().foregroundStyle(.secondary) }
            }
            .font(.app(.callout))
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(Capsule().fill(on ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08)))
            .overlay(Capsule().strokeBorder(on ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.2)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(left > 0 ? "\(left) left to do" : "")
    }
}

/// One list: its habits, open tasks (each once, at the day it stands on), tasks not scheduled yet, and finished ones.
struct ListPage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    let list: TaskList
    @State private var quick = ""
    @State private var editing: TaskList?
    @State private var adding = false
    @State private var showDone = false

    var body: some View {
        let s = store.sections(of: list)
        VStack(spacing: 0) {
            ScreenHeader(title: list.title.isEmpty ? "Untitled list" : list.title,
                         subtitle: list.notes.isEmpty ? "A to-do list. Its tasks and habits also appear on Today, the calendars and Habits." : list.notes) {
                Button("Edit List…") { editing = list }
            }
            ListBar().padding(.bottom, 10)
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "plus").foregroundStyle(Color.accentColor)
                    TextField("Add a task to \(list.title), e.g. Lab report friday !2", text: $quick)
                        .textFieldStyle(.plain)
                        .onSubmit(add)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
                Button { model.newTask(list: list.id) } label: { Label("New Task", systemImage: "plus") }
                Button { model.newHabit(list: list.id) } label: { Label("New Habit", systemImage: "arrow.triangle.2.circlepath") }
                Button { adding = true } label: { Label("Add Existing…", systemImage: "text.badge.plus") }
            }
            .padding(.horizontal, 22)
            let parsed = QuickAdd(quick)
            Text(quick.isEmpty || parsed.summary.isEmpty ? "The box understands the same words as the one on Today: a day, a time, a priority and tags."
                 : "\(parsed.title.isEmpty ? quick : parsed.title) · \(parsed.summary)")
                .font(.app(.caption)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !s.habits.isEmpty { habitsSection(s) }
                    if !s.open.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionTitle(text: "Tasks", symbol: "checklist", count: s.open.filter { !$0.occ.isResolved }.count)
                            Card { VStack(spacing: 0) {
                                ForEach(Array(s.open.enumerated()), id: \.element.id) { i, e in
                                    if i > 0 { Divider().padding(.leading, 42) }
                                    ChecklistRow(occ: e.occ, showDate: !e.occ.day.isToday, inList: true)
                                }
                            } }
                        }
                    }
                    if !s.waiting.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionTitle(text: "Not scheduled yet", symbol: "clock", count: s.waiting.count)
                            Card { VStack(spacing: 0) {
                                ForEach(Array(s.waiting.enumerated()), id: \.element.id) { i, t in
                                    if i > 0 { Divider() }
                                    ListInfoRow(task: t) {
                                        if let trig = t.after.flatMap({ store.task($0) }) {
                                            Label("Comes up after “\(trig.title)” is checked off", systemImage: "arrow.forward")
                                        } else {
                                            Label("Nothing to check off for now", systemImage: "clock")
                                        }
                                    }
                                }
                            } }
                        }
                    }
                    if !s.done.isEmpty { doneSection(s) }
                    if s.isEmpty { empty }
                }
                .padding(22)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $editing) { ListEditorSheet(list: $0, isNew: false) }
        .sheet(isPresented: $adding) { AddToListSheet(list: list) }
        .onChange(of: list.id) { _, _ in quick = ""; showDone = false }
    }

    private func add() {
        let text = quick.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let t = QuickAdd(text).task(fallback: text, settings: store.settings)
        store.upsert(t)
        store.setList(t.id, list.id)
        quick = ""
    }

    private func habitsSection(_ s: ListSections) -> some View {
        let due = s.habits.compactMap(\.occ)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(text: "Habits", symbol: "arrow.triangle.2.circlepath")
                Text(due.isEmpty ? "none today" : "\(due.filter(\.isResolved).count)/\(due.count) done today")
                    .font(.app(.caption)).foregroundStyle(.secondary)
            }
            Card { VStack(spacing: 0) {
                ForEach(Array(s.habits.enumerated()), id: \.element.id) { i, h in
                    if i > 0 { Divider().padding(.leading, 42) }
                    if let o = h.occ {
                        ChecklistRow(occ: o, inList: true)
                    } else {
                        ListInfoRow(task: h.task) {
                            Label(h.task.planSummary ?? "Repeats", systemImage: "repeat")
                            if let next = h.task.nextOccurrence(onOrAfter: Date().startOfDay.adding(days: 1)) {
                                Label("Next: " + next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), systemImage: "arrow.forward.circle")
                            } else {
                                Text("Not coming up again")
                            }
                            if case let n = h.task.habitStats().streak, n > 0 { Label("\(n) in a row", systemImage: "flame") }
                        }
                    }
                }
            } }
        }
    }

    private func doneSection(_ s: ListSections) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { showDone.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: showDone ? "chevron.down" : "chevron.right").font(.app(.caption)).foregroundStyle(.secondary).frame(width: 12)
                    SectionTitle(text: "Finished", count: s.done.count)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showDone {
                Card { VStack(spacing: 0) {
                    ForEach(Array(s.done.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Divider() }
                        ListInfoRow(task: t) {
                            if let d = DateKey.date(t.lastSettledKey) {
                                let day = d.formatted(.dateTime.month(.abbreviated).day())
                                if t.lastSettledMissed {
                                    Label("Not done \(day)", systemImage: "xmark.circle").foregroundStyle(.red)
                                } else {
                                    Label("Done \(day)", systemImage: "checkmark.circle").foregroundStyle(.green)
                                }
                            } else {
                                Label("All done", systemImage: "checkmark.circle").foregroundStyle(.green)
                            }
                        }
                    }
                } }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist").font(.system(size: 36)).foregroundStyle(.secondary)
            Text("This list is empty").font(.app(.title3).weight(.semibold))
            Text("Add a task in the box above, make a new habit for this list, or use Add Existing to move tasks and habits you already have into it.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }
}

/// Something in a list with nothing to check off right now (a habit not due today, a follow-up still waiting,
/// a finished task): its title, a status line and Edit.
struct ListInfoRow<Status: View>: View {
    @EnvironmentObject private var model: AppModel
    let task: PlanTask
    @ViewBuilder var status: Status

    var body: some View {
        HStack(spacing: 10) {
            // Where the check and X boxes are on a row you can check off, so the titles line up.
            Color.clear.frame(width: 47, height: 1)
            RoundedRectangle(cornerRadius: 2).fill(task.color.color.opacity(0.55)).frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).font(.app(.body).weight(.medium))
                HStack(spacing: 10) { status }
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .labelStyle(CompactLabelStyle())
            }
            Spacer()
            Button("Edit") { model.edit(task) }.controlSize(.small)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.edit(task) }
    }
}

/// Make a list, or change its name, color and notes (and delete it).
struct ListEditorSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var list: TaskList
    let isNew: Bool
    @State private var confirmDelete = false

    var body: some View {
        let n = list.taskIDs.filter { store.task($0) != nil }.count
        VStack(spacing: 0) {
            Text(isNew ? "New List" : "Edit List").font(.app(.title3).bold())
                .frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top], 18)
            Form {
                Section {
                    TextField("Name", text: $list.title, prompt: Text("e.g. AP Chemistry, Piano, Job search")).multilineTextAlignment(.leading)
                    TextField("Notes", text: $list.notes, prompt: Text("Optional, e.g. the teacher, the room or the goal"), axis: .vertical)
                        .multilineTextAlignment(.leading).lineLimit(2...4)
                } footer: {
                    Text("A list for one topic, project or class. It holds tasks and habits, which also appear on Today, the calendars and Habits as usual.")
                        .font(.app(.caption)).foregroundStyle(.secondary)
                }
                Section("Color") {
                    HStack(spacing: 10) {
                        ForEach(TaskColor.allCases) { c in
                            Circle().fill(c.color).frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(.white, lineWidth: list.color == c ? 2.5 : 0))
                                .overlay(Circle().strokeBorder(Color.primary.opacity(list.color == c ? 0.5 : 0), lineWidth: 1).padding(-2))
                                .onTapGesture { list.color = c }
                                .help(c.rawValue.capitalized)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !isNew { Button("Delete List…", role: .destructive) { confirmDelete = true } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Create List" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(list.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 460, height: 400)
        .confirmationDialog("Delete “\(list.title)”?", isPresented: $confirmDelete) {
            Button("Delete List", role: .destructive) {
                store.deleteList(list.id)
                if model.todoListID == list.id { model.todoListID = nil }
                dismiss()
            }
        } message: {
            Text(n == 1 ? "Only the list is deleted. The one task or habit in it stays on Today, the calendars and Habits."
                 : n > 0 ? "Only the list is deleted. The \(n) tasks and habits in it stay on Today, the calendars and Habits." : "Only the list is deleted. It is empty.")
        }
    }

    private func save() {
        var l = list
        l.title = l.title.trimmingCharacters(in: .whitespacesAndNewlines)
        l.notes = l.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep any tasks a sync added while this was open.
        if let cur = store.list(l.id) { l.taskIDs = cur.taskIDs }
        store.upsert(l)
        if isNew { model.todoListID = l.id }
        dismiss()
    }
}

/// Pick tasks and habits you already have to put in a list. One in another list moves.
struct AddToListSheet: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let list: TaskList
    @State private var search = ""
    @State private var picked: Set<UUID> = []

    var body: some View {
        let (habits, tasks) = candidates
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Add to \(list.title)").font(.app(.title3).bold())
                Text("Pick tasks and habits you already have. Finished tasks are not shown. One that is in another list moves to this one.")
                    .font(.app(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("Search by title or tag", text: $search).textFieldStyle(.roundedBorder)
            }
            .padding(18)
            Divider()
            if habits.isEmpty && tasks.isEmpty {
                Text(search.isEmpty ? "Every task and habit you have is already in this list." : "No matches.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !habits.isEmpty { Section("Habits") { ForEach(habits) { row($0) } } }
                    if !tasks.isEmpty { Section("Tasks") { ForEach(tasks) { row($0) } } }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(picked.isEmpty ? "Add" : "Add \(picked.count)") {
                    // Everything picked, also what the search hides now.
                    for t in store.tasks.filter({ picked.contains($0.id) }).sorted(by: { $0.title < $1.title }) { store.setList(t.id, list.id) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(picked.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 500, height: 540)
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
        Toggle(isOn: Binding(get: { picked.contains(t.id) }, set: { on in if on { picked.insert(t.id) } else { picked.remove(t.id) } })) {
            HStack(spacing: 8) {
                Circle().fill(t.color.color).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title)
                    HStack(spacing: 8) {
                        Text(t.isHabit ? (t.planSummary ?? "Habit") : (t.planSummary ?? t.startDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())))
                        if let other = store.listOf(t.id) { Label("moves from \(other.title)", systemImage: "arrow.forward") }
                    }
                    .font(.app(.caption)).foregroundStyle(.secondary).labelStyle(CompactLabelStyle())
                }
            }
        }
        .toggleStyle(.checkbox)
    }
}
