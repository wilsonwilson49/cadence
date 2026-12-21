import SwiftUI

// MARK: - Layout helpers

struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.heading(25))
                if let subtitle { Text(subtitle).font(.app(.callout)).foregroundStyle(.secondary) }
            }
            Spacer()
            trailing
        }
        .padding(.top, 16)
        .padding(.bottom, 8)
        .padding(.horizontal, 22)
        .padding(.bottom, 4)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct SectionTitle: View {
    let text: String
    var symbol: String?
    var count: Int?
    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).foregroundStyle(.secondary) }
            Text(text).font(Theme.heading(15, .semibold))
            if let count { Text("\(count)").font(.app(.caption).weight(.semibold)).monospacedDigit().padding(.horizontal, 7).padding(.vertical, 1)
                .background(Capsule().fill(Color.secondary.opacity(0.15))) }
            Spacer()
        }
        .padding(.bottom, 2)
    }
}

struct ProgressRing: View {
    let done: Int
    let total: Int
    /// What the partly done tasks add up to: it moves the ring, not the counts.
    var part = 0.0
    var size: CGFloat = 56
    var lineWidth: CGFloat = 7
    /// Show what's left instead: the ring starts full and empties as things get checked off.
    var showsLeft = false

    private var left: Int { max(0, total - done) }
    var fraction: Double {
        if showsLeft { return total == 0 ? 0 : max(0, Double(left) - part) / Double(total) }
        return total == 0 ? 1 : min(1, (Double(done) + part) / Double(total))
    }

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.18), lineWidth: lineWidth)
            Circle().trim(from: 0, to: fraction)
                .stroke(!showsLeft && fraction >= 1 ? Color.green : Color.accentColor,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(duration: 0.5), value: fraction)
            if showsLeft && total > 0 && left == 0 {
                Image(systemName: "checkmark").font(.system(size: size * 0.34, weight: .bold)).foregroundStyle(.green)
            } else if size >= 44 {
                if showsLeft && total > 0 {
                    VStack(spacing: -2) {
                        Text("\(left)").font(.system(size: size * 0.3, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("left").font(.system(size: size * 0.13, weight: .medium)).foregroundStyle(.secondary)
                    }
                } else {
                    Text(total == 0 ? "–" : "\(done)/\(total)")
                        .font(.system(size: size * 0.24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
        }
        .frame(width: size, height: size)
        .help(total == 0 ? "" : showsLeft ? "\(left) of \(total) left" : "\(done) of \(total) done")
    }
}

/// The two ways today's ring can show progress, for menus and Settings.
struct RingModePicker: View {
    @EnvironmentObject private var store: Store
    var body: some View {
        Picker("Today's ring shows", selection: $store.settings.ringShowsLeft) {
            Text("What's left (starts full, empties as you go)").tag(true)
            Text("What's done (fills up as you go)").tag(false)
        }
    }
}

func setBinding<T: Hashable>(_ set: Binding<Set<T>>, _ value: T) -> Binding<Bool> {
    Binding(get: { set.wrappedValue.contains(value) },
            set: { on in if on { set.wrappedValue.insert(value) } else { set.wrappedValue.remove(value) } })
}

struct ChannelToggles: View {
    @Binding var channels: Set<AlertChannel>
    var showDetail = false
    var body: some View {
        ForEach(AlertChannel.allCases) { ch in
            Toggle(isOn: setBinding($channels, ch)) {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ch.label)
                        if showDetail { Text(ch.detail).font(.app(.caption)).foregroundStyle(.secondary) }
                    }
                } icon: { Image(systemName: ch.symbol) }
            }
        }
    }
}

// MARK: - Checklist rows

struct CheckButton: View {
    let done: Bool
    let color: Color
    /// Partly done: how far the outline is filled (0 to 1).
    var part = 0.0
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: done ? "checkmark.circle.fill" : (hovering ? "checkmark.circle" : "circle"))
                .font(.system(size: 19))
                .foregroundStyle(done ? color : Color.secondary)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: done)
                .overlay { if part > 0 && !done { PartArc(fraction: part, color: color, size: 19) } }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(done ? "Mark as not done" : "Check it off (you write a short reflection first)")
    }
}

/// The X box next to the check: "didn't do it / couldn't", answered with a reflection on why.
struct MissButton: View {
    let missed: Bool
    var dimmed = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .fill(missed ? Color.red : .clear)
                .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(missed || hovering ? Color.red : Color.secondary.opacity(0.7), lineWidth: 1.5))
                .overlay(Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(missed ? Color.white : hovering ? Color.red : .clear))
                .frame(width: 17, height: 17)
                .scaleEffect(hovering ? 1.08 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.spring(duration: 0.25), value: missed)
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.35 : 1)
        .onHover { hovering = $0 }
        .help(missed ? "Undo “didn't do it”" : "Mark it as not done (you write a short reflection on why)")
    }
}

struct ChecklistRow: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    let occ: Occurrence
    var compact = false
    var showDate = false
    /// On its own list's page: no list chip, and a habit shows its streak.
    var inList = false
    /// Defaults to the main-window behaviour (reflection sheet).
    var onToggle: ((Occurrence) -> Void)?
    var onMiss: ((Occurrence) -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            CheckButton(done: occ.isDone, color: occ.task.color.color, part: occ.isResolved ? 0 : occ.partFraction) {
                if let onToggle { onToggle(occ) } else { model.toggle(occ) }
            }
            if occ.task.isBonus {
                // Optional: there's nothing to miss, so no X box.
                Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(.yellow).frame(width: 18)
                    .help("Bonus task. It is optional, and finishing it during a focus session gives +\(Bonus.points) points.")
            } else if occ.task.isOptional && !occ.isMissed {
                // Optional: not doing it is fine, so there's no X box.
                Color.clear.frame(width: 17, height: 17)
            } else {
                MissButton(missed: occ.isMissed, dimmed: occ.isDone) {
                    if let onMiss { onMiss(occ) } else { model.toggleMissed(occ) }
                }
            }
            if !compact {
                RoundedRectangle(cornerRadius: 2).fill(occ.task.color.color).frame(width: 3, height: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(occ.task.title)
                    .strikethrough(occ.isResolved, color: occ.isMissed ? .red : nil)
                    .foregroundStyle(occ.isResolved ? .secondary : .primary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if occ.isMissed { Text("Didn't do it").foregroundStyle(.red).fontWeight(.semibold) }
                    if showDate || occ.isOverdue {
                        Text(occ.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                            .foregroundStyle(occ.isOverdue ? .red : .secondary)
                    }
                    if occ.task.isBonus {
                        // "2× today" only when the round is longer than today (otherwise the summary already says it).
                        let today = occ.task.bonusKeys(on: occ.day).count
                        let showToday = today > 0 && !occ.isDone && today != occ.task.bonusRoundKeys(on: occ.day).count
                        Label("Bonus · \(occ.task.bonusSummary(on: occ.day))\(showToday ? " · \(today)× today" : "")", systemImage: "star")
                        if let r = occ.task.bonusRepeatSummary, !compact { Label(r, systemImage: "repeat").lineLimit(1) }
                        if occ.isDone, let next = occ.task.bonusNextRound(after: occ.day), !compact {
                            Text("back \(next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))")
                        }
                        if !compact && !occ.isDone { Text("+\(Bonus.points) in focus").foregroundStyle(.yellow) }
                    } else if let s = occ.start {
                        Label(timeString(s), systemImage: "clock")
                    } else if !compact {
                        Label("Any time", systemImage: "sun.horizon")
                    }
                    if occ.progressLabel != nil { TimesTag(occ: occ) }
                    if occ.task.isNoDeadline && !occ.task.isUrgent && !occ.task.isSilent && !occ.isResolved && !compact {
                        let next = occ.task.fadingReminderDay(from: Date())
                        Label(next.isToday ? "reminds you today" : "next reminder \(next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))", systemImage: "bell")
                            .help("Reminders for a task with no deadline come every day at first, about once a week after a month, and less often after that.")
                    }
                    if occ.task.isOptional && !compact { Label("Optional", systemImage: "circle.dashed").help("Not counted in today's progress, and nothing is recorded if it isn't done.") }
                    // (An ordinary task on its own day needs no label; from the next day it says since when it's been on the list.)
                    if occ.isOngoing && !compact && !occ.isResolved {
                        Label(occ.task.carryLabel(on: occ.day), systemImage: "flame").lineLimit(1)
                    }
                    if let plan = occ.task.planSummary, !compact, !occ.task.isBonus, !occ.task.isDayTask {
                        Label(plan, systemImage: occ.task.isUntilDone ? "flame" : "repeat").lineLimit(1)
                    }
                    if let trigger = occ.task.after.flatMap(store.task) {
                        Label("after \(trigger.title)", systemImage: "arrow.turn.down.right").lineLimit(1)
                    }
                    let next = store.followUps(of: occ.task.id)
                    if !next.isEmpty && !compact && !occ.isResolved {
                        Label("then \(next.map(\.title).joined(separator: ", "))", systemImage: "arrow.turn.down.right").lineLimit(1)
                            .help("Comes up when this is checked off")
                    }
                    if let p = occ.task.priorityLevel, !occ.isResolved {
                        Text(p.title).fontWeight(.semibold).foregroundStyle(p.color)
                            .help(p.detail)
                    }
                    if let h = occ.task.hardnessLevel {
                        HardnessMeter(level: h, height: 9).help("Hardness \(h) of 5: \(Hardness.title(h))")
                    }
                    if occ.isDone, occ.times == 1, let m = occ.task.timeTaken?[occ.key] {
                        Label("took \(TaskStats.format(m))", systemImage: "stopwatch")
                    } else if !occ.isResolved, let m = occ.task.typicalMinutes, !compact {
                        Label("usually \(TaskStats.format(m))\(occ.times > 1 ? " each" : "")", systemImage: "stopwatch")
                            .help(TaskStatsText.typical(occ.task) ?? "")
                    }
                    if occ.task.nagLevel != .normal && !occ.isResolved {
                        Label(occ.task.nagLevel.title, systemImage: occ.task.nagLevel.symbol)
                            .foregroundStyle(occ.task.nagLevel == .strict ? .red : .orange)
                            .help("Reminds you repeatedly until it is checked off. \(occ.task.nagLevel.detail)")
                    }
                    if occ.task.isPastDue { Text("Past due").foregroundStyle(.red).fontWeight(.medium) }
                    if occ.isOverdue { Text("Overdue").foregroundStyle(.red).fontWeight(.medium) }
                    if !compact { ForEach(occ.task.tagList, id: \.self) { TagChip(tag: $0) } }
                    if !compact && !inList, let l = store.listOf(occ.task.id) { ListChip(list: l) }
                    if inList && occ.task.isHabit, case let n = occ.task.habitStats().streak, n > 0 { Label("\(n) in a row", systemImage: "flame") }
                    if occ.task.source == "calendly" { Label("Calendly", systemImage: "person.2") }
                    if occ.task.source == "google" { Label("Google", systemImage: "calendar") }
                    if occ.task.isSilent && !occ.task.isBonus { Image(systemName: "bell.slash").help("No notifications") }
                    if occ.task.isUrgent && occ.isUntilDone && !occ.isResolved {
                        Text("URGENT").font(.system(size: 9, weight: .heavy)).foregroundStyle(.red)
                            .padding(.horizontal, 4).padding(.vertical, 1).background(Capsule().fill(Color.red.opacity(0.14)))
                    }
                    if occ.task.hasSteps {
                        let p = occ.task.stepProgress(for: occ)
                        Label("\(p.done)/\(p.total) steps", systemImage: "checklist").foregroundStyle(p.done == p.total ? .green : .secondary)
                    }
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .labelStyle(CompactLabelStyle())
                if occ.task.hasSteps && !compact {
                    StepChecklist(occ: occ) { o in if let onToggle { onToggle(o) } else { model.toggle(o) } }
                        .padding(.top, 3)
                }
            }
            Spacer(minLength: 4)
            if occ.isResolved && store.reflection(for: occ, missed: occ.isMissed) != nil {
                Image(systemName: "text.quote").foregroundStyle(.secondary).help("Reflection saved")
            }
        }
        .padding(.vertical, compact ? 3 : 6)
        .contentShape(Rectangle())
        // Double-click opens the editor (not in the check-in, which handles its own rows).
        .onTapGesture(count: 2) { if onToggle == nil { model.edit(occ.task) } }
        .contextMenu { OccurrenceMenu(occ: occ) }
    }
}

/// A habit's steps for one occurrence: tick them off as you go. Ticking the last one opens the check-off.
struct StepChecklist: View {
    @EnvironmentObject private var store: Store
    let occ: Occurrence
    var onAllDone: (Occurrence) -> Void

    var body: some View {
        let t = store.task(occ.task.id) ?? occ.task
        let o = Occurrence(task: t, day: occ.day)
        let done = t.stepsDone(for: o)
        VStack(alignment: .leading, spacing: 3) {
            ForEach(t.habitSteps) { s in
                let on = done.contains(s.id)
                Button { if store.toggleStep(o, s.id) { onAllDone(o) } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: on ? "checkmark.square.fill" : "square")
                            .foregroundStyle(on ? t.color.color : .secondary)
                        Text(s.title).strikethrough(on).foregroundStyle(on ? .secondary : .primary).lineLimit(1)
                    }
                    .font(.app(.callout))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(o.isResolved)
                .help(o.isResolved ? "" : on ? "Untick" : "Tick this step")
            }
        }
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.imageScale(.small); configuration.title }
    }
}

struct OccurrenceMenu: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    let occ: Occurrence

    var body: some View {
        if occ.isUntilDone && !occ.task.isOptional {
            Button(occ.task.isUrgent ? "Not urgent (back to due later)" : "Mark urgent (on today's list)") { store.setUrgent(occ.task.id, !occ.task.isUrgent) }
            Divider()
        }
        if occ.isDone {
            Button(occ.times > 1 ? "Take back the last time" : "Mark as not done") { store.uncomplete(occ) }
        } else {
            Button(occ.times > 1 ? "Check off one with a reflection…" : "Complete with reflection…") { model.beginReflection(occ) }
            if occ.times > 1 && occ.unitsDone > 0 { Button("Take back the last one") { store.takeBack(occ) } }
            if !occ.isResolved && occ.task.canDoPart {
                Button("Did part of it…") { model.beginReflection(occ, part: true) }
                if occ.partDone > 0 { Button("Take back the last part") { store.takeBackPart(occ) } }
            }
            if !occ.isResolved && occ.task.canMove {
                Button("Move to tomorrow") { store.move(occ, to: Date().startOfDay.adding(days: 1)) }
                Button("Move to next week") { store.move(occ, to: PlanTask.nextWeekStart()) }
            }
            if !occ.isResolved && !occ.isEvent {
                Button("Work on this now") { model.workOn(occ) }
                Button("Add a task that follows this one…") {
                    model.editingTask = PlanTask(title: "", startDate: Date().startOfDay, after: occ.task.id).withDefaults(store.settings)
                    model.windows.showMain()
                }
            }
        }
        if occ.task.isBonus {
            if !occ.isDone, !occ.task.bonusKeys(on: occ.day).isEmpty {
                Button("Take back the last check-off today") { store.undoBonus(occ.task.id, on: occ.day) }
            }
        } else if occ.isMissed {
            Button("Undo “didn't do it”") { store.unmiss(occ) }
        } else if !occ.isDone && !occ.task.isOptional {
            Button("Didn't do it… (reflect on why)") { model.beginReflection(occ, missed: true) }
        }
        if !occ.isEvent && !occ.task.isBonus && !occ.task.isHabit {
            Button(occ.task.isOptional ? "Make it required" : "Make it optional") { store.setOptional(occ.task.id, !occ.task.isOptional) }
        }
        Button("Edit task…") { model.edit(occ.task) }
        if occ.task.recurrence.isRepeating && !occ.task.isUntilDone && !occ.task.isBonus {
            Button("Skip this occurrence") { store.skip(occ) }
        }
        Divider()
        DeleteMenu(occ: occ)
    }
}

/// Delete for any checklist or calendar item. A repeating one asks: only this one, this and later ones, or all.
struct DeleteMenu: View {
    @EnvironmentObject private var store: Store
    let occ: Occurrence
    var after: () -> Void = {}

    var body: some View {
        let t = occ.task, verb = t.isImported ? "Hide" : "Delete"
        if t.recurrence.isRepeating && !t.isBonus {
            let day = (t.isUntilDone ? t.currentRepStart(on: occ.day) : nil) ?? occ.day
            Menu("\(verb)…") {
                Button("Only this one (\(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())))") {
                    store.delete(occ, scope: .one); after()
                }
                Button("This one and all later ones") { store.delete(occ, scope: .fromHere); after() }
                Divider()
                Button("All of them, past and future", role: .destructive) { store.delete(occ, scope: .all); after() }
            }
        } else {
            Button(verb, role: .destructive) { store.delete(occ, scope: .all); after() }
        }
    }
}

// MARK: - Reflection form

/// "#school": opens the To-Do list on that tag.
struct TagChip: View {
    @EnvironmentObject private var model: AppModel
    let tag: String
    var body: some View {
        Button { model.todoTag = tag; model.screen = .todo } label: {
            Text("#\(tag)").foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
        }
        .buttonStyle(.plain).help("Tasks tagged #\(tag)")
    }
}

/// The list a task is in: opens it on the To-Do List screen.
struct ListChip: View {
    @EnvironmentObject private var model: AppModel
    let list: TaskList
    var body: some View {
        Button { model.openList(list.id) } label: {
            HStack(spacing: 4) {
                Circle().fill(list.color.color).frame(width: 6, height: 6)
                Text(list.title.isEmpty ? "Untitled list" : list.title)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(Color.secondary.opacity(0.16)))
        }
        .buttonStyle(.plain).help("Open the list “\(list.title)”")
    }
}

/// "3 of 5": how many of a task's several times are done; "12 of 24 problems" or "40%" for one that is partly done.
struct TimesTag: View {
    let occ: Occurrence
    var body: some View {
        let on = occ.unitsDone > 0 || occ.partDone > 0
        Text(occ.progressLabel ?? "").monospacedDigit().fontWeight(.semibold).lineLimit(1)
            .foregroundStyle(on ? Color.accentColor : .secondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(on ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.18)))
            .help(occ.progressHelp)
    }
}

struct ReflectionForm: View {
    let occurrence: Occurrence
    let minWords: Int
    /// "Didn't do it": asks why it didn't happen instead of how it went.
    var missed = false
    /// Pre-filled "how long it took" (e.g. the length of the work session).
    var initialMinutes: Int?
    /// The way out: "Cancel" in the sheet, "I didn't finish it" on the focus wall.
    var cancelTitle = "Cancel"
    /// Opens on "Part of it" (for something that can be done in parts).
    var startsOnPart = false
    /// The reflections (several for a task done several times), how long it took if you wrote that down (never
    /// for "didn't do it"), and how much is done if it's only part of it.
    let onSubmit: ([String], Int?, PartAnswer?) -> Void
    let onCancel: () -> Void

    /// One box for each time checked off now; `spare` keeps what was typed in a box that's taken away.
    @State private var texts = [""]
    @State private var spare: [String] = []
    @State private var taken = ""
    @State private var part = PartDraft()
    @State private var checking = false
    @State private var aiProblem: String?
    @FocusState private var focused: Int?

    private static let prompts = [
        "What went well, and why?",
        "What got in the way or felt harder than expected?",
        "What will you do differently next time?",
        "How did this move you toward a bigger goal?",
        "What did you learn about how you work?",
    ]
    private static let missedPrompts = [
        "What got in the way?",
        "Was it in your control, or not?",
        "What would make it happen next time?",
        "Was it still the right thing to plan, or should it change?",
        "How do you feel about skipping it?",
    ]

    private var counts: [Int] { texts.map(countWords) }
    private var written: Int { counts.filter { $0 >= minWords }.count }
    private var enough: Bool { written == texts.count }
    private var ready: Bool { enough && (missed || TimeTakenField.isValid(taken)) && (!part.on || part.answer != nil) }
    private var canPart: Bool { !missed && occurrence.task.canDoPart }
    /// Saves progress rather than checking it off.
    private var savesPart: Bool { part.on && !part.isAll }
    private var several: Bool { occurrence.times > 1 && !missed }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: missed ? "xmark" : "text.quote")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(missed ? Color.red : occurrence.task.color.color))
                VStack(alignment: .leading, spacing: 2) {
                    Text(missed ? "Why didn't it happen?" : several ? "Reflect to check off" : part.on ? "Reflect on this part" : "Reflect to complete").font(.app(.title3).bold())
                    Text("\(occurrence.task.title) · \(occurrence.times > 1 ? "\(occurrence.unitsDone) of \(occurrence.times) done" : occurrence.partDone > 0 ? "\(occurrence.task.partLabel(occurrence.partDone)) done" : occurrence.day.formatted(.dateTime.weekday(.wide).month().day()))")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if canPart {
                Picker("How much of it you did", selection: $part.on) {
                    Text("All of it").tag(false)
                    Text("Part of it").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                if part.on {
                    PartPicker(occ: occurrence, draft: $part)
                        .padding(12)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(missed ? "Write at least \(minWords) words about why you didn't or couldn't do it. It is marked as not done rather than failed, and the reflection is for learning what got in the way. Some prompts:"
                            : several ? "Write at least \(minWords) words about each one. They are kept together as one entry. Some prompts:"
                            : part.on ? "Write at least \(minWords) words about this part. The rest stays on your list, and the reflections on each part are kept together as one entry. Some prompts:"
                            : "Write at least \(minWords) words before checking this off.\(occurrence.partDone > 0 ? " It joins what you wrote about the parts before it." : "") Some prompts:")
                    .font(.app(.callout))
                ForEach(promptsFor(occurrence), id: \.self) { p in
                    Label(p, systemImage: "circle.fill").labelStyle(BulletLabelStyle())
                        .font(.app(.callout)).foregroundStyle(.secondary)
                }
            }

            if several && occurrence.unitsLeft > 1 {
                HStack(spacing: 8) {
                    Text("How many did you do?").fontWeight(.medium)
                    Button { remove() } label: { Image(systemName: "minus").frame(width: 14, height: 14) }.disabled(texts.count <= 1).help("One less")
                    Text("\(texts.count)").monospacedDigit().fontWeight(.semibold).frame(minWidth: 18)
                    Button { add() } label: { Image(systemName: "plus").frame(width: 14, height: 14) }.disabled(texts.count >= occurrence.unitsLeft).help("One more")
                    Text("of the \(occurrence.unitsLeft) left").foregroundStyle(.secondary)
                }
            }
            if texts.count > 2 {
                ScrollViewReader { proxy in
                    ScrollView { boxes }
                        .frame(height: 360)
                        .onChange(of: texts.count) { _, n in withAnimation { proxy.scrollTo(n - 1, anchor: .bottom) } }
                }
            } else { boxes }

            if !missed {
                TimeTakenField(task: occurrence.task, text: $taken, several: texts.count, isPart: part.on || occurrence.partDone > 0,
                               minutesBefore: occurrence.task.partMinutes(on: occurrence.day)).font(.app(.callout))
            }
            if let aiProblem {
                Label(aiProblem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.app(.callout))
            }

            HStack(spacing: 10) {
                ProgressView(value: Double(counts.reduce(0) { $0 + min($1, minWords) }), total: Double(max(1, minWords * texts.count)))
                    .frame(width: 110)
                    .tint(ready ? .green : .accentColor)
                Text(texts.count == 1 ? "\(counts[0]) / \(minWords) words" : "\(written) of \(texts.count) written (\(minWords) words each)")
                    .monospacedDigit()
                    .foregroundStyle(ready ? .green : .secondary)
                Spacer()
                if checking { ProgressView().controlSize(.small); Text("Checking…").foregroundStyle(.secondary) }
                Button(cancelTitle, role: .cancel, action: onCancel)
                    .keyboardShortcut(cancelTitle == "Cancel" ? .cancelAction : nil)
                Button {
                    submit()
                } label: {
                    Label(missed ? "Submit & mark not done" : several && texts.count < occurrence.unitsLeft ? "Submit & check off \(texts.count)" : savesPart ? "Submit & save progress" : "Submit & complete",
                          systemImage: missed ? "xmark" : "checkmark")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .tint(missed ? .red : .accentColor)
                .disabled(!ready || checking)
                .help(ready ? "⌘↩ to submit" : !enough ? wordsNeeded : part.on && part.answer == nil ? "Write how much is done" : "The time taken is not a length. Enter something like 45 or 1:30, or clear it.")
            }
        }
        .padding(22)
        .frame(width: cancelTitle == "Cancel" ? 540 : 600)
        .onAppear {
            if let m = initialMinutes, taken.isEmpty { taken = "\(m)" }
            if canPart { part = PartDraft(occurrence, on: startsOnPart) }
            DispatchQueue.main.async { focused = 0 }
        }
    }

    private var wordsNeeded: String {
        let missing = counts.map { max(0, minWords - $0) }.max() ?? 0
        return "Write \(missing) more word\(missing == 1 ? "" : "s")"
    }
    private func add() { texts.append(spare.popLast() ?? ""); focused = texts.count - 1 }
    private func remove() { spare.append(texts.removeLast()); focused = texts.count - 1 }

    private var boxes: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(texts.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    if several {
                        Text("\(occurrence.unitsDone + i + 1) of \(occurrence.times)").font(.app(.caption).weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    box(i)
                }
                .id(i)
            }
        }
    }

    private func box(_ i: Int) -> some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: Binding(get: { texts.indices.contains(i) ? texts[i] : "" }, set: { if texts.indices.contains(i) { texts[i] = $0 } }))
                .font(.app(.body))
                .scrollContentBackground(.hidden)
                .padding(8)
                .focused($focused, equals: i)
            if texts.indices.contains(i), texts[i].isEmpty {
                Text(missed ? "What happened?" : several ? "How did this one go?" : part.on ? "How did this part go?" : "How did it go?")
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
        .frame(minHeight: several ? 96 : 170)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused == i ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.12)))
    }

    /// With Settings › AI check on, Gemini reads each one first; filler is sent back with a note.
    private func submit() {
        let all = texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let minutes = missed ? nil : TaskStats.parseMinutes(taken), answer = part.on ? part.answer : nil
        guard AICheck.enabled else { onSubmit(all, minutes, answer); return }
        checking = true; aiProblem = nil
        let about = missed ? "Why “\(occurrence.task.title)” didn't get done" : savesPart ? "A part of “\(occurrence.task.title)”" : "Checking off “\(occurrence.task.title)”"
        Task {
            var problem: String?
            for (i, t) in all.enumerated() {
                let unit = "\(occurrence.unitsDone + i + 1) of \(occurrence.times)"
                let v = await AICheck.check(t, about: several ? "\(about) (\(unit))" : about)
                if !v.genuine { problem = all.count > 1 ? "\(unit): \(v.reason)" : v.reason; break }
            }
            checking = false
            if let problem { aiProblem = problem } else { onSubmit(all, minutes, answer) }
        }
    }

    /// Stable per task, so the prompts don't jump around while typing.
    private func promptsFor(_ occ: Occurrence) -> [String] {
        let seed = abs(occ.task.id.hashValue ^ occ.key.hashValue)
        let pool = missed ? Self.missedPrompts : part.on ? partPrompts : Self.prompts
        let start = seed % pool.count
        return (0..<3).map { pool[(start + $0) % pool.count] }
    }
}

struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.font(.system(size: 4)).alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 4 }
            configuration.title
        }
    }
}

// MARK: - Calendar items (tasks + Google events)

enum CalendarItem: Identifiable, Hashable {
    case task(Occurrence)
    case google(GoogleEvent)

    var id: String {
        switch self {
        case .task(let o): return "t|" + o.id
        case .google(let e): return "g|" + e.id
        }
    }
    var title: String {
        switch self {
        case .task(let o): return o.task.title
        case .google(let e): return e.title
        }
    }
    var occID: String? { if case .task(let o) = self { return o.id }; return nil }
    var isUntilDone: Bool { if case .task(let o) = self { return o.isOngoing && !o.isResolved }; return false }
    var start: Date? {
        switch self {
        case .task(let o): return o.start
        case .google(let e): return e.isAllDay ? nil : e.start
        }
    }
    var end: Date? {
        switch self {
        case .task(let o): return o.end
        case .google(let e): return e.isAllDay ? nil : e.end
        }
    }
    var color: Color {
        switch self {
        case .task(let o): return o.task.color.color
        case .google(let e): return e.color
        }
    }
    var isMissed: Bool {
        if case .task(let o) = self { return o.isMissed }
        return false
    }
    var isDone: Bool {
        if case .task(let o) = self { return o.isDone }
        return false
    }
    var isGoogle: Bool {
        if case .google = self { return true }
        return false
    }
    /// Closed items block their time; open ones are just for info.
    var isBusy: Bool {
        switch self {
        case .task(let o): return o.isBusy
        case .google(let e): return !e.transparent
        }
    }
    /// Shown as an event (Google event or a Cadence event): no checkbox, calendar styling.
    var isCalendarEvent: Bool {
        if case .task(let o) = self { return o.isEvent }
        return true
    }
}

/// Popover shown when clicking an item on the week or month calendar.
struct ItemDetail: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    let item: CalendarItem
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(item.color).frame(width: 10, height: 10)
                Text(item.title).font(.app(.headline)).lineLimit(2)
            }
            switch item {
            case .task(let occ) where occ.isEvent:
                VStack(alignment: .leading, spacing: 4) {
                    Label(occ.day.formatted(.dateTime.weekday(.wide).month().day()), systemImage: "calendar")
                    if let s = occ.start, let e = occ.end {
                        Label("\(timeString(s)) – \(timeString(e))", systemImage: "clock")
                    } else {
                        Label("All day", systemImage: "sun.horizon")
                    }
                    if let plan = occ.task.planSummary {
                        Label(plan, systemImage: "repeat")
                    }
                    if !occ.task.notes.isEmpty { Text(occ.task.notes).foregroundStyle(.secondary).padding(.top, 2) }
                    Text("\(occ.task.source == "calendly" ? "From Calendly" : occ.task.source == "google" ? "From Google Calendar" : "Event") · \(occ.task.isSilent ? "no reminders" : "reminds you") · not on your checklist")
                        .font(.app(.caption)).foregroundStyle(.secondary).padding(.top, 2)
                }
                .font(.app(.callout))
                HStack {
                    if let u = occ.task.externalURL.flatMap(URL.init(string:)) { Link("Open", destination: u) }
                    Button("Edit…") { dismiss(); DispatchQueue.main.async { model.edit(occ.task) } }
                    Button("Make it a task") {
                        if var t = store.task(occ.task.id) { t.kind = "task"; store.upsert(t) }
                        dismiss()
                    }
                    .help("Put it on your checklist")
                    DeleteMenu(occ: occ, after: dismiss).fixedSize()
                }
                .controlSize(.small)
            case .task(let occ):
                VStack(alignment: .leading, spacing: 4) {
                    Label(occ.day.formatted(.dateTime.weekday(.wide).month().day()), systemImage: "calendar")
                    if let s = occ.start, let e = occ.end {
                        Label("\(timeString(s)) – \(timeString(e))", systemImage: "clock")
                    } else {
                        Label("Any time", systemImage: "sun.horizon")
                    }
                    if let plan = occ.task.planSummary {
                        Label(plan, systemImage: "repeat")
                    }
                    if occ.partDone > 0 { Label("\(occ.task.partLabel(occ.partDone)) done so far", systemImage: "circle.lefthalf.filled").help(occ.progressHelp) }
                    if !occ.task.notes.isEmpty { Text(occ.task.notes).foregroundStyle(.secondary).padding(.top, 2) }
                    if let r = store.reflection(for: occ) {
                        Text("“\(r.text)”").italic().foregroundStyle(.secondary).lineLimit(4).padding(.top, 4)
                    }
                }
                .font(.app(.callout))
                HStack {
                    if occ.isDone {
                        Button("Mark not done") { store.uncomplete(occ); dismiss() }
                    } else {
                        Button("Complete…") { dismiss(); DispatchQueue.main.async { model.beginReflection(occ) } }
                            .buttonStyle(.borderedProminent)
                        if occ.task.canDoPart && !occ.isResolved {
                            Button("Did part…") { dismiss(); DispatchQueue.main.async { model.beginReflection(occ, part: true) } }
                                .help("Write down how much of it is done. The rest stays on your list.")
                        }
                    }
                    Button("Edit…") { dismiss(); DispatchQueue.main.async { model.edit(occ.task) } }
                    if occ.task.recurrence.isRepeating && !occ.task.isUntilDone {
                        Button("Skip") { store.skip(occ); dismiss() }
                    }
                    DeleteMenu(occ: occ, after: dismiss).fixedSize()
                    if occ.task.isImported {
                        Button("Make it an event") {
                            if var t = store.task(occ.task.id) { t.kind = "event"; store.upsert(t) }
                            dismiss()
                        }
                        .help("Take it off your checklist")
                    }
                }
                .controlSize(.small)
                AddDuringMenu(item: item, before: dismiss)
                    .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            case .google(let ev):
                VStack(alignment: .leading, spacing: 4) {
                    Label(ev.start.formatted(.dateTime.weekday(.wide).month().day()), systemImage: "calendar")
                    if !ev.isAllDay { Label("\(timeString(ev.start)) – \(timeString(ev.end))", systemImage: "clock") }
                    if let loc = ev.location { Label(loc, systemImage: "mappin.and.ellipse") }
                    Label("Google Calendar", systemImage: "link").foregroundStyle(.secondary)
                }
                .font(.app(.callout))
                if let link = ev.link {
                    Link("Open in Google Calendar", destination: link).controlSize(.small)
                }
                AddDuringMenu(item: item, before: dismiss)
                    .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            }
            Divider()
            QuickEdit(item: item, done: dismiss)
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }
}

/// Change the basics right in the popover: title, when, how long, and whether it blocks the time.
/// Works on Cadence items and Google events alike; synced events update in Google too.
private struct QuickEdit: View {
    @EnvironmentObject private var model: AppModel
    let item: CalendarItem
    let done: () -> Void
    @State private var title = ""
    @State private var start = Date()
    @State private var minutes = 30
    @State private var busy = false
    @State private var loaded = false
    @State private var confirmDelete = false

    private var fixedDays: Bool {
        if case .task(let o) = item { return o.task.recurrence.isRepeating || o.task.isLongTerm || o.task.isCycle }
        return false
    }
    private var original: (title: String, start: Date?, minutes: Int, busy: Bool) {
        let m = item.start.flatMap { s in item.end.map { Int($0.timeIntervalSince(s) / 60) } } ?? 30
        return (item.title, item.start, m, item.isBusy)
    }
    private var changed: Bool {
        let o = original
        return title.trimmingCharacters(in: .whitespaces) != o.title || (o.start != nil && (start != o.start || minutes != o.minutes)) || busy != o.busy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Quick edit").font(.app(.caption).weight(.semibold)).foregroundStyle(.secondary)
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).onSubmit(save)
            if item.start != nil {
                DatePicker("Starts", selection: $start, displayedComponents: fixedDays ? [.hourAndMinute] : [.date, .hourAndMinute])
                Picker("Length", selection: $minutes) {
                    ForEach(Array(Set([15, 30, 45, 60, 90, 120, 180, 240, minutes])).sorted(), id: \.self) { m in
                        Text(m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) hr" : "\(m / 60) hr \(m % 60) min").tag(m)
                    }
                }
            }
            Toggle("Blocks the time (closed)", isOn: $busy).toggleStyle(.checkbox)
            if fixedDays && item.start != nil {
                Text("It repeats, so a new time applies to every repeat.").font(.app(.caption)).foregroundStyle(.secondary)
            }
            HStack {
                if case .google(let e) = item {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("Delete “\(e.title)” from Google Calendar?", isPresented: $confirmDelete) {
                            Button("Delete event", role: .destructive) { model.deleteGoogleEvent(e); done() }
                        }
                }
                Spacer()
                Button("Save") { save() }.buttonStyle(.borderedProminent).disabled(!changed).keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .font(.app(.callout))
        .onAppear {
            guard !loaded else { return }
            let o = original
            title = o.title; start = o.start ?? Date(); minutes = o.minutes; busy = o.busy; loaded = true
        }
    }

    private func save() {
        let o = original
        let t = title.trimmingCharacters(in: .whitespaces)
        model.applyEdit(item, title: t != o.title && !t.isEmpty ? t : nil,
                        start: o.start != nil && start != o.start ? start : nil,
                        minutes: o.start != nil && minutes != o.minutes ? minutes : nil,
                        busy: busy != o.busy ? busy : nil)
        done()
    }
}

/// "Add task during this…" choices for a timed task or event.
struct AddDuringMenu: View {
    @EnvironmentObject private var model: AppModel
    let item: CalendarItem
    var before: () -> Void = {}

    var body: some View {
        if let s = item.start, let e = item.end {
            let len = e.timeIntervalSince(s)
            Menu {
                Button("At its start (\(timeString(s)))") { before(); model.newTask(at: s) }
                if len >= 30 * 60 {
                    let mid = s.addingTimeInterval(len / 2)
                    Button("Halfway through (\(timeString(mid)))") { before(); model.newTask(at: mid) }
                }
                if len >= 30 * 60 {
                    let late = e.adding(minutes: -15)
                    Button("15 min before it ends (\(timeString(late)))") { before(); model.newTask(at: late) }
                }
            } label: {
                Label("Add task during this", systemImage: "plus.square.on.square")
            }
        }
    }
}

// MARK: - Schedule (events only: Cadence events + Google events)

struct ScheduleItem: Identifiable {
    let item: CalendarItem
    let title: String
    let start: Date?
    let end: Date?
    let color: Color
    let source: String?
    let link: URL?
    let notes: String?
    var id: String { item.id }
}

@MainActor
func schedule(on day: Date, store: Store, google: GoogleCalendar) -> [ScheduleItem] {
    let own = store.events(on: day).filter { google.isShown($0.task) }.map { o in
        ScheduleItem(item: .task(o), title: o.task.title, start: o.start, end: o.end, color: o.task.color.color,
                     source: o.task.source, link: o.task.externalURL.flatMap(URL.init(string:)), notes: o.task.notes.isEmpty ? nil : o.task.notes)
    }
    let g = google.visibleEvents(on: day).map { e in
        ScheduleItem(item: .google(e), title: e.title, start: e.isAllDay ? nil : e.start, end: e.isAllDay ? nil : e.end, color: e.color,
                     source: "google", link: e.link, notes: e.location)
    }
    return (own + g).sorted {
        switch ($0.start, $1.start) {
        case let (a?, b?): return a < b
        case (nil, _?): return true
        default: return false
        }
    }
}

struct EventRow: View {
    let ev: ScheduleItem
    @State private var showing = false
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                if let s = ev.start {
                    Text(timeString(s)).font(.app(.callout).monospacedDigit())
                    if let e = ev.end { Text(timeString(e)).font(.app(.caption).monospacedDigit()).foregroundStyle(.secondary) }
                } else {
                    Text("All day").font(.app(.callout))
                }
            }
            .frame(width: 66, alignment: .leading)
            RoundedRectangle(cornerRadius: 2).fill(ev.color).frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(ev.title).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 8) {
                    if ev.source == "calendly" { Label("Calendly", systemImage: "person.2") }
                    if ev.source == "google" { Label("Google", systemImage: "calendar") }
                    if let n = ev.notes { Text(n).lineLimit(1) }
                }
                .font(.app(.caption)).foregroundStyle(.secondary).labelStyle(CompactLabelStyle())
            }
            Spacer()
            if let link = ev.link { Link(destination: link) { Image(systemName: "arrow.up.right.square") }.help("Open") }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture { showing = true }
        .popover(isPresented: $showing, arrowEdge: .trailing) { ItemDetail(item: ev.item) { showing = false } }
    }
}

/// A compact one-line chip for month cells and all-day rows.
struct ItemChip: View {
    @EnvironmentObject private var model: AppModel
    let item: CalendarItem
    @State private var showing = false

    var body: some View {
        HStack(spacing: 4) {
            if item.isUntilDone {
                Image(systemName: "flame.fill").font(.system(size: 9)).foregroundStyle(.orange)
            } else if item.isCalendarEvent {
                Image(systemName: "calendar").font(.system(size: 8, weight: .bold)).foregroundStyle(item.color)
            } else {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 8, weight: .bold)).foregroundStyle(item.color)
            }
            if let s = item.start {
                Text(timeString(s)).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize()
            }
            Text(item.title).font(.system(size: 11)).lineLimit(1)
                .strikethrough(item.isDone)
                .foregroundStyle(item.isDone ? .secondary : .primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1.5)
        .background(RoundedRectangle(cornerRadius: 4).fill(item.color.opacity(item.isCalendarEvent ? 0.10 : 0.16)))
        .overlay { if model.weekSelection[item.occID ?? ""] != nil { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 2) } }
        .reportWeekFrame(item)
        .onHover { model.weekHover(item, $0) }
        .contentShape(Rectangle())
        .onTapGesture { if !model.weekPick(item) { showing = true } }
        .popover(isPresented: $showing, arrowEdge: .trailing) { ItemDetail(item: item) { showing = false } }
    }
}

struct CalendarNav: View {
    let onPrev: () -> Void
    let onToday: () -> Void
    let onNext: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            Button(action: onPrev) { Image(systemName: "chevron.left") }.help("Previous")
            Button("Today", action: onToday)
            Button(action: onNext) { Image(systemName: "chevron.right") }.help("Next")
        }
    }
}

/// Diagonal stripes that mark "open" (just-for-info) items and Google busy times.
struct OpenStripes: View {
    var color: Color
    var opacity = 0.18
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            var x: CGFloat = -size.height
            while x < size.width {
                p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 8
            }
            ctx.stroke(p, with: .color(color.opacity(opacity)), lineWidth: 3)
        }
        .allowsHitTesting(false)
    }
}

/// The "Calendars" button on Week, Month and Booking: show or hide each calendar (synced to every device).
struct CalendarsMenu: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var google: GoogleCalendar
    @State private var open = false

    var body: some View {
        let list = google.toggleableCalendars()
        let shown = list.filter { google.isShown($0.key) }.count
        Button { open.toggle() } label: {
            Label(shown < list.count ? "Calendars \(shown)/\(list.count)" : "Calendars", systemImage: "square.stack.3d.up")
        }
        .tint(shown < list.count ? .accentColor : nil)
        .help("Show or hide calendars")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Show on Week, Month & Booking").font(.app(.caption)).foregroundStyle(.secondary)
                ForEach(list, id: \.key) { c in
                    Toggle(isOn: Binding(get: { google.isShown(c.key) }, set: { google.setShown(c.key, $0) })) {
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 3).fill(c.color).frame(width: 10, height: 10)
                            Text(c.name).lineLimit(1)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                Text("Hidden calendars don't count against your open time. Your checklist and reminders aren't affected.")
                    .font(.app(.caption2)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(width: 260)
        }
    }
}
