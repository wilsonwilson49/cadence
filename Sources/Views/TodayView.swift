import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var google: GoogleCalendar
    @EnvironmentObject private var engine: ReminderEngine
    @State private var quickAdd = ""

    var body: some View {
        let today = Date().startOfDay
        let items = store.checklist(on: today)
        let overdue = store.overdue()
        // Until-done items that aren't due yet sit under "Due later" and stay out of the ring (unless urgent).
        let counted = store.countedToday(overdue + items)
        let later = store.dueLater(overdue + items)
        let optional = store.optionalToday(items)
        let noDeadline = store.noDeadlineToday(overdue + items)
        let all = counted
        // Project subtasks on today's list count in the ring too (see the "On today" setting).
        let proj = store.projectToday()
        let projDone = proj.filter { $0.item?.isDone == true }.count
        let n = DayCount(all)
        let done = n.done + projDone, settled = n.settled + projDone, total = n.total + proj.count
        let events = schedule(on: today, store: store, google: google)

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(greeting).font(.app(.title3)).foregroundStyle(.secondary)
                        Text(today.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                            .font(Theme.heading(32))
                        Text(statusLine(done: done, settled: settled, total: total))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    ProgressRing(done: done, total: total, part: n.part, size: 76, lineWidth: 9, showsLeft: store.settings.ringShowsLeft)
                        .contentShape(Circle())
                        .onTapGesture { store.settings.ringShowsLeft.toggle() }
                        .contextMenu { RingModePicker() }
                }

                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor).font(.app(.title3))
                    TextField("Add a task, e.g. Essay outline tomorrow 3pm !1 #school", text: $quickAdd)
                        .textFieldStyle(.plain)
                        .font(.app(.body))
                        .onSubmit(addQuick)
                    if !quickAdd.isEmpty {
                        Button("Add", action: addQuick).controlSize(.small)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
                let parsed = QuickAdd(quickAdd)
                Text(quickAdd.isEmpty || parsed.summary.isEmpty
                     ? "Type a day (tomorrow, friday, dec 5), a time (3pm), a length (for 45m), a priority (!1 to !5, 1 the highest), how many times (x3), tags (#school), “optional” or “someday” (no deadline), and they are filled in."
                     : "\(parsed.title.isEmpty ? quickAdd : parsed.title) · \(parsed.summary)")
                    .font(.app(.caption)).foregroundStyle(.secondary).padding(.top, -14)

                if !overdue.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(text: "Overdue", symbol: "exclamationmark.circle", count: overdue.count)
                        Card { VStack(spacing: 0) { rows(overdue) } }
                    }
                }

                // Tasks that stay on until you do them get their own section, apart from what's on for today.
                let shown = counted.filter { o in !overdue.contains { $0.id == o.id } }
                let habits = shown.filter { $0.isHabit && !$0.isOngoing }
                let daily = shown.filter { !$0.isHabit && !$0.isOngoing }
                let ongoing = shown.filter(\.isOngoing)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SectionTitle(text: "Today's checklist", symbol: "checklist", count: daily.count)
                        Spacer()
                        let rest = moveRestList(overdue + counted)
                        if !rest.isEmpty {
                            Button { for o in rest { store.move(o, to: Date().startOfDay.adding(days: 1)) } } label: {
                                Label("Move what's left to tomorrow", systemImage: "arrow.right")
                            }
                            .controlSize(.small)
                            .help("Everything still open that is only on today (not habits or repeats) moves to tomorrow.")
                        }
                    }
                    Card {
                        if daily.isEmpty {
                            HStack(spacing: 10) {
                                Image(systemName: "sun.max").font(.app(.title2)).foregroundStyle(.orange)
                                VStack(alignment: .leading) {
                                    Text(ongoing.isEmpty ? "Nothing scheduled for today." : "Nothing else scheduled for today.")
                                    Text("Add a task in the box above. To give it a time or a repeat schedule, press ⌘N instead.")
                                        .font(.app(.caption)).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 6)
                        } else {
                            VStack(spacing: 0) { rows(daily) }
                        }
                    }
                }
                if !habits.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            SectionTitle(text: "Habits", symbol: "arrow.triangle.2.circlepath", count: habits.filter { !$0.isResolved }.count)
                            Spacer()
                            Button("Habit tracker") { model.screen = .habits }.controlSize(.small)
                        }
                        Card { VStack(spacing: 0) { rows(habits) } }
                    }
                }
                if !ongoing.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            SectionTitle(text: "Until done", symbol: "flame", count: ongoing.count)
                            Text("stays on your list until you check it off or mark it “didn't do it”").font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        Card { VStack(spacing: 0) { rows(ongoing) } }
                    }
                }
                if !noDeadline.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            SectionTitle(text: "No deadline", symbol: "infinity", count: noDeadline.count)
                            Text("not counted in today's progress · stays until you check it off · reminds you less often over time").font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        Card { VStack(spacing: 0) { rows(noDeadline) } }
                    }
                }
                if !optional.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            SectionTitle(text: "Optional", symbol: "circle.dashed", count: optional.filter { !$0.isResolved }.count)
                            Text("not counted in today's progress · leaves the list after its due date if it isn't done").font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        Card { VStack(spacing: 0) { rows(optional) } }
                    }
                }
                let bonus = store.bonusTasks()
                if !bonus.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            SectionTitle(text: "Bonus", symbol: "star", count: bonus.filter { !$0.isDone }.count)
                            Text("optional · not counted in today's progress · +\(Bonus.points) each in a focus session")
                                .font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        Card { VStack(spacing: 0) { rows(bonus) } }
                    }
                }
                if !later.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            SectionTitle(text: "Due later", symbol: "calendar.badge.clock", count: later.count)
                            Text("not counted in today's progress · mark one urgent to work on it today").font(.app(.caption)).foregroundStyle(.secondary)
                            Spacer()
                            ProjectTodayMenu()
                        }
                        Card { VStack(spacing: 0) {
                            ForEach(Array(later.enumerated()), id: \.element.id) { i, occ in
                                if i > 0 { Divider().padding(.leading, 42) }
                                HStack {
                                    ChecklistRow(occ: occ)
                                    if let d = occ.deadline {
                                        Text("due \(d.formatted(.dateTime.weekday(.abbreviated))) \(timeString(d))").font(.app(.caption).monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    Button { store.setUrgent(occ.task.id, true) } label: { Label("Urgent", systemImage: "exclamationmark.circle") }
                                        .controlSize(.small).help("Put it on today's list and in today's progress")
                                }
                            }
                        } }
                    }
                }
                let upcoming = store.upcomingOneOffs()
                if !upcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            SectionTitle(text: "Upcoming", symbol: "calendar.badge.clock", count: upcoming.count)
                            Text("one-off tasks in the next 30 days · not counted today").font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        Card { VStack(spacing: 0) {
                            ForEach(Array(upcoming.enumerated()), id: \.element.id) { i, occ in
                                if i > 0 { Divider().padding(.leading, 42) }
                                HStack {
                                    ChecklistRow(occ: occ, showDate: true)
                                    Text(dueRelative(DateKey.string(occ.day))).font(.app(.caption)).foregroundStyle(.secondary)
                                }
                            }
                        } }
                    }
                }
                ProjectTodaySection()
                ProjectUpcomingSection()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Checking an item off asks for a reflection of at least \(store.settings.minReflectionWords) words, which is saved under Reflections.")
                        .font(.app(.caption)).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SectionTitle(text: "Schedule", symbol: "calendar", count: events.count)
                        Button { model.newEvent() } label: { Label("New event", systemImage: "plus") }.controlSize(.small)
                    }
                    Card {
                        if events.isEmpty {
                            Text("No events today. Events appear on the calendars only, not on the checklist.").foregroundStyle(.secondary)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(events.enumerated()), id: \.element.id) { i, ev in
                                    if i > 0 { Divider().padding(.leading, 76) }
                                    EventRow(ev: ev)
                                }
                            }
                        }
                    }
                }

                remindersCard
            }
            .padding(28)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func rows(_ list: [Occurrence]) -> some View {
        ForEach(Array(list.enumerated()), id: \.element.id) { i, occ in
            if i > 0 { Divider().padding(.leading, 42) }
            ChecklistRow(occ: occ)
        }
    }

    private var remindersCard: some View {
        let s = store.settings
        return HStack(spacing: 14) {
            Image(systemName: "bell.and.waves.left.and.right").font(.app(.title2)).foregroundStyle(.indigo)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.nudgeEnabled
                     ? "Checklist reminder every \(s.nudgeIntervalMinutes) min while you're at your Mac"
                     : "Recurring checklist reminders are off")
                    .font(.app(.callout).weight(.medium))
                Text(s.nudgeEnabled
                     ? "The next one is around \(timeString(engine.nextNudge)). A check-in also appears whenever the Mac wakes or unlocks."
                     : "Turn them on in Settings.")
                    .font(.app(.caption)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Check in now") { engine.triggerCheckIn(reason: .manual) }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.indigo.opacity(0.08)))
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private func statusLine(done: Int, settled: Int, total: Int) -> String {
        if total == 0 { return "A clear day." }
        if done == total { return "Everything is checked off." }
        if settled == total { return "All settled: \(done) done, \(total - done) not done." }
        return "\(total - settled) of \(total) left to check off."
    }

    /// Today's open tasks that are only on today (and older one-offs).
    private func moveRestList(_ items: [Occurrence]) -> [Occurrence] {
        var seen = Set<UUID>()
        return items.filter { !$0.isResolved && !$0.isEvent && $0.task.canMove && seen.insert($0.task.id).inserted }
    }

    private func addQuick() {
        let text = quickAdd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        store.upsert(QuickAdd(text).task(fallback: text, settings: store.settings))
        quickAdd = ""
    }
}
