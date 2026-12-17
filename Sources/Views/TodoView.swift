import SwiftUI

struct TodoView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case checklist = "Upcoming checklist", tasks = "All tasks", events = "Events"
        var id: String { rawValue }
    }
    enum Range: Int, CaseIterable, Identifiable {
        case week = 7, twoWeeks = 14, month = 31
        var id: Int { rawValue }
        var label: String { self == .week ? "7 days" : self == .twoWeeks ? "14 days" : "31 days" }
    }

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var google: GoogleCalendar
    @State private var mode: Mode = .checklist
    @State private var range: Range = .week
    @State private var showCompleted = true
    @State private var search = ""

    var body: some View {
        if let l = store.list(model.todoListID), l.archived != true {
            ListPage(list: l)
        } else {
            everything
        }
    }

    private var everything: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "To-Do List", subtitle: "Every task, in one list. Tasks that repeat are habits, and they are listed on the Habits page.") {
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            ListBar().padding(.bottom, 10)
            HStack(spacing: 12) {
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                if mode == .checklist {
                    Picker("Show next", selection: $range) {
                        ForEach(Range.allCases) { Text($0.label).tag($0) }
                    }
                    .frame(width: 170)
                    Toggle("Show completed", isOn: $showCompleted)
                }
                Spacer()
                Button { model.newTask() } label: { Label("New Task", systemImage: "plus") }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 10)
            let tags = store.allTags
            if !tags.isEmpty && mode != .events {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Image(systemName: "number").foregroundStyle(.secondary)
                        ForEach(tags, id: \.self) { g in
                            Button("#\(g)") { model.todoTag = model.todoTag == g ? "" : g }
                                .buttonStyle(.bordered).controlSize(.small).tint(model.todoTag == g ? .accentColor : nil)
                        }
                        if !model.todoTag.isEmpty { Button("Show all") { model.todoTag = "" }.buttonStyle(.link).controlSize(.small) }
                    }
                    .padding(.horizontal, 22)
                }
                .padding(.bottom, 8)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch mode {
                    case .checklist: checklist
                    case .tasks: taskList
                    case .events: eventList
                    }
                }
                .padding(22)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func matches(_ title: String) -> Bool {
        search.isEmpty || title.localizedCaseInsensitiveContains(search)
    }
    /// The search in its title or tags, and the picked tag if there is one.
    private func matches(_ t: PlanTask) -> Bool {
        let q = search.hasPrefix("#") ? String(search.dropFirst()) : search
        return (q.isEmpty || t.title.localizedCaseInsensitiveContains(q) || t.tagList.contains { $0.localizedCaseInsensitiveContains(q) })
            && (model.todoTag.isEmpty || t.tagList.contains(model.todoTag))
    }

    // MARK: Checklist by day

    @ViewBuilder private var checklist: some View {
        let overdue = store.overdue().filter { matches($0.task) }
        if !overdue.isEmpty {
            group(title: "Overdue", symbol: "exclamationmark.circle", items: overdue, showDate: true)
        }
        let today = Date().startOfDay
        let days = (0..<range.rawValue).map { today.adding(days: $0) }
        // Until-done tasks are listed once (in their own group), not again on every day they carry over to;
        // a repeating one still shows on the day its next one starts.
        let ongoing = store.checklist(on: today).filter { !$0.isHabit && $0.isOngoing && matches($0.task) && (showCompleted || !$0.isResolved) }
        if !ongoing.isEmpty {
            group(title: "Until done", symbol: "flame", items: ongoing, showDate: false)
        }
        // Bonus tasks aren't on any day, so they get their own group (as on the web).
        let bonus = store.bonusTasks().filter { matches($0.task) && (showCompleted || !$0.isDone) }
        if !bonus.isEmpty {
            group(title: "Bonus (optional)", symbol: "star", items: bonus, showDate: false)
        }
        let groups = days.map { day in
            (day, store.checklist(on: day).filter { o in
                !o.isHabit && matches(o.task) && (showCompleted || !o.isResolved)
                    && (!o.isUntilDone || (o.task.isDayTask && !o.isOngoing) || (!day.isToday && o.task.repStart(on: day).map { $0.isSameDay(day) } == true))
            })
        }.filter { !$0.1.isEmpty }
        if groups.isEmpty && overdue.isEmpty && ongoing.isEmpty && bonus.isEmpty {
            emptyState
        }
        ForEach(groups, id: \.0) { day, items in
            group(title: dayTitle(day), symbol: day.isToday ? "sun.max" : "calendar", items: items, showDate: false)
        }
    }

    private func group(title: String, symbol: String, items: [Occurrence], showDate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(text: title, symbol: symbol)
                Text("\(DayCount(items).done)/\(DayCount(items).total) done").font(.app(.caption)).foregroundStyle(.secondary)
            }
            Card {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, occ in
                        if i > 0 { Divider().padding(.leading, 42) }
                        ChecklistRow(occ: occ, showDate: showDate)
                    }
                }
            }
        }
    }

    private func dayTitle(_ day: Date) -> String {
        if day.isToday { return "Today" }
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    // MARK: Task definitions

    @ViewBuilder private var taskList: some View {
        let tasks = store.tasks.filter { $0.archived != true && !$0.isEvent && !$0.isHabit && matches($0) }
        let untilDone = tasks.filter { $0.isUntilDone && !$0.isDayTask }.sorted { $0.startDate > $1.startDate }
        let repeating = tasks.filter { !$0.isUntilDone && !$0.isBonus && $0.recurrence.isRepeating }.sorted { $0.title < $1.title }
        let oneOff = tasks.filter { (!$0.isUntilDone || $0.isDayTask) && !$0.recurrence.isRepeating && !$0.isBonus }.sorted { $0.startDate > $1.startDate }
        let bonus = tasks.filter(\.isBonus).sorted { ($0.bonusFinished ? 1 : 0, $1.createdAt) < ($1.bonusFinished ? 1 : 0, $0.createdAt) }
        if tasks.isEmpty { emptyState }
        if !untilDone.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(text: "Kept on your list until done", symbol: "flame", count: untilDone.count)
                Card { VStack(spacing: 0) { taskRows(untilDone) } }
            }
        }
        if !repeating.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(text: "Recurring", symbol: "repeat", count: repeating.count)
                Card { VStack(spacing: 0) { taskRows(repeating) } }
            }
        }
        if !oneOff.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(text: "One-time", symbol: "1.circle", count: oneOff.count)
                Card { VStack(spacing: 0) { taskRows(oneOff) } }
            }
        }
        if !bonus.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(text: "Bonus", symbol: "star", count: bonus.count)
                Card { VStack(spacing: 0) { taskRows(bonus) } }
            }
        }
    }

    @ViewBuilder private var eventList: some View {
        let today = Date().startOfDay
        let groups = (0..<range.rawValue).map { today.adding(days: $0) }
            .map { ($0, schedule(on: $0, store: store, google: google).filter { matches($0.title) }) }
            .filter { !$0.1.isEmpty }
        if groups.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "calendar").font(.system(size: 36)).foregroundStyle(.secondary)
                Text(search.isEmpty ? "No upcoming events" : "No matches").font(.app(.title3).weight(.semibold))
                if search.isEmpty {
                    Text("Create one with New Event, or connect Google Calendar or Calendly in Settings.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 50)
        }
        ForEach(groups, id: \.0) { day, list in
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(text: dayTitle(day), symbol: day.isToday ? "sun.max" : "calendar", count: list.count)
                Card { VStack(spacing: 0) { ForEach(list) { EventRow(ev: $0) } } }
            }
        }
    }

    @ViewBuilder private func taskRows(_ tasks: [PlanTask]) -> some View {
        ForEach(Array(tasks.enumerated()), id: \.element.id) { i, t in
            if i > 0 { Divider() }
            TaskDefinitionRow(task: t)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist").font(.system(size: 36)).foregroundStyle(.secondary)
            Text(search.isEmpty ? "No tasks yet" : "No matches").font(.app(.title3).weight(.semibold))
            if search.isEmpty {
                Text("Create a task with ⌘N. Tasks can repeat daily, on certain weekdays, monthly or yearly.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }
}

private struct TaskDefinitionRow: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    let task: PlanTask
    @State private var confirmDelete = false

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(task.color.color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title).font(.app(.body).weight(.medium))
                HStack(spacing: 10) {
                    if task.isBonus {
                        Label(task.bonusFinished ? "Bonus · all done" : "Bonus · \(task.bonusSummary)", systemImage: "star")
                            .foregroundStyle(task.bonusFinished ? Color.green : .secondary)
                        if let r = task.bonusRepeatSummary { Label(r, systemImage: "repeat") }
                        if !task.bonusFinished, task.bonusRound(on: Date()) == nil || task.bonusUsedUp, let next = task.bonusNextRound(after: Date()) {
                            Label("Next: \(next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))", systemImage: "arrow.forward.circle")
                        }
                    } else {
                    Label(task.planSummary ?? "Once", systemImage: "repeat")
                    Label(task.timeMinutes.map { timeString(minutes: $0) } ?? "Any time", systemImage: "clock")
                    if task.isOptional { Label("Optional", systemImage: "circle.dashed") }
                    }
                    if task.isBonus {
                    } else if task.isCycle {
                        let st = task.cycleStatus()
                        if st.finished {
                            Label("All \(st.times) done", systemImage: "checkmark.circle").foregroundStyle(.green)
                        } else if let next = st.nextStart {
                            Label("Back \(next.formatted(.dateTime.month(.abbreviated).day())) · round \(st.round) of \(st.times)", systemImage: "clock")
                        } else {
                            Label("Round \(st.round) of \(st.times)", systemImage: "flame")
                        }
                    } else if task.isUntilDone {
                        if let f = task.finish(), let d = DateKey.date(f.key) {
                            Label("\(f.missed ? "Not done" : "Done") \(d.formatted(.dateTime.month(.abbreviated).day()))",
                                  systemImage: f.missed ? "xmark.circle" : "checkmark.circle")
                                .foregroundStyle(f.missed ? Color.red : Color.green)
                        } else if task.optionalLapsed(on: Date()) {
                            Label("Not done, no longer listed", systemImage: "circle.dashed")
                        } else if task.isPastDue {
                            Label("Past due", systemImage: "exclamationmark.circle").foregroundStyle(.red)
                        } else if task.isDayTask, task.startDate.startOfDay > Date().startOfDay {
                            Label("Next: " + task.startDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), systemImage: "arrow.forward.circle")
                        } else {
                            Label("Not done yet", systemImage: "flame")
                        }
                    } else if let next = task.nextOccurrence() {
                        Label("Next: " + next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                              systemImage: "arrow.forward.circle")
                    } else if !task.recurrence.isRepeating && !task.hasHistory && task.startDate.startOfDay < Date().startOfDay {
                        Label("Overdue", systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    } else if !task.completions.isEmpty {
                        Label("Done", systemImage: "checkmark.circle").foregroundStyle(.green)
                    }
                    if task.googleEventID != nil {
                        Label("On Google Calendar", systemImage: "calendar")
                    }
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .labelStyle(CompactLabelStyle())
            }
            Spacer()
            HStack(spacing: 4) {
                ForEach(task.channels.sorted { $0.rawValue < $1.rawValue }) { ch in
                    Image(systemName: ch.symbol).font(.app(.caption)).foregroundStyle(.secondary).help(ch.label)
                }
            }
            if task.recurrence.isRepeating && !task.isUntilDone {
                Text("\(task.completions.count) done").font(.app(.caption)).foregroundStyle(.secondary).monospacedDigit()
            }
            Button("Edit") { model.edit(task) }.controlSize(.small)
            Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                .controlSize(.small)
                .buttonStyle(.borderless)
                .help("Delete task")
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.edit(task) }
        .confirmationDialog("Delete “\(task.title)”?", isPresented: $confirmDelete) {
            Button("Delete task", role: .destructive) { store.delete(taskID: task.id) }
        } message: {
            Text("This removes the task and all its repeats. Reflections you've written stay in the Reflections tab.")
        }
    }
}
