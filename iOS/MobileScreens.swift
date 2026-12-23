import SwiftUI

struct MobileRoot: View {
    @EnvironmentObject private var model: MobileModel
    @EnvironmentObject private var store: Store

    var body: some View {
        TabView(selection: $model.tab) {
            TodayScreen().tabItem { Label("Today", systemImage: "sun.max") }.tag(0)
                .badge(store.remainingToday)
            HabitsScreen().tabItem { Label("Habits", systemImage: "arrow.triangle.2.circlepath") }.tag(1)
            WeekScreen().tabItem { Label("Week", systemImage: "calendar") }.tag(2)
            FocusScreen().tabItem { Label("Focus", systemImage: "scope") }.tag(3)
            MoreScreen().tabItem { Label("More", systemImage: "ellipsis.circle") }.tag(4)
        }
        .sheet(item: $model.reflecting) { ReflectionSheet(target: $0) }
        .sheet(item: $model.editing, onDismiss: { model.editingListID = nil }) { t in
            EditorSheet(task: t, isNew: store.task(t.id) == nil, listID: store.listOf(t.id)?.id ?? model.editingListID)
        }
        .fullScreenCover(isPresented: $model.onboarding) {
            OnboardingView(retake: model.onboardingRetake, page: model.onboardingPage).environmentObject(store)
        }
        .onAppear { model.start(); model.checkOnboarding() }
        .onReceive(model.sync.$lastSynced) { _ in model.checkOnboarding() }
    }
}

/// "+" menu used on several screens.
struct NewMenu: View {
    @EnvironmentObject private var model: MobileModel
    var day = Date()
    var body: some View {
        Menu {
            Button { model.newTask(on: day) } label: { Label("New Task", systemImage: "checklist") }
            Button { model.newHabit() } label: { Label("New Habit", systemImage: "arrow.triangle.2.circlepath") }
            Button { model.newEvent(on: day) } label: { Label("New Event", systemImage: "calendar.badge.plus") }
        } label: { Image(systemName: "plus.circle.fill").font(.app(.title3)) }
    }
}

// MARK: - Today

struct TodayScreen: View {
    @EnvironmentObject private var model: MobileModel
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var sync: SyncService
    @State private var quick = ""

    var body: some View {
        // Until-done items that aren't due yet go under "Due later" and stay out of the ring (unless urgent).
        let later = store.dueLater(store.overdue() + store.checklist(on: Date()))
        let items = store.countedToday(store.checklist(on: Date()))
        let overdue = store.overdue()
        let all = overdue + items
        // Project subtasks on today's list count in the ring too.
        let proj = store.projectToday()
        let tasks = items.filter { !$0.isHabit && !$0.isOngoing }
        let habits = items.filter { $0.isHabit && !$0.isOngoing }
        let ongoing = items.filter(\.isOngoing)
        let events = store.events(on: Date())
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(greeting).foregroundStyle(.secondary)
                            Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.app(.title2).bold())
                            Text(status(all, proj)).font(.app(.callout)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Ring(done: DayCount(all).done + proj.filter { $0.item?.isDone == true }.count, total: DayCount(all).total + proj.count, part: DayCount(all).part,
                             showsLeft: store.settings.ringShowsLeft)
                            .onTapGesture { store.settings.ringShowsLeft.toggle() }
                    }
                    .padding(.vertical, 4)
                    HStack {
                        Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor)
                        TextField("Add a task, e.g. Essay tomorrow 3pm #school", text: $quick).submitLabel(.done).onSubmit(addQuick)
                    }
                }
                if !sync.isSignedIn && !LaunchOptions.has("-demo") {
                    Section {
                        NavigationLink { AccountScreen() } label: {
                            Label("Sign in to sync with your Mac and the web", systemImage: "icloud.and.arrow.up").foregroundStyle(.orange)
                        }
                    }
                }
                if !overdue.isEmpty { Section("Overdue") { ForEach(overdue) { MobileRow(occ: $0) } } }
                Section {
                    if tasks.isEmpty { Text(ongoing.isEmpty && habits.isEmpty ? "Nothing scheduled for today." : "No other tasks today.").foregroundStyle(.secondary) }
                    ForEach(tasks) { MobileRow(occ: $0) }
                } header: { Text("Today's checklist") }
                if !habits.isEmpty {
                    Section { ForEach(habits) { MobileRow(occ: $0) } } header: {
                        Text("Habits · \(habits.filter { !$0.isResolved }.count) left")
                    }
                }
                if !ongoing.isEmpty {
                    Section { ForEach(ongoing) { MobileRow(occ: $0) } } header: { Text("Until done") } footer: {
                        Text("These stay on your list until you check them off or mark them “didn't do it”.")
                    }
                }
                let noDeadline = store.noDeadlineToday(store.overdue() + store.checklist(on: Date()))
                if !noDeadline.isEmpty {
                    Section { ForEach(noDeadline) { MobileRow(occ: $0) } } header: { Text("No deadline") } footer: {
                        Text("Not counted in today's progress. Each one stays until you check it off, and its reminders come less often over time: every day at first, about once a week after a month.")
                    }
                }
                let optional = store.optionalToday(store.checklist(on: Date()))
                if !optional.isEmpty {
                    Section { ForEach(optional) { MobileRow(occ: $0) } } header: { Text("Optional") } footer: {
                        Text("Not counted in today's progress. If one is not done by its due date, it leaves the list and nothing is marked as missed.")
                    }
                }
                let bonus = store.bonusTasks()
                if !bonus.isEmpty {
                    Section { ForEach(bonus) { MobileRow(occ: $0) } } header: { Text("Bonus") } footer: {
                        Text("Optional tasks, not counted in today's progress. Each one finished during a focus session gives +\(Bonus.points) points.")
                    }
                }
                if !later.isEmpty {
                    Section {
                        ForEach(later) { o in
                            MobileRow(occ: o)
                                .overlay(alignment: .topTrailing) {
                                    if let d = o.deadline {
                                        Text("due \(d.formatted(.dateTime.weekday(.abbreviated))) \(timeString(d))").font(.app(.caption2).monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                }
                        }
                    } header: { Text("Due later") } footer: {
                        Text("Not counted in today's progress. Swipe left on one and tap Urgent to put it on today's list.")
                    }
                }
                let upcoming = store.upcomingOneOffs()
                if !upcoming.isEmpty {
                    Section {
                        ForEach(upcoming) { MobileRow(occ: $0, showDate: true) }
                    } header: { Text("Upcoming") } footer: { Text("One-off tasks in the next 30 days. Not counted today.") }
                }
                MobileProjectSections()
                Section("Schedule") {
                    if events.isEmpty { Text("No events today.").foregroundStyle(.secondary) }
                    ForEach(events) { MobileEventRow(occ: $0) }
                }
                Section {
                    Text("Checking an item off asks for a reflection of at least \(store.settings.minReflectionWords) words.")
                        .font(.app(.footnote)).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Today")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { NewMenu() } }
            .refreshable { sync.sync(manual: true) }
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h >= 5 && h < 12 ? "Good morning" : h >= 12 && h < 17 ? "Good afternoon" : "Good evening"
    }
    private func status(_ all: [Occurrence], _ proj: [ProjectDeadline]) -> String {
        let n = DayCount(all), total = n.total + proj.count
        if total == 0 { return "A clear day." }
        let pd = proj.filter { $0.item?.isDone == true }.count
        let done = n.done + pd, settled = n.settled + pd
        if done == total { return "Everything is checked off." }
        if settled == total { return "All settled: \(done) done, \(total - done) not done." }
        return "\(total - settled) of \(total) left to check off."
    }
    private func addQuick() {
        let t = quick.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.upsert(QuickAdd(t).task(fallback: t, settings: store.settings))
        quick = ""
    }
}

// MARK: - Habits

struct HabitsScreen: View {
    @EnvironmentObject private var model: MobileModel
    @EnvironmentObject private var store: Store
    @AppStorage("habitTrackerDays") private var range = 7
    /// Also show habits that haven't come up in over a month (PlanTask.isDormantHabit).
    @State private var showQuiet = false

    var body: some View {
        let all = store.tasks.filter { $0.isHabit && $0.archived != true }.sorted { $0.title < $1.title }
        let quiet = Set(all.filter { $0.isDormantHabit() }.map(\.id))
        let habits = showQuiet ? all : all.filter { !quiet.contains($0.id) }
        let stats = Dictionary(uniqueKeysWithValues: habits.map { ($0.id, $0.habitStats()) })
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if all.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.2.circlepath.circle").font(.system(size: 40)).foregroundStyle(.secondary)
                            Text("No habits yet").font(.app(.title3).weight(.semibold))
                            Text("Add one thing you want to do every day, together with a 2-minute version of it.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("New Habit") { model.newHabit() }.buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        if !habits.isEmpty { tracker(habits, stats) }
                        if !quiet.isEmpty { quietNote(quiet.count) }
                        ForEach(habits) { t in card(t, stats[t.id] ?? t.habitStats()) }
                    }
                }
                .padding()
            }
            .navigationTitle("Habits")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { model.newHabit() } label: { Image(systemName: "plus.circle.fill").font(.app(.title3)) } } }
        }
    }

    private func quietNote(_ n: Int) -> some View {
        let habits = n == 1 ? "1 habit" : "\(n) habits"
        return VStack(alignment: .leading, spacing: 4) {
            Text(showQuiet ? "Including \(habits) that haven't come up in over a month."
                           : "\(habits) that haven't come up in over a month \(n == 1 ? "is" : "are") hidden.")
                .foregroundStyle(.secondary)
            Button(showQuiet ? "Hide them" : "Show them") { showQuiet.toggle() }
        }
        .font(.app(.footnote))
    }

    /// The tracker grid: a row per habit, a column per day (newest on the right).
    private func tracker(_ habits: [PlanTask], _ stats: [UUID: PlanTask.HabitStats]) -> some View {
        let days = (stats[habits[0].id]?.grid.suffix(range) ?? []).map(\.day)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Tracker").font(.app(.headline))
                Spacer()
                Picker("", selection: $range) { Text("Week").tag(7); Text("2 wks").tag(14); Text("Month").tag(30) }
                    .pickerStyle(.segmented).frame(width: 190)
            }
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Color.clear.frame(width: 96, height: 30)
                    ForEach(habits) { t in
                        Text(t.title).font(.app(.caption)).lineLimit(1).frame(width: 96, height: 24, alignment: .leading)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            ForEach(days, id: \.self) { d in
                                VStack(spacing: 0) {
                                    Text(Calendar.current.veryShortWeekdaySymbols[Calendar.current.component(.weekday, from: d) - 1]).font(.system(size: 9)).foregroundStyle(.secondary)
                                    Text(d.formatted(.dateTime.day())).font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(d.isToday ? .white : .primary)
                                        .frame(width: 20, height: 16).background(Capsule().fill(d.isToday ? Theme.solid : .clear))
                                }
                                .frame(width: 24, height: 30)
                            }
                        }
                        ForEach(habits) { t in
                            HStack(spacing: 4) {
                                ForEach(Array((stats[t.id]?.grid.suffix(range) ?? []).enumerated()), id: \.offset) { _, c in
                                    cell(t, c.day, c.state)
                                }
                            }
                        }
                    }
                }
                .defaultScrollAnchor(.trailing)
                VStack(spacing: 4) {
                    Image(systemName: "flame").font(.app(.caption)).foregroundStyle(.secondary).frame(height: 30)
                    ForEach(habits) { t in
                        Text("\(stats[t.id]?.streak ?? 0)").font(.app(.caption).bold()).foregroundStyle(.orange).frame(height: 24)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
    }

    @ViewBuilder private func cell(_ t: PlanTask, _ day: Date, _ state: PlanTask.DayState) -> some View {
        let c = t.color.color
        RoundedRectangle(cornerRadius: 5)
            .fill(state == .done ? c : state == .missed ? Color.red.opacity(0.75) : state == .off ? Color.primary.opacity(0.04)
                  : state == .open || state == .lapsed ? Color.clear : Color.primary.opacity(0.08))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(state == .open ? c : state == .lapsed ? Color.red.opacity(0.45) : .clear, lineWidth: state == .open ? 2 : 1.5))
            .overlay {
                if state == .done { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
                if state == .missed { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white) }
            }
            .frame(width: 24, height: 24)
            .onTapGesture { if state == .open || state == .lapsed { model.reflect(Occurrence(task: t, day: day)) } }
    }

    private func card(_ t: PlanTask, _ st: PlanTask.HabitStats) -> some View {
        let today = Date().startOfDay
        let occ = t.occurs(on: today) ? Occurrence(task: t, day: today) : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 2).fill(t.color.color).frame(width: 4, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.app(.headline))
                    Text("\(t.planSummary ?? "Every day") · \((t.habit ?? HabitInfo()).styleLabel)").font(.app(.caption)).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(spacing: 0) {
                    Image(systemName: "flame.fill").foregroundStyle(.orange).font(.app(.caption))
                    Text("\(st.streak)").font(.app(.title3).bold())
                    Text("best \(st.best)").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            if let s = t.habitSentence { Text(s).font(.app(.callout)).italic().foregroundStyle(.secondary) }
            HStack(spacing: 12) {
                Text(st.rate.map { "\($0)% kept" } ?? "New")
                Text("\(st.votes) vote\(st.votes == 1 ? "" : "s")")
                if let two = t.habit?.twoMinute { Label(two, systemImage: "timer").lineLimit(1) }
            }
            .font(.app(.caption)).foregroundStyle(.secondary)
            if st.missTwice {
                Label("This was missed last time. To avoid missing it twice in a row, even the 2-minute version counts.", systemImage: "exclamationmark.circle")
                    .font(.app(.caption)).foregroundStyle(.orange)
            }
            HStack {
                if let occ, !occ.isResolved {
                    Button { model.reflect(occ) } label: { Label("Done today…", systemImage: "checkmark") }.buttonStyle(.borderedProminent)
                    Button { model.reflect(occ, missed: true) } label: { Label("Didn't do it…", systemImage: "xmark") }.buttonStyle(.bordered)
                } else if occ?.isDone == true {
                    Label("Done today", systemImage: "checkmark").font(.app(.callout)).foregroundStyle(.green)
                } else if occ?.isMissed == true {
                    Label("Not done today", systemImage: "xmark").font(.app(.callout)).foregroundStyle(.red)
                }
                Spacer()
                Button("Edit") { model.editing = t }.font(.app(.callout))
            }
            .controlSize(.small)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
    }
}

// MARK: - Week

struct WeekScreen: View {
    @EnvironmentObject private var model: MobileModel
    @EnvironmentObject private var store: Store
    @State private var start = Date().startOfWeek

    var body: some View {
        NavigationStack {
            List {
                ForEach(0..<7, id: \.self) { i in
                    let day = start.adding(days: i)
                    let occs = store.occurrences(on: day)
                    Section {
                        if occs.isEmpty { Text("Nothing planned").foregroundStyle(.secondary).font(.app(.callout)) }
                        ForEach(occs.filter { !$0.isEvent }) { MobileRow(occ: $0, inDayList: true) }
                        ForEach(occs.filter(\.isEvent)) { MobileEventRow(occ: $0) }
                    } header: {
                        HStack {
                            Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).foregroundStyle(day.isToday ? Theme.accent : .secondary)
                            if day.isToday { Text("Today").font(.app(.caption2).bold()).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Theme.solid)) }
                        }
                    }
                }
            }
            .navigationTitle(weekTitle)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { start = start.adding(days: -7) } label: { Image(systemName: "chevron.left") }
                    Button("Today") { start = Date().startOfWeek }
                    Button { start = start.adding(days: 7) } label: { Image(systemName: "chevron.right") }
                }
                ToolbarItem(placement: .topBarTrailing) { NewMenu(day: start) }
            }
        }
    }

    private var weekTitle: String {
        let end = start.adding(days: 6)
        return "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

// MARK: - Focus

struct FocusScreen: View {
    @EnvironmentObject private var model: MobileModel
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var focus: MobileFocus
    @State private var minutes = 25
    @State private var picks: Set<String>?
    @State private var minutesText = "25"
    @FocusState private var typingMinutes: Bool

    var body: some View {
        let sessions = store.sortedFocusSessions
        let points = FocusGame.totalPoints(sessions)
        let lv = Focus.level(points: points), st = FocusGame.streak(sessions)
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Text("\(lv.level)").font(.app(.title).weight(.heavy)).foregroundStyle(.white).frame(width: 50, height: 50)
                            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.solid))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Level \(lv.level) · \(points) points").font(.app(.headline))
                            ProgressView(value: Double(lv.into), total: Double(lv.span)).tint(Theme.accent)
                            Text("\(st.current) day\(st.current == 1 ? "" : "s") in a row\(st.rest > 0 ? " · \(st.rest) rest day\(st.rest == 1 ? "" : "s") kept" : "") · \(lv.span - lv.into) to level \(lv.level + 1)").font(.app(.caption)).foregroundStyle(.secondary)
                        }
                    }
                }
                if focus.running { running } else { setup }
                if !sessions.isEmpty {
                    Section("Recent sessions") {
                        ForEach(sessions.prefix(8)) { s in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(s.isQuick ? "\(s.quickTitle) for \(s.actualMinutes) min" : s.isWork ? "\(s.title ?? "Work") for \(s.actualMinutes) min" : "\(s.finished) of \(s.picked) done in \(s.actualMinutes) min")\(s.bonusCount > 0 ? " · \(s.bonusCount) bonus" : "")")
                                    Text("\(s.startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())) · \(s.focusPercent)% focused · \(s.device == "ios" ? "iPhone" : s.device == "mac" ? "Mac" : "Web")")
                                        .font(.app(.caption)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("+\(s.points)").bold().foregroundStyle(.green)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Focus")
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { typingMinutes = false } } }
            .onAppear { minutes = store.settings.focusMinutes; minutesText = String(minutes) }
        }
    }

    @ViewBuilder private var running: some View {
        let occs = focus.picked.compactMap(model.occurrence)
        let frac = Double(focus.secondsLeft) / Double(max(1, focus.minutes * 60))
        Section {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 14)
                Circle().trim(from: 0, to: frac).stroke(focus.secondsLeft < 300 ? Color.orange : Theme.accent, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90)).animation(.linear(duration: 1), value: frac)
                VStack {
                    Text(focus.clock).font(.system(size: 48, weight: .bold).monospacedDigit()).foregroundStyle(focus.isPaused ? Color.secondary : .primary)
                    if focus.isPaused { Label("Paused", systemImage: "pause.fill").font(.app(.callout).weight(.semibold)).foregroundStyle(.orange) }
                    Text("\(focus.finished.count) of \(occs.count) done").foregroundStyle(.secondary)
                }
            }
            .frame(height: 240).padding(.vertical, 8)
            .listRowBackground(Color.clear)
        }
        Section {
            ForEach(occs) { o in
                let on = focus.finished.contains(o.id)
                Button { focus.toggleFinished(o.id) } label: {
                    HStack {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? o.task.color.color : .secondary).font(.app(.title3))
                        Text(o.task.title).strikethrough(on).foregroundStyle(on ? .secondary : .primary)
                        Spacer()
                        Text(o.isHabit ? "Habit" : "Task").font(.app(.caption)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } footer: { Text("Tick each task as you finish it. The reflections are written after the time is up.") }
        Section {
            Toggle("Off-computer work", isOn: $focus.offComputer)
        } footer: {
            Text(focus.offComputer ? "You can lock the iPhone or leave Ostinary, and that time is not counted as away."
                 : "Time outside Ostinary is counted as away. Turn this on when you work on paper or at something else away from the screen.")
        }
        let bonus = store.bonusTasks().filter { !$0.isDone || focus.bonusDone($0.task.id) > 0 }
        if !bonus.isEmpty {
            Section {
                ForEach(bonus) { o in
                    let n = focus.bonusDone(o.task.id), can = focus.canTickBonus(o.task)
                    HStack {
                        Button { focus.tickBonus(o.task) } label: {
                            HStack {
                                Image(systemName: n > 0 ? "star.fill" : "star").foregroundStyle(n > 0 ? Color.yellow : .secondary).font(.app(.title3))
                                Text(o.task.title).foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain).disabled(!can)
                        Spacer()
                        if n > 0 { Text("×\(n) +\(n * Bonus.points)").monospacedDigit().foregroundStyle(.yellow) }
                        if focus.bonusTicks.contains(o.task.id) {
                            Button { focus.untickBonus(o.task.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                    }
                }
            } header: { Text("Bonus · +\(Bonus.points) each") } footer: { Text("Optional. Tap one each time you do it.") }
        }
        Section {
            Button { focus.togglePause() } label: {
                Label(focus.isPaused ? "Resume" : "Pause", systemImage: focus.isPaused ? "play.fill" : "pause.fill")
            }
            Button { focus.addFiveMinutes() } label: { Label("Add 5 minutes", systemImage: "plus") }
            Button("End now", role: .destructive) { focus.end() }
        } footer: { Text("Pauses lower your focus score, half as much as time away.") }
    }

    @ViewBuilder private var setup: some View {
        let open = store.todayChecklist().filter { !$0.isResolved }
        let selected = picks ?? Set(open.map(\.id))
        if let r0 = focus.result {
            let r = store.focusSessions.first { $0.id == r0.id } ?? r0
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Session over: \(r.finished) of \(r.picked) done").font(.app(.headline))
                    Text("\(r.focusPercent)% focused · +\(r.points) points\(r.bonusCount > 0 ? " · \(r.bonusCount) bonus" : "")").foregroundStyle(.secondary)
                }
                Button("Dismiss") { focus.result = nil }
            }
        }
        let waiting = store.focusPending
        if !waiting.isEmpty {
            Section {
                ForEach(waiting) { o in
                    HStack { Text(o.task.title); Spacer(); Button("Reflect & check off") { model.reflect(o) }.buttonStyle(.borderedProminent).controlSize(.small) }
                        .swipeActions { Button("Didn't finish", role: .destructive) { store.focusMove(o.id, to: .dropped) } }
                }
            } header: { Text("Waiting for a reflection") } footer: {
                Text("These were ticked in a focus session. Each one gives its points when you check it off. Swipe one if you didn't finish it.")
            }
        }
        if store.settings.driveOn(.scarcity) {
            let q = FocusGame.quests(on: DateKey.string(Date()), store.focusSessions)
            Section {
                ForEach(q.quests) { x in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { if x.done { Image(systemName: "checkmark").foregroundStyle(.green) }; Text(x.title); Spacer(); Text("+\(x.points)").bold().foregroundStyle(x.done ? .green : .secondary) }
                        ProgressView(value: Double(x.value), total: Double(x.target)).tint(x.done ? .green : Theme.accent)
                    }
                }
            } header: { Text("Today's quests · \(q.done) of 3") } footer: { Text("They are gone at midnight. All three give +\(FocusGame.questAll).") }
        }
        if store.settings.driveOn(.meaning) || store.settings.driveOn(.creativity) {
            Section {
                if store.settings.driveOn(.meaning), !store.settings.focusGoals.isEmpty {
                    Picker("This session is for", selection: Binding(get: { store.settings.focusGoal }, set: { store.settings.focusGoal = $0 })) {
                        Text("No goal").tag("")
                        ForEach(store.settings.focusGoals) { Text($0.title).tag($0.id) }
                    }
                }
                if store.settings.driveOn(.creativity) {
                    Picker("Challenge", selection: $focus.nextChallenge) {
                        Text("None").tag(FocusChallenge?.none)
                        ForEach(FocusChallenge.allCases.filter { !$0.workOnly }) { Text("\($0.title) +\($0.points)").tag(FocusChallenge?.some($0)) }
                    }
                }
            } footer: { if let c = focus.nextChallenge { Text(c.detail) } }
        }
        Section {
            let lengths = store.settings.focusLengths
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(lengths, id: \.self) { m in
                        Button(Focus.label(m)) { minutes = m }.buttonStyle(.bordered).tint(minutes == m ? Theme.accent : .gray)
                            .contextMenu {
                                Button("Remove \(Focus.label(m))", systemImage: "trash", role: .destructive) {
                                    store.settings.focusLengths.removeAll { $0 == m }
                                }
                            }
                    }
                }
            }
            HStack {
                Text("Custom")
                Spacer()
                TextField("Minutes", text: $minutesText)
                    .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 60)
                    .focused($typingMinutes)
                    .onChange(of: minutesText) { _, t in if let v = Int(t.filter(\.isNumber)), v > 0 { minutes = Focus.clamp(v) } }
                    .onChange(of: minutes) { _, m in if Int(minutesText) != m { minutesText = String(m) } }
                    .onChange(of: typingMinutes) { _, on in if !on { minutesText = String(minutes) } }
                Text("min").foregroundStyle(.secondary)
                Stepper("Minutes", value: $minutes, in: 1...Focus.maxMinutes, step: 5).labelsHidden()
            }
            if !lengths.contains(minutes) {
                Button { store.settings.focusLengths = Focus.normalized(lengths + [minutes]); typingMinutes = false } label: {
                    Label("Save \(Focus.label(minutes)) as a button", systemImage: "plus")
                }
                .disabled(lengths.count >= 8)
            }
        } header: { Text("How long?") } footer: {
            Text("Type a length of up to \(Focus.maxMinutes / 60) hours. Touching and holding a button removes it.")
        }
        Section("What will you get through?") {
            if open.isEmpty { Text("Nothing open on today's list.").foregroundStyle(.secondary) }
            ForEach(open) { o in
                Button {
                    var s = selected
                    if s.contains(o.id) { s.remove(o.id) } else { s.insert(o.id) }
                    picks = s
                } label: {
                    HStack {
                        Image(systemName: selected.contains(o.id) ? "checkmark.square.fill" : "square").foregroundStyle(selected.contains(o.id) ? Theme.accent : .secondary)
                        Text(o.task.title).foregroundStyle(.primary)
                        Spacer()
                        Text((o.progressLabel.map { "\($0) · " } ?? "") + (o.isHabit ? "habit" : o.isOngoing ? "until done" : "today")).font(.app(.caption)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        Section {
            Button {
                typingMinutes = false
                if minutes != store.settings.focusMinutes { store.settings.focusMinutes = minutes }
                focus.start(minutes: minutes, picked: open.map(\.id).filter(selected.contains))
                picks = nil
            } label: { Label("Start \(Focus.label(minutes)) focus", systemImage: "scope").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent).disabled(selected.isEmpty && store.openBonusTasks().isEmpty)
            .listRowBackground(Color.clear)
        } footer: {
            Text("Each item finished in time gives 10 points. Staying 90% focused multiplies this by 1.5 (75% by 1.25), and finishing the whole list adds 20.")
        }
    }
}

// MARK: - More

struct MoreScreen: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var sync: SyncService

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { StudyScreen() } label: { Label("Study", systemImage: "graduationcap") }
                    NavigationLink { FlashcardsScreen() } label: { Label("Flashcards", systemImage: "rectangle.on.rectangle.angled").badge(store.dueCardCount) }
                    NavigationLink { NotesScreen() } label: { Label("Notes", systemImage: "note.text") }
                    NavigationLink { RemindersScreen() } label: { Label("Reminders", systemImage: "bell.badge").badge(store.customReminders.filter(\.enabled).count) }
                    NavigationLink { ProjectsScreen() } label: {
                        Label("Projects", systemImage: "square.stack.3d.up").badge(store.projectToday().filter { $0.item?.isDone == false }.count)
                    }
                    NavigationLink { TodoScreen() } label: { Label("To-Do List", systemImage: "checklist") }
                    NavigationLink { TimeScreen() } label: { Label("Time Management", systemImage: "hourglass") }
                    NavigationLink { ReflectionsScreen() } label: { Label("Reflections", systemImage: "text.quote").badge(store.reflections.count) }
                }
                Section {
                    NavigationLink { AccountScreen() } label: {
                        Label(sync.isSignedIn ? "Account · \(sync.username ?? "")" : "Sign in to sync", systemImage: "person.crop.circle")
                    }
                    NavigationLink { SettingsScreen() } label: { Label("Settings", systemImage: "gearshape") }
                }
                Section {
                    Link(destination: URL(string: "\(SyncService.defaultServer)/privacy")!) { Label("Privacy Policy", systemImage: "hand.raised") }
                    Link(destination: URL(string: "\(SyncService.defaultServer)/terms")!) { Label("Terms of Service", systemImage: "doc.text") }
                    Link(destination: URL(string: "mailto:cadencemain26@gmail.com")!) { Label("Contact", systemImage: "envelope") }
                } footer: {
                    Text("Ostinary \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                }
            }
            .navigationTitle("More")
        }
    }
}

struct TodoScreen: View {
    @EnvironmentObject private var store: Store
    @State private var creating: TaskList?
    var body: some View {
        let today = Date().startOfDay
        let ongoing = store.checklist(on: today).filter { !$0.isHabit && $0.isOngoing && !$0.isResolved }
        List {
            Section {
                ForEach(store.activeLists) { l in
                    NavigationLink { ListScreen(listID: l.id) } label: { ListLabel(list: l) }
                }
                Button { creating = TaskList(title: "", color: TaskColor.allCases[store.activeLists.count % TaskColor.allCases.count]) } label: {
                    Label("New List", systemImage: "plus")
                }
            } header: { Text("Lists") } footer: {
                if store.activeLists.isEmpty { Text("A list for one topic, project or class holds its tasks and habits in one place.") }
            }
            let overdue = store.overdue()
            if !overdue.isEmpty { Section("Overdue") { ForEach(overdue) { MobileRow(occ: $0, showDate: true) } } }
            if !ongoing.isEmpty { Section("Until done") { ForEach(ongoing) { MobileRow(occ: $0) } } }
            ForEach(0..<14, id: \.self) { i in
                let day = today.adding(days: i)
                let items = store.checklist(on: day).filter { o in !o.isHabit && !o.isResolved
                    && (!o.isUntilDone || (o.task.isDayTask && !o.isOngoing) || (!day.isToday && o.task.repStart(on: day).map { $0.isSameDay(day) } == true)) }
                if !items.isEmpty {
                    Section(day.isToday ? "Today" : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())) {
                        ForEach(items) { MobileRow(occ: $0) }
                    }
                }
            }
        }
        .navigationTitle("To-Do List")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { NewMenu() } }
        .sheet(item: $creating) { MobileListEditor(list: $0, isNew: true) }
    }
}

struct ReflectionsScreen: View {
    @EnvironmentObject private var store: Store
    @State private var search = ""
    var body: some View {
        let list = store.reflections.filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) || $0.taskTitle.localizedCaseInsensitiveContains(search) }
            .sorted { $0.createdAt > $1.createdAt }
        List {
            if list.isEmpty { Text("Each time you check something off, you write a short reflection. They are listed here.").foregroundStyle(.secondary) }
            ForEach(list) { r in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(r.taskTitle).font(.app(.headline)).lineLimit(1)
                        Text(r.isMissed ? "Didn't do it" : r.isPart ? "Partly done" : "Done").font(.app(.caption2).bold()).foregroundStyle(r.isMissed ? .red : r.isPart ? Theme.accent : .green)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill((r.isMissed ? Color.red : r.isPart ? Theme.accent : .green).opacity(0.14)))
                        Spacer()
                        Text(r.createdAt.formatted(.dateTime.month(.abbreviated).day())).font(.app(.caption)).foregroundStyle(.secondary)
                    }
                    Text(r.text).font(.app(.callout))
                }
                .padding(.vertical, 4)
            }
        }
        .searchable(text: $search)
        .navigationTitle("Reflections")
    }
}

struct SettingsScreen: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var model: MobileModel
    @AppStorage(AppearanceMode.key) private var appearance = AppearanceMode.dark.rawValue
    @AppStorage(AppFont.key) private var fontFamily = AppFont.defaultFamily
    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $appearance) { ForEach(AppearanceMode.allCases) { Text($0.title).tag($0.rawValue) } }
                Picker("Font", selection: $fontFamily) {
                    Section { ForEach(AppFont.presets, id: \.family) { p in Text(p.label).font(p.family == AppFont.system ? .body : .custom(p.family, size: 17)).tag(p.family) } }
                    Section("All fonts") {
                        ForEach(UIFont.familyNames.sorted().filter { f in !AppFont.presets.contains { $0.family == f } }, id: \.self) { f in
                            Text(f).font(.custom(f, size: 17)).tag(f)
                        }
                    }
                }
                .pickerStyle(.navigationLink)
                .onChange(of: fontFamily) { _, _ in CadenceMobileApp.styleNavigationBars() }
            } header: { Text("Appearance") } footer: { Text("This iPhone only. Dark and the system font, the same typeface as the homepage, are the defaults.") }
            Section {
                Picker("Ring shows", selection: $store.settings.ringShowsLeft) {
                    Text("What's left").tag(true); Text("What's done").tag(false)
                }
                .pickerStyle(.segmented)
                Picker("Until-done & project tasks count when", selection: $store.settings.projectTodayDays) {
                    ForEach(mobileProjectTodayChoices, id: \.0) { Text($0.1).tag($0.0) }
                }
            } header: { Text("Today's progress ring") } footer: {
                Text("With “what's left”, the ring starts full and empties as you check things off. With “what's done”, it fills up instead. Tapping the ring on Today also switches between them.")
            }
            pressureSection
            Section {
                Toggle("Morning check-in notification (8:30)", isOn: $store.settings.checkInOnLaunch)
                Picker("Remind me about tasks without a time at", selection: $store.settings.untimedReminderMinutes) {
                    ForEach(Array(stride(from: 6 * 60, through: 12 * 60, by: 30)), id: \.self) { Text(timeString(minutes: $0)).tag($0) }
                }
            } header: { Text("Reminders") } footer: {
                Text(model.notificationsAllowed ? "Reminders come as notifications, planned ahead for the next few days."
                     : "Notifications are off for Ostinary. Turn them on in the Settings app › Notifications › Ostinary.")
            }
            Section {
                Toggle("Keep new tasks on my list until they are done", isOn: $store.settings.defaultUntilDone)
                Picker("Until it's checked off", selection: $store.settings.defaultNag) {
                    ForEach(NagLevel.allCases) { l in Text(l == .normal ? "Remind me once" : l.title).tag(l.rawValue) }
                }
                if store.settings.defaultNag != NagLevel.normal.rawValue {
                    Picker("Every", selection: $store.settings.defaultNagEvery) {
                        ForEach(NagLevel.everyChoices, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                }
            } header: { Text("New tasks") } footer: {
                Text("A new task is due on its day. If it is not done by then, it stays on your list every day, marked “Past due”, until you check it off or mark it “didn't do it”. \((NagLevel(rawValue: store.settings.defaultNag) ?? .normal).detail) Tasks you already have are not changed.")
            }
            Section {
                Stepper("At least \(store.settings.minReflectionWords) words", value: $store.settings.minReflectionWords, in: 20...200, step: 5)
            } header: { Text("Reflections") } footer: { Text("Every check-off needs a reflection. The minimum can't go below 20 words.") }
            Section {
                Text("Google Calendar, Calendly, Google Tasks, booking and screen time are set up in the Mac app or on the website, and the items they bring in sync here.")
                    .font(.app(.footnote)).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
    }

    /// How hard Cadence keeps after you: one of the pressure modes, or Custom once a setting is changed by hand.
    private var pressureSection: some View {
        let current = PressureMode.current(store.settings)
        return Section {
            Picker("Mode", selection: Binding(get: { current?.rawValue ?? "custom" }, set: { v in
                guard let m = PressureMode(rawValue: v) else { return }
                var s = store.settings; m.apply(to: &s); store.settings = s
            })) {
                ForEach(PressureMode.allCases) { Text($0.title).tag($0.rawValue) }
                if current == nil { Text("Custom").tag("custom") }
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 6) {
                if let current {
                    Text(current.who).font(.app(.callout))
                    ForEach(current.does, id: \.self) { line in
                        Label(line, systemImage: "checkmark").font(.app(.caption)).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Custom: some of these settings were changed by hand. Picking a mode sets them all again.").font(.app(.callout))
                }
            }
            .padding(.vertical, 2)
            Button("Answer the questions again") { model.retakeOnboarding() }
        } header: { Text("Pressure") } footer: {
            Text("How hard Ostinary keeps after you. It syncs, so the Mac app and the website use the same mode. Tasks you already have are not changed.")
        }
    }
}

struct AccountScreen: View {
    @EnvironmentObject private var sync: SyncService
    @State private var username = ""
    @State private var password = ""
    @State private var creating = false
    @State private var confirmDelete = false
    @State private var deletePassword = ""
    @State private var deleteError: String?
    @State private var deleting = false

    var body: some View {
        Form {
            if sync.isSignedIn {
                Section {
                    LabeledContent("Signed in as", value: sync.username ?? "")
                    LabeledContent("Last synced", value: sync.lastSynced.map { $0.formatted(.relative(presentation: .named)) } ?? "—")
                    Button("Sync now") { sync.sync(manual: true) }
                    Button("Sign out") { sync.signOut() }
                } footer: { Text("Your checklist, habits, reflections and focus sessions sync with the Mac app and \(SyncService.defaultServer.replacingOccurrences(of: "https://", with: "")).") }
                Section {
                    Button("Delete account…", role: .destructive) { confirmDelete = true }
                } footer: { Text("Permanently erases your Ostinary account and everything stored with it on our servers, and disconnects Google and Calendly.") }
            } else {
                Section {
                    Picker("", selection: $creating) { Text("Sign in").tag(false); Text("Create account").tag(true) }.pickerStyle(.segmented)
                    TextField("Username", text: $username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password).textContentType(creating ? .newPassword : .password)
                    Button(creating ? "Create account" : "Sign in") {
                        Task { await sync.signIn(username: username, password: password, create: creating) }
                    }
                    .disabled(username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty || sync.isSigningIn)
                    if case .error(let msg) = sync.status { Text(msg).foregroundStyle(.red).font(.app(.footnote)) }
                } footer: {
                    Text("Use the same account as the Mac app and the website. Ostinary also works on this iPhone without an account, but then nothing syncs.")
                }
            }
        }
        .navigationTitle("Account")
        .alert("Delete your account?", isPresented: $confirmDelete) {
            SecureField("Password", text: $deletePassword)
            Button("Cancel", role: .cancel) { deletePassword = "" }
            Button("Delete", role: .destructive) {
                Task {
                    do { try await sync.deleteAccount(password: deletePassword); deleteError = nil }
                    catch { deleteError = error.localizedDescription }
                    deletePassword = ""
                }
            }
        } message: { Text("This can't be undone. Enter your password to confirm.") }
        .alert("Couldn't delete the account", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(deleteError ?? "") }
    }
}
