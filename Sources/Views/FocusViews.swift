import SwiftUI
import AppKit

/// Time pressure: set a time, pick what you'll get through, and score what you finish before it runs out.
struct FocusView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var focus: FocusEngine
    @State private var minutes = 25
    @State private var picks: Set<String>?
    @State private var didAppear = false
    /// "work" (one task, until it's done) or "sprint" (race the clock through a list).
    @AppStorage("focusMode") private var modeRaw = "work"
    @State private var newWork = ""
    @State private var quickTitle = ""
    /// The length picked for quick sessions (0 = no limit).
    @AppStorage("quickMinutes") private var quickMinutes = 0
    /// Session or Progress (the game: FocusGameViews).
    @State private var onProgress = LaunchOptions.has("-focusProgress")
    @State private var revealed: Set<UUID> = []

    var body: some View {
        let sessions = store.sortedFocusSessions
        let points = FocusGame.totalPoints(sessions)
        let lv = Focus.level(points: points)
        VStack(spacing: 0) {
            ScreenHeader(title: "Focus", subtitle: focus.isQuick || (modeRaw == "quick" && !focus.running)
                         ? "Start a session without choosing tasks, for work on paper or away from the screen."
                         : (modeRaw == "work" && !focus.running) || focus.isWorking
                         ? "Pick one task. It stays at the top of the page, with distractions blocked, until you complete it."
                         : "Set a length of time and pick tasks from your list. The session ends when the time runs out or every task is done.") { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if focus.isWorking { working } else if focus.isQuick { quickRunning } else {
                        if !focus.running {
                            Picker("", selection: $onProgress) {
                                Label("Session", systemImage: "scope").tag(false)
                                Label("Progress", systemImage: "star").tag(true)
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                        levelCard(lv, points: points, sessions: sessions)
                        if focus.running { running } else if onProgress { FocusProgressView() } else {
                            pendingCard
                            StreakNotice()
                            QuestsCard()
                            Picker("", selection: $modeRaw) {
                                Label("Work on one task", systemImage: "scope").tag("work")
                                Label("Sprint through a list", systemImage: "timer").tag("sprint")
                                Label("Quick focus", systemImage: "bolt").tag("quick")
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 560)
                            if modeRaw == "quick" { quickSetup }
                            GamePickers(work: modeRaw == "work") { onProgress = true }
                            FocusSoundCard()
                            if modeRaw == "work" { workSetup } else if modeRaw == "sprint" { setup }
                        }
                    }
                    if !sessions.isEmpty && (focus.running || !onProgress) { history(sessions) }
                }
                .padding(22)
                .frame(maxWidth: 980, alignment: .leading)
            }
        }
        .onAppear { if !didAppear { didAppear = true; minutes = store.settings.focusMinutes } }
    }

    private func levelCard(_ lv: (level: Int, into: Int, span: Int), points: Int, sessions: [FocusSession]) -> some View {
        let week = sessions.filter { $0.startedAt >= Date().startOfWeek }.reduce(0) { $0 + $1.points }
        return HStack(spacing: 14) {
            Text("\(lv.level)").font(.system(size: 24, weight: .heavy)).foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.solid))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Level \(lv.level)").font(.app(.headline))
                    Spacer()
                    Text("\(points) points · \(lv.span - lv.into) to level \(lv.level + 1)").font(.app(.caption)).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(lv.into), total: Double(lv.span)).tint(Theme.accent)
                Text([streakLine(sessions), "\(week) points from sessions this week", "best session: \(sessions.map(\.finished).max() ?? 0) done"].compactMap { $0 }.joined(separator: " · "))
                    .font(.app(.caption)).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func streakLine(_ sessions: [FocusSession]) -> String? {
        guard store.settings.driveOn(.avoidance) else { return nil }
        let st = FocusGame.streak(sessions)
        return "\(st.current) day\(st.current == 1 ? "" : "s") in a row" + (st.rest > 0 ? " · \(st.rest) rest day\(st.rest == 1 ? "" : "s") kept" : "")
    }

    private var running: some View {
        let occs = focus.picked.compactMap(focus.occurrence)
        let frac = Double(focus.secondsLeft) / Double(max(1, focus.minutes * 60))
        let final = focus.secondsLeft < 300
        return HStack(alignment: .top, spacing: 24) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 12)
                Circle().trim(from: 0, to: frac).stroke(final ? Color.orange : Theme.accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90)).animation(.linear(duration: 1), value: frac)
                VStack(spacing: 2) {
                    Text(focus.clock).font(.system(size: 44, weight: .bold).monospacedDigit())
                        .foregroundStyle(focus.isPaused ? Color.secondary : final ? Color.orange : .primary)
                    if focus.isPaused {
                        Label("\(focus.isAutoPaused && focus.pauseReason != "closed" ? "Away" : "Paused") \(focus.pauseClock)", systemImage: "pause.fill").font(.app(.caption).weight(.semibold)).foregroundStyle(.orange)
                    }
                    Text("\(focus.doneIDs.count) of \(occs.count) done").font(.app(.caption)).foregroundStyle(.secondary)
                    let extra = focus.bonusTicks.count + focus.bonusCredited.count
                    if extra > 0 { Label("\(extra) bonus", systemImage: "star.fill").font(.app(.caption)).foregroundStyle(.yellow) }
                    if focus.distractingSeconds + focus.awaySeconds > 0 {
                        Text("\(durationString(seconds: focus.distractingSeconds)) distracted").font(.app(.caption2)).foregroundStyle(.secondary)
                    }
                    if focus.totalPausedSeconds >= 60 {
                        Text("\(durationString(seconds: focus.totalPausedSeconds)) paused · \(focus.focusPercent)% focused").font(.app(.caption2)).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 230, height: 230)
            VStack(alignment: .leading, spacing: 10) {
                Text("Tick each task as you finish it. The reflections are written after the time is up, so they do not use any of the session. Time in a distracting app lowers your focus score.")
                    .font(.app(.caption)).foregroundStyle(.secondary)
                RunningGameLine()
                offComputerRow
                if !occs.isEmpty {
                Card {
                    VStack(spacing: 0) {
                        ForEach(occs) { o in
                            let on = focus.doneIDs.contains(o.id)
                            HStack(spacing: 10) {
                                CheckButton(done: on, color: o.task.color.color, part: o.isResolved ? 0 : o.partFraction) { focus.toggleFinished(o.id) }
                                Text(o.task.title).strikethrough(on).foregroundStyle(on ? .secondary : .primary)
                                Spacer()
                                if o.times > 1 {
                                    TimesTag(occ: o).font(.app(.caption))
                                    if !o.isDone { Button("Check one off…") { model.beginReflection(o) }.controlSize(.small).help("Write its reflection now. The clock keeps running.") }
                                } else if o.task.canDoPart && !o.isResolved && !on {
                                    if o.progressLabel != nil { TimesTag(occ: o).font(.app(.caption)) }
                                    Button("Did part…") { model.beginReflection(o, part: true) }.controlSize(.small)
                                        .help("Write down how much of it is done. The clock keeps running.")
                                }
                                Text(o.isHabit ? "Habit" : "Task").font(.app(.caption)).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
                }
                bonusCard
                HStack {
                    pauseButton
                    Button { focus.addFiveMinutes() } label: { Label("5 minutes", systemImage: "plus") }
                    Spacer()
                    Button("End now", role: .destructive) { focus.end() }
                }
                if focus.isPaused {
                    Text(pausedNote).font(.app(.caption)).foregroundStyle(.secondary)
                }
                Divider()
                FocusSoundCard(compact: true)
            }
        }
    }

    private var pausedNote: String {
        focus.pauseReason == "closed"
            ? "The session paused because Ostinary was closed. The clock stopped when it closed. When you resume, the pause lowers your focus score, half as much as distracted time."
            : focus.isAutoPaused
            ? "The session paused because you were away\(focus.pauseReason == "sleep" ? " and the Mac slept" : ""). The clock stopped at your last input. When you resume, the pause lowers your focus score, half as much as distracted time."
            : "The session is paused. The clock is stopped and blocking is lifted. When you resume, the pause lowers your focus score, half as much as distracted time."
    }

    /// Off-computer work on or off, and what happens if you leave the computer during this session.
    private var offComputerRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Off-computer work", isOn: Binding(get: { focus.isOffScreen || focus.isOffComputer }, set: { focus.setOffComputer($0) }))
                .toggleStyle(.checkbox)
                .help("For work on paper, in a book or anywhere else away from the Mac. It applies to this session only.")
            Text(focus.isOffScreen ? "This task is done off screen. Using the Mac is counted as away, except for the first 10 seconds each time. Locking it or letting it sleep is not."
                 : focus.isOffComputer ? "The session keeps running while you are away or the Mac sleeps. Time in distracting apps still lowers your focus score."
                 : "If there is no input for 5 minutes, or the Mac sleeps, the session pauses from your last input. \(focus.isPaused ? "" : "Pauses lower your focus score, half as much as distracted time. ")Turn this on when you work on paper.")
                .font(.app(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var openItems: [Occurrence] { store.todayChecklist().filter { !$0.isResolved } }

    /// Pause / Resume (⇧⌘P): a break. It gives no points and lowers the focus score (Focus.percent).
    private var pauseButton: some View {
        Button { focus.togglePause() } label: {
            Label(focus.isPaused ? "Resume" : "Pause", systemImage: focus.isPaused ? "play.fill" : "pause.fill")
        }
        .keyboardShortcut("p", modifiers: [.command, .shift])
        .tint(focus.isPaused ? .green : nil)
        .buttonStyle(.bordered)
        .help(focus.isPaused ? "Back to it (⇧⌘P)" : "Pause the session (⇧⌘P). The clock stops until you resume. Pauses lower your focus score.")
    }

    // MARK: Bonus tasks

    /// While the clock runs: the bonus tasks, to tick off as you do them (each is +15 points).
    @ViewBuilder private var bonusCard: some View {
        let list = store.bonusTasks().filter { !$0.isDone || focus.bonusDone($0.task.id) > 0 }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    SectionTitle(text: "Bonus", symbol: "star")
                    Text("optional · +\(Bonus.points) points each, times your focus").font(.app(.caption)).foregroundStyle(.secondary)
                }
                Card {
                    VStack(spacing: 0) {
                        ForEach(list) { o in BonusTickRow(occ: o) }
                    }
                }
            }
        }
    }

    // MARK: Work mode

    private var workChoices: [Occurrence] { store.workList() }

    private var workSetup: some View {
        let choices = workChoices
        return VStack(alignment: .leading, spacing: 14) {
            if let r = focus.result { result(r) }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "What are you working on?", symbol: "scope")
                    Text("Clicking a task starts the session at once. The task stays at the top of the page, the clock runs, and distracting apps and websites (Settings › Tough love) are blocked until you complete it or stop.")
                        .font(.app(.caption)).foregroundStyle(.secondary)
                    Text("Every 5 minutes of work gives 2 points. Paused time gives none, and it lowers your focus score half as much as distracted time. Completing the task adds 10. Staying 90% focused multiplies both by 1.5 (75% by 1.25), and completing the task adds another 20.")
                        .font(.app(.caption)).foregroundStyle(.secondary)
                    HStack {
                        TextField("Something else? Type it and press Return", text: $newWork).onSubmit(startNewWork)
                        Button("Start", action: startNewWork).disabled(newWork.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Toggle("Block distracting apps and websites while I work", isOn: $focus.workBlocks)
                    if choices.isEmpty {
                        Text("Nothing open on today's list.").foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(choices) { o in WorkPickRow(occ: o) { focus.startWork(o) } }
                        }
                    }
                    let bonus = store.openBonusTasks()
                    if !bonus.isEmpty {
                        HStack(alignment: .firstTextBaseline) {
                            SectionTitle(text: "Bonus", symbol: "star", count: bonus.count)
                            Text("optional · +\(Bonus.points) points when you finish one in a session").font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                        VStack(spacing: 0) {
                            ForEach(bonus) { o in WorkPickRow(occ: o) { focus.startWork(o) } }
                        }
                    }
                }
            }
        }
    }

    /// "Something else": makes it a task for today (quiet, no reminders) and starts on it.
    private func startNewWork() {
        let title = newWork.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let t = QuickAdd(title).task(fallback: title, settings: store.settings, quiet: true)
        store.upsert(t)
        newWork = ""
        focus.startWork(Occurrence(task: t, day: t.startDate))
    }

    /// Work mode: the task as a headline, the clock counting up, and Complete.
    @ViewBuilder private var working: some View {
        if let o = focus.workOccurrence {
            let t = o.task
            // (Done several times: what it usually takes is for one, so this is for the ones that were left at the start.)
            let several = o.times > 1 ? max(1, o.unitsLeft + focus.units.count) : 1
            let target = t.typicalMinutes.map { $0 * several } ?? (t.timeMinutes != nil ? t.durationMinutes : nil)
            VStack(alignment: .leading, spacing: 16) {
                Text("NOW WORKING ON").font(.app(.caption).weight(.bold)).tracking(1.2).foregroundStyle(.secondary)
                Text(t.title)
                    .font(Theme.heading(36, .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack(spacing: 14) {
                    if t.isBonus { Label("Bonus · +\(Bonus.points) points", systemImage: "star.fill").foregroundStyle(.yellow) }
                    if focus.bonusCredited.count > 0 {
                        Label("\(focus.bonusCredited.count) bonus done on the side", systemImage: "star")
                    }
                    if let p = t.priorityLevel { Text(p.title).fontWeight(.semibold).foregroundStyle(p.color).help(p.detail) }
                    if let h = t.hardnessLevel {
                        HStack(spacing: 5) { HardnessMeter(level: h, height: 11); Text(Hardness.title(h)) }
                    }
                    if o.progressLabel != nil { TimesTag(occ: o) }
                    if let m = t.typicalMinutes { Label("usually \(TaskStats.format(m))\(o.times > 1 ? " each" : "")", systemImage: "stopwatch") }
                    if o.isOverdue { Text("Overdue").foregroundStyle(.red) }
                    if t.isPastDue { Text("Past due").foregroundStyle(.red) }
                }
                .font(.app(.callout)).foregroundStyle(.secondary).labelStyle(CompactLabelStyle())
                if !t.notes.isEmpty {
                    Text(t.notes).font(.app(.body)).foregroundStyle(.secondary).lineLimit(6).textSelection(.enabled)
                }
                if t.hasSteps { StepChecklist(occ: o) { _ in focus.completeWork() } }
                RunningGameLine()

                HStack(alignment: .center, spacing: 28) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(focus.clock).font(.system(size: 54, weight: .bold).monospacedDigit())
                            .foregroundStyle(focus.isPaused ? Color.secondary : .primary)
                        if focus.isPaused {
                            Label("Paused · \(focus.pauseReason == "closed" ? "since Ostinary closed," : focus.isAutoPaused ? "away for" : "on a break for") \(focus.pauseClock)", systemImage: "pause.fill")
                                .font(.app(.callout).weight(.semibold)).foregroundStyle(.orange)
                        } else {
                            Text("\(focus.focusPercent)% focused" + (focus.distractingSeconds + focus.awaySeconds > 0
                                 ? " · \(durationString(seconds: focus.distractingSeconds + focus.awaySeconds)) away or distracted" : "")
                                 + (focus.totalPausedSeconds >= 60 ? " · \(durationString(seconds: focus.totalPausedSeconds)) paused" : ""))
                                .font(.app(.caption)).foregroundStyle(.secondary)
                            Text("+\(focus.timePointsSoFar) points for time so far")
                                .font(.app(.caption).monospacedDigit()).foregroundStyle(.green)
                                .help("2 points for every 5 minutes, multiplied by your focus multiplier. Completing the task adds more.")
                        }
                    }
                    if let target {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: Double(min(focus.elapsedSeconds, target * 60)), total: Double(target * 60))
                                .tint(focus.elapsedSeconds > target * 60 ? .orange : Theme.accent)
                            Text(focus.elapsedSeconds > target * 60 ? "Past the \(TaskStats.format(target)) it usually takes"
                                 : "\(TaskStats.format(max(1, target - focus.elapsedSeconds / 60))) to the usual \(TaskStats.format(target))")
                                .font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: 320)
                    }
                }

                Label(model.nag.blocker.isOn ? "Distracting apps and websites are blocked \(model.nag.blocker.reason ?? "")."
                      : focus.isPaused ? "Blocking is lifted while you're paused."
                      : focus.workBlocks ? "Add distracting apps and websites in Settings › Tough love to have them blocked."
                      : "Blocking is off for this session.",
                      systemImage: model.nag.blocker.isOn ? "lock.fill" : "lock.open")
                    .font(.app(.caption)).foregroundStyle(.secondary)
                if focus.isPaused { Text(pausedNote).font(.app(.caption)).foregroundStyle(.secondary) }
                offComputerRow
                Divider()
                FocusSoundCard(compact: true)

                HStack(spacing: 10) {
                    Button { focus.completeWork() } label: { Label(o.times > 1 ? "Finish" : "Complete", systemImage: "checkmark").padding(.horizontal, 8) }
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(.green)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(o.times > 1 ? "End the session and check off what you finished (⌘↩). The reflection opens with the time already filled in." : "Check it off (⌘↩). The reflection opens with the time already filled in.")
                    if o.times > 1 && !o.isDone {
                        Button("Check one off… (\(o.unitsDone) of \(o.times))") { model.beginReflection(o, minutes: focus.unitMinutes) }.controlSize(.large)
                            .help("Write its reflection now. The clock keeps running.")
                    }
                    if o.task.canDoPart && !o.isResolved {
                        Button("Did part of it…") { focus.completeWork(part: true) }.controlSize(.large)
                            .help("End the session and write down how much is done. The rest stays on your list.")
                    }
                    pauseButton.controlSize(.large)
                    let others = workChoices.filter { $0.id != o.id }
                    let otherBonus = store.openBonusTasks().filter { $0.task.id != t.id }
                    Menu {
                        ForEach(others) { x in Button(x.task.title) { focus.startWork(x) } }
                        if !otherBonus.isEmpty {
                            Section("Bonus") {
                                ForEach(otherBonus) { x in Button(x.task.title) { focus.startWork(x) } }
                            }
                        }
                    } label: { Label("Switch task", systemImage: "arrow.left.arrow.right") }
                    .fixedSize().controlSize(.large).disabled(others.isEmpty && otherBonus.isEmpty)
                    if focus.isOffScreen && !focus.isPaused { Button { focus.turnDisplayOff() } label: { Label("Turn the display off", systemImage: "moon") }.controlSize(.large) }
                    Toggle("Block distractions", isOn: $focus.workBlocks).toggleStyle(.checkbox)
                    Spacer()
                    Button("Stop", role: .destructive) { focus.end(quiet: true) }.controlSize(.large)
                        .help("Stop working on it without checking it off (the time is still logged)")
                }
            }
            .padding(26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(alignment: .leading) { Rectangle().fill(t.color.color).frame(width: 4) }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        }
    }

    private var setup: some View {
        let open = openItems
        let selected = picks ?? Set(open.map(\.id))
        let bonus = store.openBonusTasks()
        return VStack(alignment: .leading, spacing: 14) {
            if let r = focus.result { result(r) }
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(text: "How long?", symbol: "timer")
                    FocusLengthPicker(minutes: $minutes)
                    SectionTitle(text: "What will you get through?", symbol: "checklist", count: selected.count)
                    if open.isEmpty {
                        Text(bonus.isEmpty ? "There is nothing left on today's list. Add a task first." : "There is nothing left on today's list, but there are bonus tasks.").foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), alignment: .leading)], alignment: .leading, spacing: 6) {
                            ForEach(open) { o in
                                Toggle(isOn: Binding(get: { selected.contains(o.id) }, set: { on in
                                    var s = selected
                                    if on { s.insert(o.id) } else { s.remove(o.id) }
                                    picks = s
                                })) {
                                    HStack {
                                        Text(o.task.title).lineLimit(1)
                                        Text((o.progressLabel.map { "\($0) · " } ?? "") + (o.isHabit ? "habit" : o.isOngoing ? "until done" : "today")).font(.app(.caption2)).foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                    }
                    if !bonus.isEmpty {
                        Label("Bonus: \(bonus.map(\.task.title).joined(separator: ", ")). They are listed while the clock runs, and each one you tick off gives +\(Bonus.points) points.",
                              systemImage: "star")
                            .font(.app(.caption)).foregroundStyle(.secondary).lineLimit(3)
                    }
                    HStack {
                        Text("Each task finished in time gives 10 points and each bonus task \(Bonus.points). Staying 90% focused multiplies this by 1.5 (75% by 1.25), and finishing the whole list adds 20.")
                            .font(.app(.caption)).foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            if minutes != store.settings.focusMinutes { store.settings.focusMinutes = minutes }
                            focus.start(minutes: minutes, picked: open.map(\.id).filter(selected.contains))
                            picks = nil
                        } label: { Label("Start \(Focus.label(minutes)) focus", systemImage: "scope") }
                        .buttonStyle(.borderedProminent).tint(Theme.solid)
                        .disabled(selected.isEmpty && bonus.isEmpty)
                    }
                }
            }
        }
    }

    /// Ticked in a session and not checked off yet: its points wait for the reflection.
    @ViewBuilder private var pendingCard: some View {
        let list = store.focusPending
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Waiting for a reflection", symbol: "text.quote")
                Text("These were ticked in a focus session. Each one gives its points when you check it off with a reflection.")
                    .font(.app(.caption)).foregroundStyle(.secondary)
                Card {
                    VStack(spacing: 6) {
                        ForEach(list) { o in
                            HStack {
                                Text(o.task.title).lineLimit(1)
                                Spacer()
                                Button("I didn't finish it") { store.focusMove(o.id, to: .dropped) }.controlSize(.small)
                                Button("Reflect & check off") { model.beginReflection(o) }.controlSize(.small).buttonStyle(.borderedProminent)
                            }
                        }
                    }
                }
            }
        }
    }

    private func result(_ r: FocusSession) -> some View {
        // (Looked up again each time: its points grow as its tasks are checked off.)
        let r = store.focusSessions.first { $0.id == r.id } ?? r
        let waiting = (r.pendingIds ?? []).count
        return HStack(alignment: .top, spacing: 16) {
            Text(r.isQuick ? Focus.label(max(1, r.actualMinutes)) : "\(max(r.finished, units(r)))").font(.system(size: 44, weight: .heavy).monospacedDigit()).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(r.isQuick ? "\(r.quickTitle) for \(Focus.label(max(1, r.actualMinutes)))"
                     : r.isWork ? "\(r.finished > 0 ? "Done" : units(r) > 0 ? "\(units(r)) done, some left" : "Stopped"): \(r.title ?? "work") after \(Focus.label(max(1, r.actualMinutes)))"
                              : "Session over: \(r.finished) of \(r.picked) done in \(r.actualMinutes) min").font(.app(.headline))
                Text("\(r.focusPercent)% focused (\(durationString(seconds: r.distractingSeconds + r.awaySeconds)) away or distracted\(pausedText(r, ", "))) · ×\(String(format: "%g", Focus.multiplier(r.focusPercent))) · +\(r.points) points")
                    .font(.app(.caption)).foregroundStyle(.secondary)
                if r.bonusCount > 0 {
                    Label("Bonus: \((r.bonusTitles ?? []).joined(separator: ", ")) (+\(Bonus.points) each)", systemImage: "star.fill")
                        .font(.app(.caption)).foregroundStyle(.secondary).lineLimit(2)
                }
                if waiting > 0 {
                    Text(waiting == 1 ? "1 more is waiting for a reflection. Its points come when it is checked off."
                         : "\(waiting) more are waiting for a reflection. Their points come when they are checked off.")
                        .font(.app(.caption)).foregroundStyle(.secondary).padding(.top, 6)
                } else if r.finished + r.bonusCount > 0 {
                    Label("Everything is reflected on and checked off.", systemImage: "checkmark").font(.app(.caption)).foregroundStyle(.green)
                }
                GameOutcome(session: r, revealed: $revealed)
            }
            Spacer()
            Button { focus.result = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.accent.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.accent.opacity(0.3)))
    }

    /// ", 12 min paused", or nothing under a minute.
    private func pausedText(_ s: FocusSession, _ lead: String) -> String {
        (s.pausedSeconds ?? 0) >= 60 ? "\(lead)\(durationString(seconds: s.pausedSeconds ?? 0)) paused" : ""
    }

    /// How many of a task's several times a session finished (0 for other tasks).
    private func units(_ s: FocusSession) -> Int {
        s.finishedIds.filter { id in
            id.contains("#") && (id.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) }.flatMap(store.task)?.timesCount ?? 1) > 1
        }.count
    }

    // MARK: Quick focus

    /// One click starts it.
    private var quickSetup: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let r = focus.result { result(r) }
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(text: "How long?", symbol: "timer")
                    HStack(spacing: 8) {
                        Button("No limit") { quickMinutes = 0 }.buttonStyle(.bordered).tint(quickMinutes == 0 ? .accentColor : nil)
                        ForEach(store.settings.focusLengths, id: \.self) { m in
                            Button(Focus.label(m)) { quickMinutes = m }.buttonStyle(.bordered).tint(quickMinutes == m ? .accentColor : nil)
                        }
                    }
                    TextField("What is it? (optional)", text: $quickTitle).textFieldStyle(.roundedBorder).frame(maxWidth: 420)
                    HStack(alignment: .top, spacing: 12) {
                        QuickCard(medium: .paper, detail: "For writing or reading on paper. The clock stays on the screen, and the display is kept on. Being idle does not pause the session. Time in distracting apps lowers your focus score.") { startQuick(.paper) }
                        QuickCard(medium: .offscreen, detail: "For anything away from the screen. The display turns off after 4 seconds. Using the Mac is counted as away, except for the first 10 seconds each time. A sound plays when the time is up.") { startQuick(.offscreen) }
                    }
                    Toggle("Block distracting apps and websites during it", isOn: $focus.workBlocks)
                    Text("No tasks are attached. Every 5 minutes gives 2 points. Paused time gives none, and it lowers your focus score half as much as distracted time. Staying 90% focused multiplies the points by 1.5 (75% by 1.25).")
                        .font(.app(.caption)).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func startQuick(_ m: FocusMedium) {
        focus.startQuick(m, title: quickTitle, minutes: quickMinutes > 0 ? quickMinutes : nil)
        quickTitle = ""
    }

    private var quickRunning: some View {
        let dark = focus.medium == .offscreen
        return VStack(alignment: .leading, spacing: 14) {
            Label((focus.medium?.title ?? "Quick focus").uppercased(), systemImage: focus.medium?.symbol ?? "bolt")
                .font(.app(.caption).weight(.bold)).tracking(1.2).foregroundStyle(.secondary)
            if !focus.quickTitle.isEmpty {
                Text(focus.quickTitle).font(Theme.heading(34, .bold)).fixedSize(horizontal: false, vertical: true)
            }
            RunningGameLine()
            Text(focus.clock).font(.system(size: 120, weight: .bold).monospacedDigit()).minimumScaleFactor(0.5).lineLimit(1)
                .foregroundStyle(focus.isPaused ? Color.secondary : .primary)
            if focus.isPaused {
                Label("Paused for \(focus.pauseClock)", systemImage: "pause.fill").font(.app(.callout).weight(.semibold)).foregroundStyle(.orange)
            } else {
                Text("\(focus.noLimit ? "No limit" : "\(Focus.label(focus.minutes)) session") · \(focus.focusPercent)% focused"
                     + (focus.awaySeconds + focus.distractingSeconds > 0 ? " · \(durationString(seconds: focus.awaySeconds + focus.distractingSeconds)) \(dark ? "on the Mac" : "in distracting apps")" : "")
                     + (focus.totalPausedSeconds >= 60 ? " · \(durationString(seconds: focus.totalPausedSeconds)) paused" : ""))
                    .font(.app(.callout)).foregroundStyle(.secondary)
                Text("+\(focus.timePointsSoFar) points for time so far").font(.app(.caption).monospacedDigit()).foregroundStyle(.green)
            }
            HStack(spacing: 10) {
                pauseButton.controlSize(.large)
                if !focus.noLimit { Button { focus.addFiveMinutes() } label: { Label("5 minutes", systemImage: "plus") }.controlSize(.large) }
                if dark && !focus.isPaused { Button { focus.turnDisplayOff() } label: { Label("Turn the display off", systemImage: "moon") }.controlSize(.large) }
                Toggle("Block distractions", isOn: $focus.workBlocks).toggleStyle(.checkbox)
                Spacer()
                Button("End", role: .destructive) { focus.end(quiet: true) }.controlSize(.large)
            }
            Label(dark ? "Using the Mac is counted as away, except for the first 10 seconds each time. Locking it or letting it sleep is not."
                  : "Being idle does not pause the session, and the display is kept on. Time in distracting apps lowers your focus score.",
                  systemImage: dark ? "moon" : "pencil.and.scribble")
                .font(.app(.caption)).foregroundStyle(.secondary)
            Divider()
            FocusSoundCard(compact: true)
        }
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(alignment: .leading) { Rectangle().fill(Theme.accent).frame(width: 4) }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
    }

    private func history(_ sessions: [FocusSession]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Recent sessions", symbol: "clock")
            Card {
                VStack(spacing: 0) {
                    ForEach(sessions.prefix(8)) { s in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(s.startedAt.formatted(.dateTime.month(.abbreviated).day())).font(.app(.callout).monospacedDigit())
                                Text(timeString(s.startedAt)).font(.app(.caption)).foregroundStyle(.secondary)
                            }
                            .frame(width: 64, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text((s.isQuick ? "\(s.quickTitle) for \(Focus.label(max(1, s.actualMinutes)))"
                                      : s.isWork ? "\(s.finished > 0 ? "Finished" : units(s) > 0 ? "Finished \(units(s)) of" : "Worked on") “\(s.title ?? "a task")” for \(Focus.label(max(1, s.actualMinutes)))"
                                              : "\(s.finished) of \(s.picked) done in \(s.actualMinutes) min")
                                     + (s.bonusCount > 0 ? " · \(s.bonusCount) bonus" : "")).lineLimit(1)
                                Text("\(s.focusPercent)% focused\(s.distractingSeconds > 0 ? " · \(durationString(seconds: s.distractingSeconds)) in distracting apps" : "")\(pausedText(s, " · ")) · \(s.device == "mac" ? "Mac" : "Web")")
                                    .font(.app(.caption)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("+\(s.points)").font(.app(.headline)).foregroundStyle(.green)
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
        }
    }
}

/// Screen time on this Mac (opt-in), plus the daily totals other devices synced, and the focus settings.
struct ScreenTimeView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var screenTime: ScreenTimeTracker
    @State private var newApp = ""

    /// Per-app seconds for a day across devices; today uses this Mac's live numbers.
    private func apps(on day: Date) -> [(name: String, seconds: Int)] {
        var m: [String: Int] = [:]
        for d in store.screenDays(on: day) { for a in d.apps { m[a.name, default: 0] += a.seconds } }
        if day.isToday { for (k, v) in screenTime.today { m[k] = max(m[k] ?? 0, v) } }
        return m.map { ($0.key, $0.value) }.sorted { $0.seconds > $1.seconds }
    }

    var body: some View {
        let todayApps = apps(on: Date())
        let total = todayApps.reduce(0) { $0 + $1.seconds }
        let distracting = todayApps.filter { screenTime.isDistracting($0.name) }.reduce(0) { $0 + $1.seconds }
        let days = (0..<7).map { Date().startOfDay.adding(days: $0 - 6) }
        let week = days.map { d -> (Date, Int, Int) in
            let a = apps(on: d)
            return (d, a.reduce(0) { $0 + $1.seconds }, a.filter { screenTime.isDistracting($0.name) }.reduce(0) { $0 + $1.seconds })
        }
        let maxDay = max(1, week.map(\.1).max() ?? 1)
        let s = store.settings
        let focusToday = store.focusSessions.filter { $0.startedAt.isToday }.reduce(0) { $0 + $1.actualMinutes * 60 }
        return VStack(spacing: 0) {
            ScreenHeader(title: "Screen Time", subtitle: "The time spent in each app on this Mac. Focus sessions and habits use it.") {
                Toggle("Track on this Mac", isOn: $screenTime.enabled).toggleStyle(.switch)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !screenTime.enabled {
                        HStack(spacing: 12) {
                            Image(systemName: "desktopcomputer").font(.app(.title2)).foregroundStyle(.cyan)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Turn on screen time").font(.app(.callout).weight(.semibold))
                                Text("Ostinary records which app is in front while you use the Mac, but not while it is idle, locked or asleep, and keeps a daily total for each app. Only those totals sync to your account, and nothing else about what you do is recorded.")
                                    .font(.app(.caption)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Turn On") { screenTime.enabled = true }.buttonStyle(.borderedProminent)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.cyan.opacity(0.1)))
                    }
                    HStack(spacing: 12) {
                        tile(total > 0 ? durationString(seconds: total) : "—", "today\(s.screenLimitMinutes > 0 ? " · limit \(durationString(seconds: s.screenLimitMinutes * 60))" : "")",
                             "desktopcomputer", .cyan, over: s.screenLimitMinutes > 0 && total > s.screenLimitMinutes * 60)
                        tile(total > 0 ? durationString(seconds: distracting) : "—", "distracting\(s.distractingLimitMinutes > 0 ? " · limit \(durationString(seconds: s.distractingLimitMinutes * 60))" : "")",
                             "exclamationmark.triangle", .red, over: s.distractingLimitMinutes > 0 && distracting > s.distractingLimitMinutes * 60)
                        tile(durationString(seconds: focusToday), "in focus sessions today", "scope", .green)
                        let tracked = week.filter { $0.1 > 0 }
                        tile(tracked.isEmpty ? "—" : durationString(seconds: tracked.reduce(0) { $0 + $1.1 } / tracked.count), "daily average (7 days)", "calendar", .indigo)
                    }
                    if week.contains(where: { $0.1 > 0 }) {
                        Card {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionTitle(text: "Last 7 days", symbol: "calendar")
                                HStack(alignment: .bottom, spacing: 10) {
                                    ForEach(week, id: \.0) { d, t, dis in
                                        VStack(spacing: 4) {
                                            ZStack(alignment: .bottom) {
                                                RoundedRectangle(cornerRadius: 5).fill(Color.cyan.opacity(0.5))
                                                    .frame(height: max(2, 140 * CGFloat(t) / CGFloat(maxDay)))
                                                RoundedRectangle(cornerRadius: 5).fill(Color.red)
                                                    .frame(height: t > 0 ? 140 * CGFloat(dis) / CGFloat(maxDay) : 0)
                                            }
                                            .frame(height: 140, alignment: .bottom)
                                            Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.app(.caption2)).foregroundStyle(.secondary)
                                            Text(t > 0 ? durationString(seconds: t) : "").font(.app(.caption2))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .help("\(durationString(seconds: t)) (\(durationString(seconds: dis)) distracting)")
                                    }
                                }
                            }
                        }
                    }
                    if !todayApps.isEmpty {
                        Card {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline) {
                                    SectionTitle(text: "Today by app", symbol: "list.bullet")
                                    Text("click one to mark it distracting").font(.app(.caption)).foregroundStyle(.secondary)
                                }
                                ForEach(todayApps.prefix(12), id: \.name) { a in
                                    let dis = screenTime.isDistracting(a.name)
                                    Button { toggleDistracting(a.name) } label: {
                                        HStack(spacing: 10) {
                                            Text(a.name).lineLimit(1).frame(width: 170, alignment: .leading)
                                            GeometryReader { g in
                                                ZStack(alignment: .leading) {
                                                    Capsule().fill(Color.primary.opacity(0.07))
                                                    Capsule().fill(dis ? Color.red : .cyan)
                                                        .frame(width: g.size.width * CGFloat(a.seconds) / CGFloat(max(1, todayApps[0].seconds)))
                                                }
                                            }
                                            .frame(height: 8)
                                            Text(durationString(seconds: a.seconds)).font(.app(.caption).monospacedDigit()).frame(width: 60, alignment: .trailing)
                                            Text("distracting").font(.app(.caption2)).foregroundStyle(.red).opacity(dis ? 1 : 0)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help(dis ? "Distracting: click to unmark" : "Click to mark as distracting")
                                }
                            }
                        }
                    }
                    settings
                }
                .padding(22)
                .frame(maxWidth: 980, alignment: .leading)
            }
        }
    }

    private func tile(_ value: String, _ label: String, _ symbol: String, _ tint: Color, over: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.app(.title3)).foregroundStyle(tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.app(.title3).bold()).monospacedDigit().foregroundStyle(over ? Color.red : .primary)
                Text(label).font(.app(.caption)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.08)))
    }

    private func toggleDistracting(_ app: String) {
        var list = store.settings.distractingApps
        if let i = list.firstIndex(where: { $0.lowercased() == app.lowercased() }) { list.remove(at: i) } else { list.append(app) }
        store.settings.distractingApps = list
    }

    private var runningApps: [String] {
        let names = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        return Array(Set(names)).filter { n in !store.settings.distractingApps.contains { $0.lowercased() == n.lowercased() } && !["Ostinary", "Cadence"].contains(n) }.sorted()
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Focus settings", symbol: "slider.horizontal.3")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    limitPicker("Daily screen-time limit", $store.settings.screenLimitMinutes, note: "Ostinary nudges you once you go past it.")
                    limitPicker("Daily limit for distracting apps", $store.settings.distractingLimitMinutes)
                    Divider()
                    Text("Distracting apps").font(.app(.callout).weight(.medium))
                    Text("During a focus session, Ostinary reminds you when one of these comes to the front, and time spent in them lowers your focus score.")
                        .font(.app(.caption)).foregroundStyle(.secondary)
                    FlowRow(store.settings.distractingApps.map { app in
                        AnyView(HStack(spacing: 4) {
                            Text(app)
                            Button { toggleDistracting(app) } label: { Image(systemName: "xmark").font(.app(.caption2)) }.buttonStyle(.borderless)
                        }
                        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 3)
                        .background(Capsule().fill(Color.red.opacity(0.12))))
                    })
                    HStack {
                        TextField("App name, e.g. YouTube", text: $newApp).frame(width: 220).onSubmit(addApp)
                        Button("Add", action: addApp).disabled(newApp.trimmingCharacters(in: .whitespaces).isEmpty)
                        Menu("From open apps") {
                            ForEach(runningApps, id: \.self) { n in Button(n) { toggleDistracting(n) } }
                        }
                        .fixedSize()
                    }
                }
            }
        }
    }

    private func addApp() {
        let a = newApp.trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty else { return }
        if !store.settings.distractingApps.contains(where: { $0.lowercased() == a.lowercased() }) { store.settings.distractingApps.append(a) }
        newApp = ""
    }

    private func limitPicker(_ title: String, _ value: Binding<Int>, note: String? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let note { Text(note).font(.app(.caption)).foregroundStyle(.secondary) }
            }
            Spacer()
            Picker("", selection: value) {
                ForEach([0, 30, 60, 90, 120, 180, 240, 360, 480], id: \.self) { m in
                    Text(m == 0 ? "Off" : durationString(seconds: m * 60)).tag(m)
                }
            }
            .labelsHidden().fixedSize()
        }
    }
}

/// The length buttons (your saved lengths) plus a box to type any length, which you can save as a button.
/// Right-click a button to remove it.
struct FocusLengthPicker: View {
    @EnvironmentObject private var store: Store
    @Binding var minutes: Int
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        let lengths = store.settings.focusLengths
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(lengths, id: \.self) { m in
                    Button(Focus.label(m)) { minutes = m }
                        .buttonStyle(.bordered).tint(minutes == m ? .accentColor : nil)
                        .contextMenu {
                            Button("Remove \(Focus.label(m))", role: .destructive) {
                                store.settings.focusLengths.removeAll { $0 == m }
                            }
                        }
                }
                Divider().frame(height: 18)
                TextField("Minutes", text: $text)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 54)
                    .focused($typing)
                    .help("Any length, in minutes")
                    .onChange(of: text) { _, t in if let v = Int(t.filter(\.isNumber)), v > 0 { minutes = Focus.clamp(v) } }
                    .onChange(of: typing) { _, on in if !on { text = String(minutes) } }
                    .onSubmit { text = String(minutes) }
                Stepper("min", value: $minutes, in: 1...Focus.maxMinutes, step: 5).fixedSize()
                if !lengths.contains(minutes) {
                    Button { store.settings.focusLengths = Focus.normalized(lengths + [minutes]) } label: {
                        Label("Save \(Focus.label(minutes))", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .disabled(lengths.count >= 8)
                    .help(lengths.count >= 8 ? "You can keep up to 8 lengths. Right-click one to remove it." : "Add \(Focus.label(minutes)) to the length buttons")
                }
            }
            Text("Type a length of up to \(Focus.maxMinutes / 60) hours. Saving a length adds it as a button, and right-clicking a button removes it.")
                .font(.app(.caption)).foregroundStyle(.secondary)
        }
        .onAppear { text = String(minutes) }
        .onChange(of: minutes) { _, m in if Int(text) != m { text = String(m) } }
    }
}

/// A way to start a quick session: one click and it's on.
struct QuickCard: View {
    let medium: FocusMedium
    let detail: String
    let start: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: start) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: medium.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.14)))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Start: \(medium.title.lowercased())").fontWeight(.semibold)
                    Text(detail).font(.app(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(hovering ? Theme.accent.opacity(0.08) : .clear))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(hovering ? Theme.accent : Color.primary.opacity(0.14)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A task you can start working on (Focus › Work): one click and it's on.
struct WorkPickRow: View {
    let occ: Occurrence
    let start: () -> Void
    @State private var hovering = false
    var body: some View {
        let t = occ.task
        Button(action: start) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(t.color.color).frame(width: 3, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).lineLimit(1)
                    HStack(spacing: 8) {
                        if t.isBonus { Label("+\(Bonus.points) · \(t.bonusSummary)", systemImage: "star.fill").foregroundStyle(.yellow) }
                        if let p = t.priorityLevel { Text(p.title).fontWeight(.semibold).foregroundStyle(p.color).help(p.detail) }
                        if let h = t.hardnessLevel { HardnessMeter(level: h, height: 9) }
                        if occ.progressLabel != nil { TimesTag(occ: occ) }
                        if let m = t.typicalMinutes { Label("usually \(TaskStats.format(m))\(occ.times > 1 ? " each" : "")", systemImage: "stopwatch") }
                        if occ.isOverdue { Text("Overdue").foregroundStyle(.red) } else if t.isPastDue { Text("Past due").foregroundStyle(.red) }
                        if let s = occ.start { Label(timeString(s), systemImage: "clock") }
                    }
                    .font(.app(.caption)).foregroundStyle(.secondary).labelStyle(CompactLabelStyle())
                }
                Spacer()
                Label("Work on this", systemImage: "play.fill").font(.app(.callout).weight(.medium))
                    .foregroundStyle(hovering ? Color.accentColor : .secondary)
            }
            .padding(.vertical, 7).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(hovering ? Color.accentColor.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Start working on “\(t.title)” now")
    }
}

/// A bonus task during a sprint: tick it each time you do it (up to its limit); the reflection comes at the end.
struct BonusTickRow: View {
    @EnvironmentObject private var focus: FocusEngine
    let occ: Occurrence
    var body: some View {
        let t = occ.task
        let n = focus.bonusDone(t.id)
        let ticked = focus.bonusTicks.filter { $0 == t.id }.count
        let can = focus.canTickBonus(t)
        HStack(spacing: 10) {
            Button { focus.tickBonus(t) } label: {
                Image(systemName: n > 0 ? "star.fill" : "star").font(.system(size: 17)).foregroundStyle(n > 0 ? Color.yellow : .secondary)
            }
            .buttonStyle(.plain).disabled(!can)
            .help(can ? (n > 0 ? "Did it again" : "Did it: +\(Bonus.points) points") : "That's its limit")
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).foregroundStyle(n > 0 && !can ? .secondary : .primary)
                Text(t.bonusLeft.map { $0 == 0 ? "used up" : "\($0) left" } ?? "no limit").font(.app(.caption)).foregroundStyle(.secondary)
            }
            Spacer()
            if n > 0 {
                Text("×\(n)  +\(n * Bonus.points)").font(.app(.callout).monospacedDigit().weight(.semibold)).foregroundStyle(.yellow)
            }
            if ticked > 0 {
                Button { focus.untickBonus(t.id) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help("Take one back")
            }
            if can && n > 0 {
                Button { focus.tickBonus(t) } label: { Image(systemName: "plus.circle") }
                    .buttonStyle(.borderless).help("Did it again")
            }
        }
        .padding(.vertical, 6)
    }
}
