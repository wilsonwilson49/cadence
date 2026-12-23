import SwiftUI
import UserNotifications
import Combine

/// Cadence for iPhone: the same account, checklist, habits and focus sessions as the Mac and the web.
@main
struct CadenceMobileApp: App {
    @StateObject private var model = MobileModel.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage(AppearanceMode.key) private var appearance = AppearanceMode.dark.rawValue

    init() { Self.styleNavigationBars() }

    /// Navigation titles in the app's font (Settings › Appearance). Called again when the font changes.
    static func styleNavigationBars() {
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        let family = AppFont.family
        func font(_ size: CGFloat, bold: Bool) -> UIFont {
            if family == AppFont.system { return .systemFont(ofSize: size, weight: bold ? .bold : .regular) }
            let base = UIFont(name: family, size: size * AppFont.scale) ?? .systemFont(ofSize: size)
            guard bold, let d = base.fontDescriptor.withSymbolicTraits(.traitBold) else { return base }
            return UIFont(descriptor: d, size: 0)
        }
        nav.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: font(32, bold: false))]
        nav.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: font(17, bold: true))]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
    }

    var body: some Scene {
        WindowGroup {
            MobileRoot()
                .environmentObject(model)
                .environmentObject(model.store)
                .environmentObject(model.sync)
                .environmentObject(model.focus)
                .environmentObject(model.study)
                .environmentObject(model.docs)
                .tint(Theme.accent)
                .modifier(AppFontScope())
                .preferredColorScheme((AppearanceMode(rawValue: appearance) ?? .dark).colorScheme)
        }
        .onChange(of: phase) { _, p in model.scenePhaseChanged(p) }
    }
}

/// What a reflection sheet is for: checking an item off, or "didn't do it".
struct ReflectTarget: Identifiable {
    let occ: Occurrence
    let missed: Bool
    /// Opens on "Part of it".
    var part = false
    var id: String { occ.id + (missed ? "|missed" : "") }
}

@MainActor
final class MobileModel: ObservableObject {
    static let shared = MobileModel()

    let store: Store
    let sync: SyncService
    let focus: MobileFocus
    let study: MobileStudy
    private(set) lazy var docs = NoteDocs(sync: sync)

    @Published var tab = 0
    @Published var reflecting: ReflectTarget?
    @Published var editing: PlanTask?
    /// A new task or habit started from a list goes in that list (the editor's List picker starts on it).
    var editingListID: UUID?
    @Published var notificationsAllowed = false
    /// Onboarding (OnboardingView) is open; `onboardingRetake` when it was opened from Settings › Pressure.
    @Published var onboarding = false
    var onboardingRetake = false
    var onboardingPage: Int?

    private var cancellables = Set<AnyCancellable>()
    private var started = false

    private init() {
        store = Store(directory: LaunchOptions.dataDirectory)
        sync = SyncService(store: store)
        focus = MobileFocus(store: store)
        study = MobileStudy(store: store)
        focus.model = nil
    }

    /// Opens onboarding once, until a pressure mode has been picked on any device. When signed in it waits for the
    /// first sync, so a mode picked on another device arrives first.
    func checkOnboarding() {
        guard !onboarding, store.settings.pressureMode.isEmpty, !LaunchOptions.has("-noOnboarding") else { return }
        guard !sync.isSignedIn || sync.lastSynced != nil else { return }
        onboardingRetake = false
        onboarding = true
    }

    func retakeOnboarding() { onboardingRetake = true; onboardingPage = nil; onboarding = true }

    func start() {
        guard !started else { return }
        started = true
        focus.model = self
        // A bonus task checked off while a focus session runs counts for the session.
        store.onComplete = { [weak self] t, key in self?.focus.noteCompleted(t, key: key) }
        #if DEBUG
        // Test runs: -server <url> -login <user> <password> -tab <n> -noNotifyPrompt
        if let server = LaunchOptions.value("-server") { sync.serverURL = server }
        if let i = LaunchOptions.args.firstIndex(of: "-login"), i + 2 < LaunchOptions.args.count, !sync.isSignedIn {
            let user = LaunchOptions.args[i + 1], pass = LaunchOptions.args[i + 2]
            Task { await sync.signIn(username: user, password: pass, create: false) }
        }
        if LaunchOptions.has("-demo") && store.tasks.isEmpty { DemoData.seed(store) }
        if LaunchOptions.has("-demo"), let i = store.tasks.firstIndex(where: { $0.isHabit && $0.steps == nil && $0.title.hasPrefix("Read") }) {
            store.tasks[i].steps = ["Put the phone in another room", "Read 20 pages", "Write down one idea"].map { HabitStep(title: $0) }
        }
        if LaunchOptions.has("-demo") && store.projects.isEmpty { store.projects = [Project.demo()] }
        if LaunchOptions.has("-demo") && store.courses.isEmpty { store.courses = Course.demo() }
        // Test runs skip onboarding unless -onboarding [page] asks for it.
        if LaunchOptions.has("-onboarding") {
            store.settings.pressureMode = ""
            onboardingPage = LaunchOptions.value("-onboarding").flatMap(Int.init)
        } else if LaunchOptions.has("-demo") && store.settings.pressureMode.isEmpty {
            store.settings.pressureMode = PressureMode.current(store.settings)?.rawValue ?? "custom"
        }
        if LaunchOptions.has("-demo") && store.notes.isEmpty { store.notes = [Note(title: "Chem test topics", rich: RichBlock.demo)] }
        if let t = LaunchOptions.value("-tab").flatMap(Int.init) { tab = t }
        if let what = LaunchOptions.value("-open") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
                switch what {
                case "newhabit": newHabit()
                case "edit": editing = store.tasks.first { $0.isHabit && $0.habit?.style == "stack" } ?? store.tasks.first
                case "reflect": if let o = store.todayChecklist().first(where: { !$0.isResolved }) { reflect(o) }
                default: break
                }
            }
        }
        if LaunchOptions.has("-noNotifyPrompt") { sync.start(); return }
        #endif
        sync.start()
        // Re-plan the reminder notifications a moment after anything changes.
        store.objectWillChange
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] in self?.scheduleNotifications() }
            .store(in: &cancellables)
        Task {
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            notificationsAllowed = granted
            scheduleNotifications()
        }
    }

    func scenePhaseChanged(_ p: ScenePhase) {
        study.active = p == .active
        switch p {
        case .active:
            start()
            sync.sync()
            focus.cameBack()
        case .background:
            focus.wentAway()
            store.saveNow()
            scheduleNotifications()
        default: break
        }
    }

    // MARK: Actions

    func reflect(_ occ: Occurrence, missed: Bool = false, part: Bool = false) {
        if let t = store.task(occ.task.id) { reflecting = ReflectTarget(occ: Occurrence(task: t, day: occ.day, fixedKey: occ.fixedKey), missed: missed, part: part) }
    }

    func toggle(_ occ: Occurrence) {
        if occ.isDone { store.uncomplete(occ) } else { reflect(occ) }
    }

    func toggleMissed(_ occ: Occurrence) {
        if occ.isMissed { store.unmiss(occ) } else { reflect(occ, missed: true) }
    }

    func newTask(on day: Date = Date(), list: UUID? = nil) {
        var t = PlanTask(title: "", startDate: day.startOfDay, channels: store.settings.defaultChannels)
        t.kind = "task"; t.busy = false
        t.applyDefaults(store.settings)
        editingListID = list
        editing = t
    }

    func newHabit(list: UUID? = nil) {
        var t = PlanTask(title: "", startDate: Date().startOfDay, recurrence: Recurrence(frequency: .daily),
                         channels: store.settings.defaultChannels, color: store.list(list)?.color ?? .green)
        t.kind = "habit"; t.busy = false; t.habit = HabitInfo()
        editingListID = list
        editing = t
    }

    func newEvent(on day: Date = Date()) {
        let now = Date()
        let m = day.isSameDay(now) ? min(23 * 60, (Calendar.current.component(.hour, from: now) + 1) * 60) : 9 * 60
        var t = PlanTask(title: "", startDate: day.startOfDay, timeMinutes: m, durationMinutes: 60,
                         reminderOffsets: [10], channels: store.settings.defaultChannels, color: .teal)
        t.kind = "event"; t.busy = true
        editing = t
    }

    func occurrence(_ id: String) -> Occurrence? {
        let parts = id.split(separator: "|").map(String.init)
        guard parts.count == 2, let uuid = UUID(uuidString: parts[0]), let t = store.task(uuid), let day = DateKey.date(parts[1]) else { return nil }
        return Occurrence(task: t, day: day, fixedKey: t.isBonus ? parts[1] : nil)
    }

    // MARK: Notifications

    /// iPhone apps can't run a timer in the background, so reminders are planned ahead as local notifications:
    /// each item's reminders for today and the next two days, plus a morning check-in. Re-planned on every change.
    func scheduleNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        guard notificationsAllowed else { return }
        let s = store.settings
        let now = Date()
        var requests: [UNNotificationRequest] = []
        for offset in 0...2 {
            let day = now.startOfDay.adding(days: offset)
            // (An ordinary task that isn't done by then is still on the list on the next days.)
            let carried = offset == 0 ? [] : store.tasks.filter { $0.isDayTask && $0.startDate.startOfDay < day && $0.untilDoneActive(on: day) }.map { Occurrence(task: $0, day: day) }
            for occ in store.occurrences(on: day) + carried where !occ.isResolved && !occ.task.isSilent && occ.task.remindsOn(day) {
                let base = occ.start ?? dayAt(day, minutes: s.untimedReminderMinutes)
                for off in occ.task.reminderOffsets.sorted() {
                    let fire = base.adding(minutes: -off)
                    guard fire > now else { continue }
                    let c = UNMutableNotificationContent()
                    c.title = occ.task.title
                    if occ.isEvent {
                        c.body = occ.start.map { off == 0 ? "Starting now (\(timeString($0)))" : "Starts at \(timeString($0)) (\(offsetString(off)))" } ?? "Today"
                    } else {
                        c.body = occ.start.map { off < 0 ? offsetString(off) : off == 0 ? "Starting now (\(timeString($0)))" : "At \(timeString($0)) (\(offsetString(off)))" }
                            ?? "On today's checklist"
                        c.body += ". When it is done, check it off with a reflection."
                    }
                    c.sound = .default
                    c.userInfo = ["occ": occ.id]
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                    requests.append(UNNotificationRequest(identifier: "\(occ.id)|\(off)", content: c,
                                                          trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
                }
            }
        }
        // Things set to keep after you: the reminder comes back every few minutes until it's checked off
        // (planned for the next few hours; replanned whenever the app runs or anything changes).
        for occ in store.todayChecklist() where occ.task.nagLevel != .normal && !occ.isResolved && occ.task.remindsOn(Date()) {
            let every = Double(occ.task.nagMinutes * 60)
            // (After a part of it, it waits as long as between two reminders.)
            let rest = occ.task.partAt(occ.day)?.addingTimeInterval(every) ?? .distantPast
            var fire = max(store.nagStart(occ, now: now), now.addingTimeInterval(30), rest)
            var n = 0
            while n < 8 && fire < now.addingTimeInterval(4 * 3600) {
                let c = UNMutableNotificationContent()
                c.title = "Still not done: \(occ.task.title)"
                c.body = "It comes back every \(occ.task.nagMinutes) min until it is checked off."
                c.sound = .default
                c.userInfo = ["occ": occ.id]
                c.interruptionLevel = occ.task.nagLevel == .strict ? .timeSensitive : .active
                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
                requests.append(UNNotificationRequest(identifier: "nag-\(occ.id)|\(n)", content: c,
                                                      trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
                fire = fire.addingTimeInterval(every); n += 1
            }
        }
        // Your own reminders (More › Reminders), for the same days.
        for r in store.customReminders where r.enabled {
            for offset in 0...2 {
                for fire in r.fireTimes(on: now.startOfDay.adding(days: offset)) where fire > now {
                    let c = UNMutableNotificationContent()
                    c.title = r.title.isEmpty ? "Reminder" : r.title
                    c.body = r.body.isEmpty ? r.summary : r.body
                    if r.channels.contains(.sound) || r.channels.contains(.notification) { c.sound = .default }
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                    requests.append(UNNotificationRequest(identifier: "custom-\(r.id)|\(Int(fire.timeIntervalSince1970))", content: c,
                                                          trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
                }
            }
        }
        // iOS keeps at most 64 pending notifications; keep the soonest.
        requests.sort { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture
            < ($1.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture }
        for r in requests.prefix(58) { center.add(r) }
        // A check-in every morning, like the computer apps do when you open your laptop.
        if s.checkInOnLaunch {
            let c = UNMutableNotificationContent()
            c.title = "Time to check in"
            c.body = "Open Ostinary to see today's checklist and habits."
            c.sound = .default
            center.add(UNNotificationRequest(identifier: "checkin", content: c,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 8, minute: 30), repeats: true)))
        }
        if focus.running && !focus.isPaused {
            let c = UNMutableNotificationContent()
            c.title = "Your focus session is over"
            c.body = "Open Ostinary to see your score and write your reflections."
            c.sound = .default
            center.add(UNNotificationRequest(identifier: "focus-end", content: c,
                                             trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, focus.endsAt.timeIntervalSinceNow), repeats: false)))
        }
        // The app icon shows how many items are left today.
        center.setBadgeCount(store.remainingToday)
        study.reschedule()   // the line at the top cleared the study session's notifications too
    }
}

/// Focus sessions on the iPhone: same scoring as the Mac and web. Time spent outside Cadence counts as away.
@MainActor
final class MobileFocus: ObservableObject {
    private let store: Store
    weak var model: MobileModel?
    private var timer: Timer?
    private var awaySince: Date?
    private var id = UUID()

    @Published private(set) var running = false
    @Published private(set) var startedAt = Date()
    @Published private(set) var endsAt = Date()
    @Published private(set) var minutes = 25
    @Published private(set) var picked: [String] = []
    @Published private(set) var finished: [String] = []
    @Published private(set) var awaySeconds = 0
    @Published private(set) var now = Date()
    @Published var result: FocusSession?
    /// Bonus tasks ticked during the session (reflected on at the end), and ones checked off elsewhere meanwhile.
    @Published private(set) var bonusTicks: [UUID] = []
    @Published private(set) var bonusCredited: [String] = []
    /// The game (FocusGame): the challenge for the next session, and what the running one is for.
    @Published var nextChallenge: FocusChallenge?
    private var goal: String?
    private var challenge: FocusChallenge?
    /// Paused (a break): the clock stops and leaving the app doesn't count as away until you resume.
    @Published private(set) var pausedAt: Date?
    private var pausedSeconds = 0
    private var pauses: [FocusPause] = []
    var isPaused: Bool { running && pausedAt != nil }
    /// Off-computer work: time outside the app (or with the iPhone locked) isn't time away. Starts on if a task in the
    /// session is marked as done away from the computer.
    @Published var offComputer = false

    init(store: Store) { self.store = store }

    func togglePause() {
        guard running else { return }
        if let p = pausedAt {
            let t = Date(), d = t.timeIntervalSince(p)
            pausedSeconds += Int(d.rounded()); endsAt = endsAt.addingTimeInterval(d)
            if d >= 1 { pauses.append(FocusPause(start: p, end: t)) }
            pausedAt = nil; now = t
        } else {
            pausedAt = Date(); now = pausedAt!
        }
        model?.scheduleNotifications()   // no "Time!" notification while paused; on resume it's moved to the new end
    }

    func bonusDone(_ id: UUID) -> Int {
        bonusTicks.filter { $0 == id }.count + bonusCredited.filter { $0.hasPrefix(id.uuidString + "|") }.count
    }
    func canTickBonus(_ t: PlanTask) -> Bool {
        guard running, t.isBonus else { return false }
        guard let left = store.task(t.id)?.bonusLeft else { return true }
        return bonusTicks.filter { $0 == t.id }.count < left
    }
    func tickBonus(_ t: PlanTask) { if canTickBonus(t) { bonusTicks.append(t.id) } }
    func untickBonus(_ id: UUID) { if let i = bonusTicks.lastIndex(of: id) { bonusTicks.remove(at: i) } }
    func noteCompleted(_ t: PlanTask, key: String) {
        let id = "\(t.id.uuidString)|\(key)"
        // (Not if it was an earlier session's, checked off only now.)
        let earlier = store.focusSessions.contains { $0.finishedIds.contains(id) || ($0.bonusIds ?? []).contains(id) }
        if running, t.isBonus, !earlier, !bonusCredited.contains(id) { bonusCredited.append(id) }
    }

    var secondsLeft: Int { max(0, Int(endsAt.timeIntervalSince(pausedAt ?? now).rounded(.up))) }
    var clock: String { String(format: "%d:%02d", secondsLeft / 60, secondsLeft % 60) }

    func start(minutes: Int, picked: [String]) {
        self.minutes = minutes; self.picked = picked; finished = []; awaySeconds = 0; awaySince = nil
        bonusTicks = []; bonusCredited = []
        pausedAt = nil; pausedSeconds = 0; pauses = []
        offComputer = picked.contains { model?.occurrence($0)?.task.workPlace != nil }
        goal = store.settings.driveOn(.meaning) && !store.settings.focusGoal.isEmpty ? store.settings.focusGoal : nil
        challenge = store.settings.driveOn(.creativity) ? nextChallenge : nil; nextChallenge = nil
        startedAt = Date(); endsAt = startedAt.addingTimeInterval(Double(minutes * 60)); now = startedAt
        id = UUID(); result = nil; running = true
        tickTimer()
        model?.scheduleNotifications()
    }

    private func tickTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.now = Date()
                if self.pausedAt == nil && self.now >= self.endsAt { self.end() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func toggleFinished(_ occID: String) {
        if let i = finished.firstIndex(of: occID) { finished.remove(at: i) } else { finished.append(occID) }
        if !picked.isEmpty && finished.count == picked.count { end() }
    }

    func addFiveMinutes() { endsAt = endsAt.addingTimeInterval(300); minutes += 5; model?.scheduleNotifications() }

    func wentAway() { if running && pausedAt == nil && awaySince == nil && !offComputer { awaySince = Date() } }

    func cameBack() {
        guard running else { return }
        if let a = awaySince { awaySeconds += Int(min(Date(), endsAt).timeIntervalSince(a)); awaySince = nil }
        now = Date()
        if pausedAt == nil && now >= endsAt { end() } else { tickTimer() }
    }

    func end() {
        guard running else { return }
        timer?.invalidate(); timer = nil
        running = false
        // Ended while paused: it ended when the break began.
        let end = min(pausedAt ?? Date(), endsAt)
        if let a = awaySince { awaySeconds += Int(max(0, end.timeIntervalSince(a))); awaySince = nil }
        let elapsed = max(1, Int(end.timeIntervalSince(startedAt)) - pausedSeconds)
        let percent = Focus.percent(elapsed: elapsed, lost: awaySeconds, paused: pausedSeconds)
        // Ticked bonus tasks, each with its own check-off key and never past its limit.
        let today = Date().startOfDay
        var sim: [UUID: PlanTask] = [:], ticked: [String] = []
        for tid in bonusTicks {
            guard var t = sim[tid] ?? store.task(tid), t.isBonus, !t.bonusUsedUp else { continue }
            let key = t.nextBonusKey(on: today)
            ticked.append("\(tid.uuidString)|\(key)")
            t.completions[key] = Date(); sim[tid] = t
        }
        // What's already checked off counts now; the rest waits for its check-off (see FocusCredit).
        let standing = store.focusStanding(finished)
        var s = FocusSession(id: id, startedAt: startedAt, endedAt: end, plannedMinutes: minutes,
                             actualMinutes: Int((Double(elapsed) / 60).rounded()), picked: picked.count, finished: standing.done.count, points: 0)
        s.finishedIds = standing.done
        s.finishedTitles = standing.done.compactMap { model?.occurrence($0)?.task.title }
        let pending = standing.pending + ticked
        if !pending.isEmpty { s.pendingIds = pending }
        if !bonusCredited.isEmpty {
            s.bonus = bonusCredited.count; s.bonusIds = bonusCredited
            s.bonusTitles = bonusCredited.compactMap { model?.occurrence($0)?.task.title }
        }
        bonusTicks = []; bonusCredited = []
        if !pauses.isEmpty { s.pauses = pauses; s.pausedSeconds = pausedSeconds }
        pausedAt = nil
        s.awaySeconds = awaySeconds; s.focusPercent = percent; s.device = "ios"
        s.goal = goal; s.challenge = challenge?.rawValue
        s.points = s.finishScore(store.isBonusOccurrence)
        store.saveFocusSession(s)
        result = s
        model?.tab = 3
        model?.scheduleNotifications()
    }
}

#if DEBUG
/// Sample data for App Store screenshots (-demo on a fresh install).
enum DemoData {
    @MainActor static func seed(_ store: Store) {
        let today = Date().startOfDay
        func task(_ title: String, _ color: TaskColor, time: Int? = nil, day: Int = 0) -> PlanTask {
            var t = PlanTask(title: title, startDate: today.adding(days: day), timeMinutes: time, channels: [.notification], color: color)
            t.kind = "task"; t.busy = false
            return t
        }
        func habit(_ title: String, _ color: TaskColor, _ freq: Frequency = .daily, weekdays: [Int] = [], style: String = "build",
                   done: [Int], missed: [Int] = [], set: (inout HabitInfo) -> Void = { _ in }) -> PlanTask {
            var t = PlanTask(title: title, startDate: today.adding(days: -14), recurrence: Recurrence(frequency: freq, weekdays: weekdays),
                             channels: [.notification], color: color)
            t.kind = "habit"; t.busy = false
            var h = HabitInfo(); h.style = style; set(&h); t.habit = h
            for d in done { t.completions[DateKey.string(today.adding(days: -d))] = today.adding(days: -d) }
            if !missed.isEmpty { t.missed = Dictionary(uniqueKeysWithValues: missed.map { (DateKey.string(today.adding(days: -$0)), today.adding(days: -$0)) }) }
            return t
        }
        var essay = task("Finish history essay", .orange); essay.mode = "untilDone"; essay.dueDate = today.adding(days: 2); essay.startDate = today.adding(days: -1)
        var standup = task("Team standup", .teal, time: 10 * 60); standup.kind = "event"; standup.busy = true; standup.durationMinutes = 15
        var dentist = task("Dentist", .purple, time: 15 * 60 + 30); dentist.kind = "event"; dentist.busy = true; dentist.durationMinutes = 60
        var email = task("Email Professor Kim", .blue, time: 11 * 60)
        email.completions[DateKey.string(today)] = Date()
        store.tasks = [
            email, task("Pick up groceries", .green, time: 17 * 60 + 30), task("Plan the weekend trip", .pink), essay, standup, dentist,
            habit("Meditate for one minute", .green, style: "stack", done: Array(1...12)) { $0.stackAfter = "pour my morning coffee"; $0.identity = "takes care of their mind"; $0.twoMinute = "three deep breaths" },
            habit("Read 20 pages", .blue, done: [1, 2, 3, 5, 6, 7, 8, 9, 11, 12, 13], missed: [4]) { $0.cue = "at 9 PM on the couch"; $0.identity = "reads every day"; $0.twoMinute = "read one page" },
            habit("Morning run", .orange, .weekly, weekdays: [2, 4, 6],
                  done: (1...14).filter { [2, 4, 6].contains(Calendar.current.component(.weekday, from: today.adding(days: -$0))) }) { $0.reward = "a smoothie"; $0.identity = "is a runner" },
            habit("Phone stays out of bed", .purple, style: "replace", done: [0, 1, 2, 3, 5, 6]) { $0.replaces = "scrolling in bed"; $0.identity = "sleeps well" },
        ]
        store.reflections = [
            Reflection(taskID: email.id, taskTitle: email.title, occurrenceKey: DateKey.string(today),
                       text: "Sent the draft outline and asked about the sources for the second section. Felt good to get it off my plate before lunch instead of carrying it around all day."),
        ]
        for (i, n) in [(1, 3), (2, 4), (4, 2)] {
            let start = today.adding(days: -i).addingTimeInterval(16 * 3600)
            var s = FocusSession(startedAt: start, endedAt: start.addingTimeInterval(1500), plannedMinutes: 25, actualMinutes: 25,
                                 picked: n + 1, finished: n, points: Focus.points(finished: n, picked: n + 1, focusPercent: 92))
            s.focusPercent = 92; s.device = "ios"
            store.saveFocusSession(s)
        }
    }
}
#endif
