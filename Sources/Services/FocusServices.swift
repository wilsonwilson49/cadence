import AppKit
import IOKit.pwr_mgt
import SwiftUI

/// Screen time, measured on this Mac: which app is in front while you're actually using the computer (not
/// idle, locked or asleep). Opt-in. Each day becomes one ScreenDay record that syncs, so the web shows it too.
/// Nothing leaves the Mac except those daily per-app totals.
@MainActor
final class ScreenTimeTracker: ObservableObject {
    /// Test runs (launched with -dataDir) keep their own preferences, so they never switch tracking on for you.
    private static let defaults: UserDefaults = LaunchOptions.has("-dataDir")
        ? (UserDefaults(suiteName: "com.ryanpark.cadence.debug") ?? .standard) : .standard
    private unowned let model: AppModel
    private var timer: Timer?
    private var lastSample = Date()
    private var lastWrite = Date.distantPast
    private var nudged: Set<String> = []

    /// This Mac's totals for today (seconds per app), live.
    @Published private(set) var today: [String: Int] = [:]
    @Published private(set) var frontmostApp: String?
    @Published var enabled: Bool {
        didSet { Self.defaults.set(enabled, forKey: "trackScreenTime"); if enabled { start() } else { flush(); stop() } }
    }

    private let deviceID: String = {
        if let id = ScreenTimeTracker.defaults.string(forKey: "screenDeviceID") { return id }
        let id = UUID().uuidString
        ScreenTimeTracker.defaults.set(id, forKey: "screenDeviceID")
        return id
    }()
    private var dayKey = DateKey.string(Date())
    private var recordID: String { "\(dayKey)|\(deviceID)".uppercased() }

    init(model: AppModel) {
        self.model = model
        enabled = Self.defaults.bool(forKey: "trackScreenTime")
    }

    func start() {
        frontmostApp = NSWorkspace.shared.frontmostApplication?.localizedName
        // Pick up today's totals saved earlier (after a relaunch).
        if let saved = model.store.screenDays.first(where: { $0.id == recordID }) {
            today = Dictionary(saved.apps.map { ($0.name, $0.seconds) }, uniquingKeysWith: +)
        }
        guard enabled, timer == nil else { return }
        lastSample = Date()
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
        t.tolerance = 3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() { timer?.invalidate(); timer = nil }

    /// Seconds since the last keyboard/mouse/trackpad input.
    static var idleSeconds: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    var isUserActive: Bool {
        !model.engine.screenLocked && !model.engine.displayAsleep && Self.idleSeconds < 300
    }

    func isDistracting(_ app: String?) -> Bool {
        guard let app = app?.lowercased() else { return false }
        return model.store.settings.distractingApps.contains { app == $0.lowercased() || app.contains($0.lowercased()) }
    }

    var totalToday: Int { today.values.reduce(0, +) }
    var distractingToday: Int { today.filter { isDistracting($0.key) }.values.reduce(0, +) }

    private func sample() {
        let now = Date()
        let elapsed = min(60, Int(now.timeIntervalSince(lastSample).rounded()))
        lastSample = now
        frontmostApp = NSWorkspace.shared.frontmostApplication?.localizedName
        let key = DateKey.string(now)
        if key != dayKey { flush(); dayKey = key; today = [:]; nudged = [] }
        guard isUserActive, let app = frontmostApp, elapsed > 0 else { return }
        today[app, default: 0] += elapsed
        checkLimits()
        if now.timeIntervalSince(lastWrite) > 300 { flush() }   // sync every 5 minutes, not every sample
    }

    /// Saves today's totals into the synced record.
    func flush() {
        guard !today.isEmpty else { return }
        lastWrite = Date()
        let apps = today.map { ScreenDay.App(name: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }
        var day = ScreenDay(id: recordID, date: dayKey, device: Host.current().localizedName ?? "Mac", totalSeconds: totalToday, apps: apps)
        day.updatedAt = Date()
        if let i = model.store.screenDays.firstIndex(where: { $0.id == recordID }) { model.store.screenDays[i] = day }
        else { model.store.screenDays.append(day) }
        // Keep about two months of history.
        let cutoff = DateKey.string(Date().adding(days: -60))
        model.store.screenDays.removeAll { $0.date < cutoff }
    }

    private func checkLimits() {
        let s = model.store.settings
        if s.screenLimitMinutes > 0, totalToday > s.screenLimitMinutes * 60, nudged.insert("total").inserted {
            model.notifier.deliver(AlertContent(kind: .nudge, title: "Screen time: over your \(durationString(seconds: s.screenLimitMinutes * 60)) limit",
                                                body: "\(durationString(seconds: totalToday)) of screen time today.",
                                                symbol: "desktopcomputer", tint: .cyan), channels: s.nudgeChannels)
        }
        if s.distractingLimitMinutes > 0, distractingToday > s.distractingLimitMinutes * 60, nudged.insert("distracting").inserted {
            model.notifier.deliver(AlertContent(kind: .nudge, title: "Distracting apps: over your limit",
                                                body: "\(durationString(seconds: distractingToday)) in distracting apps today.",
                                                symbol: "exclamationmark.triangle", tint: .pink), channels: s.nudgeChannels)
        }
    }
}

/// A running focus session as it's kept on this Mac while it runs (see FocusEngine.save and restore). It doesn't sync.
struct FocusRun: Codable {
    var savedAt: Date
    var sessionID: UUID
    var mode: String
    var startedAt: Date
    var endsAt: Date
    var minutes: Int
    var picked: [String]
    var finished: [String]
    var workID: String?
    var medium: String?
    var quickTitle: String
    var noLimit: Bool
    var offComputer: Bool?
    var awaySeconds: Int
    var distractingSeconds: Int
    var bonusTicks: [UUID]
    var bonusCredited: [String]
    var units: [String]
    var unitMark: Int
    var pausedAt: Date?
    var pausedSeconds: Int
    var pauses: [FocusPause]
    var pauseReason: String?
    var autoResume: Bool
    var goal: String?
    var challenge: String?
    var guess: Int?
    var hardTask: Bool
}

/// Time-pressure focus sessions: pick what you'll get through, race the clock, score points.
/// Time in a distracting app (or with the Mac locked) counts against your focus percentage.
/// Leaving the computer pauses it: 5 minutes with no input, or the Mac going to sleep, and the session is paused
/// from your last input; it picks up again when you're back (after more than an hour away it waits for you to
/// resume). Not for tasks done away from the computer (`offComputer`): those keep running.
/// The running session is kept in focusRun.json (FocusRun), so it's still there after quitting and reopening.
@MainActor
final class FocusEngine: ObservableObject {
    private unowned let model: AppModel
    private var timer: Timer?
    private var distractingStreak = 0
    private var lastNudge = Date.distantPast

    @Published private(set) var running = false
    @Published private(set) var startedAt = Date()
    @Published private(set) var endsAt = Date()
    @Published private(set) var minutes = 25
    @Published private(set) var picked: [String] = []
    @Published private(set) var finished: [String] = []
    @Published private(set) var awaySeconds = 0
    @Published private(set) var distractingSeconds = 0
    @Published private(set) var now = Date()
    @Published var result: FocusSession?
    private var sessionID = UUID()
    /// Bonus tasks ticked off on the Focus screen during this session (a task can appear more than once if it
    /// can be done more than once). Their reflections come when the session ends, like the list's.
    @Published private(set) var bonusTicks: [UUID] = []
    /// Bonus tasks checked off somewhere else (Today, the menu bar) while the session ran: "taskID|key".
    @Published private(set) var bonusCredited: [String] = []
    /// Paused (a break): when it began. The clock stops, nothing counts as away or distracted, and blocking lifts.
    @Published private(set) var pausedAt: Date?
    private var pausedSeconds = 0
    private var pauses: [FocusPause] = []
    private var lastPauseNudge = Date.distantPast
    var isPaused: Bool { running && pausedAt != nil }
    /// Why the current pause began: nil = you paused it; "away" (no input for 5 minutes), "sleep" (the Mac slept) or
    /// "closed" (Ostinary wasn't open).
    @Published private(set) var pauseReason: String?
    /// An automatic pause that ends by itself when you're back (cleared after more than an hour away).
    private var autoResume = false
    /// Seconds counted as away since your last input: an automatic pause starts back then, so they come off again.
    private var awaySinceInput = 0
    private var lastTickAt = Date()
    private var sleepObservers: [NSObjectProtocol] = []
    /// Between "going to sleep" and waking up: the app can still run a few seconds before the Mac sleeps, and
    /// that isn't you coming back.
    private var sleeping = false
    /// When it last picked up again by itself: a Pause click right after was meant for the Resume button it replaced.
    private var autoResumedAt = Date.distantPast
    /// No input for this long (seconds) and the session pauses itself, from your last input. (-awayAfter <s> for tests.)
    static let awayAfter: Double = LaunchOptions.value("-awayAfter").flatMap(Double.init) ?? 300
    /// Away longer than this and it stays paused when you're back, for you to resume or end.
    static let autoResumeLimit: Double = LaunchOptions.value("-autoResumeLimit").flatMap(Double.init) ?? 3600
    /// Seconds since the last input (a scripted test run stands in its own).
    static var idleOverride: (() -> Double)?
    private static var idle: Double { idleOverride?() ?? ScreenTimeTracker.idleSeconds }
    var isAutoPaused: Bool { isPaused && pauseReason != nil }
    /// Paused time so far in this session (finished breaks).
    var totalPausedSeconds: Int { pausedSeconds }
    /// "Off-computer work" switched on or off during this session. nil = as its tasks are marked.
    @Published private(set) var offComputer: Bool?
    /// Off the computer: switched on, or a task in it is marked so. Leaving or sleeping doesn't pause it, and a locked
    /// screen or sleeping display isn't time away. (Work on an off-screen task has its own rules: isOffScreen.)
    var isOffComputer: Bool { !isOffScreen && (offComputer ?? picked.contains { occurrence($0)?.task.workPlace != nil }) }
    /// The switch. An off-screen task goes back to being off screen when it's turned on again.
    func setOffComputer(_ on: Bool) {
        guard running, mode != .quick else { return }
        offComputer = on
        if mode == .work { medium = on ? workOccurrence?.task.workPlace ?? .paper : nil }
        useStreak = 0; lastUse = Date(); awaySinceInput = 0
        stayAwake(isOffScreen && !isPaused)
        save()
    }
    /// How long the current break has lasted.
    var pauseSeconds: Int { pausedAt.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0 }
    /// The stretches of this session spent focusing so far (for the calendar).
    var liveSegments: [(start: Date, end: Date)] { FocusPause.segments(from: startedAt, to: pausedAt ?? now, pauses: pauses) }

    enum Mode: String { case sprint, work, quick }
    /// Sprint: race the clock through a list. Work: one task, a clock counting up, until you complete it.
    /// Quick: no tasks, for work on paper or off screen.
    @Published private(set) var mode: Mode = .sprint
    /// Work mode: the occurrence you're on ("taskID|yyyy-MM-dd").
    @Published private(set) var workID: String?
    /// Work mode blocks distracting apps and sites (Settings › Tough love) unless this is turned off.
    @Published var workBlocks = UserDefaults.standard.object(forKey: "workBlocks") as? Bool ?? true {
        didSet { UserDefaults.standard.set(workBlocks, forKey: "workBlocks") }
    }

    /// The game (FocusGame): picked for the next session, and what the running one is for.
    @Published var nextChallenge: FocusChallenge?
    @Published var nextGuess: Int?
    @Published private(set) var goal: String?
    @Published private(set) var challenge: FocusChallenge?
    private var guess: Int?
    private var hardTask = false
    func challengeState(_ c: FocusChallenge) -> (FocusGame.Standing, String) {
        FocusGame.state(c, minutes: Int((Double(elapsedSeconds) / 60).rounded()), lost: min(elapsedSeconds, awaySeconds + distractingSeconds), percent: focusPercent,
                        paused: isPaused || !pauses.isEmpty, hard: hardTask, guess: guess ?? 0)
    }

    var isWorking: Bool { running && mode == .work }

    // Quick focus (FocusMedium).
    var isQuick: Bool { running && mode == .quick }
    @Published private(set) var medium: FocusMedium?
    @Published private(set) var quickTitle = ""
    /// No limit: the clock counts up until you end it.
    @Published private(set) var noLimit = false
    /// Off screen: a quick session, or work on a task done off screen.
    var isOffScreen: Bool { (isQuick || isWorking) && medium == .offscreen }
    /// Leaving the Mac (or its sleeping) doesn't pause it.
    var keepsRunning: Bool { isQuick || isOffScreen || isOffComputer }
    /// Off screen: seconds of using the Mac since a minute without it (the first 10 aren't counted), and the last use.
    private var useStreak = 0
    private var lastUse = Date.distantPast
    private var lastUseNudge = Date.distantPast
    /// Keeps the display on (on paper) or the Mac awake (off screen, so the end can be heard).
    private var awake: NSObjectProtocol?

    /// Tasks done several times: the ones checked off during this session ("task|round#3"), and when the last one was.
    @Published private(set) var units: [String] = []
    private var unitMark = 0
    /// Minutes on the current one: since the last one was checked off (or the start).
    var unitMinutes: Int { max(1, Int((Double(max(0, elapsedSeconds - unitMark)) / 60).rounded())) }
    /// The picked things that are done: ticked, or (done several times) all of them checked off.
    var doneIDs: [String] {
        picked.filter { id in finished.contains(id) || occurrence(id).map { $0.times > 1 && $0.isDone } == true }
    }
    var workOccurrence: Occurrence? { workID.flatMap(occurrence) }
    /// Time spent so far, not counting pauses.
    var elapsedSeconds: Int { max(0, Int((pausedAt ?? now).timeIntervalSince(startedAt)) - pausedSeconds) }
    /// The focus score so far: time away, in distracting apps or paused lowers it (a pause once you resume).
    var focusPercent: Int { Focus.percent(elapsed: elapsedSeconds, lost: awaySeconds + distractingSeconds, paused: pausedSeconds) }

    init(model: AppModel) {
        self.model = model
        let nc = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.willSleep() }
            },
            nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleeping = false }
            },
        ]
    }

    var secondsLeft: Int { max(0, Int(endsAt.timeIntervalSince(pausedAt ?? now).rounded(.up))) }
    var pauseClock: String {
        let s = pauseSeconds
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    /// Work mode: the points the time so far is worth (2 per 5 minutes, times the multiplier), before completing it.
    var timePointsSoFar: Int { Focus.studyPoints(minutes: elapsedSeconds / 60, focusPercent: focusPercent) }

    // MARK: Pause

    func pause() { pause(at: Date(), reason: nil) }

    /// `at` can be in the past (an automatic pause starts at your last input), but not before the session started
    /// or the last break ended.
    private func pause(at time: Date, reason: String?) {
        guard running, pausedAt == nil else { return }
        let t = Date(), from = max(pauses.last?.end ?? startedAt, min(time, t))
        if reason != nil {
            // The seconds counted as away since then are part of the pause now.
            awaySeconds -= min(awaySeconds, awaySinceInput)
        }
        awaySinceInput = 0
        pausedAt = from; now = t; distractingStreak = 0; lastPauseNudge = t
        pauseReason = reason; autoResume = reason != nil
        NoisePlayer.shared.session(on: false)
        stayAwake(false)
        save()
    }

    /// Back to it: the break is left out of the time, and a sprint gets its paused minutes back.
    func resume() {
        guard running, let p = pausedAt else { return }
        let t = Date(), d = t.timeIntervalSince(p)
        pausedSeconds += Int(d.rounded())
        endsAt = endsAt.addingTimeInterval(d)
        if d >= 1 { pauses.append(FocusPause(start: p, end: t, reason: pauseReason)) }
        pausedAt = nil; now = t; pauseReason = nil; autoResume = false; awaySinceInput = 0
        useStreak = 0; lastUse = t
        NoisePlayer.shared.session(on: true)
        if isQuick || isOffScreen { stayAwake(true) }
        save()
    }

    /// The Mac is going to sleep: paused from your last input (moments ago if you closed the lid).
    private func willSleep() {
        sleeping = true
        guard running, pausedAt == nil, !keepsRunning else { return }
        pause(at: Date().addingTimeInterval(-min(Self.idle, Self.awayAfter)), reason: "sleep")
    }

    /// While paused by itself: back at the computer (input, unlocked, display on) picks it up again, unless you were
    /// gone more than an hour; then it waits for you.
    private func checkBack() {
        let engine = model.engine
        guard autoResume, !sleeping, let p = pausedAt, Self.idle < 2, !engine.screenLocked, !engine.displayAsleep else { return }
        let away = Int(now.timeIntervalSince(p))
        let gone = away < 60 ? "less than a minute" : durationString(seconds: away)
        let what = mode == .work ? "“\(workOccurrence?.task.title ?? "your task")”" : mode == .quick ? "your quick session" : "your focus sprint"
        let closed = pauseReason == "closed"
        if Double(away) <= Self.autoResumeLimit {
            resume(); autoResumedAt = now
            model.notifier.deliver(AlertContent(kind: .nudge, title: "Welcome back: \(what) is running again",
                body: closed ? "Ostinary was closed for \(gone). That counts as a pause, which lowers your focus score."
                    : "It was paused for \(gone) while you were away, which lowers your focus score. If you were working away from the computer, turn on Off-computer work.",
                symbol: "play.circle", tint: .pink), channels: [.banner])
        } else {
            autoResume = false; lastPauseNudge = now
            model.notifier.deliver(AlertContent(kind: .nudge, title: "Still on \(what)?",
                body: "It has been paused for \(gone), since \(closed ? "Ostinary was closed" : "you left the computer"). Resume it or end it.",
                symbol: "pause.circle", tint: .pink), channels: [.banner])
        }
    }

    func togglePause() {
        if isPaused { resume() } else if Date().timeIntervalSince(autoResumedAt) > 3 { pause() }
    }
    var clock: String {
        if mode == .work || mode == .quick {
            let s = mode == .work || noLimit ? elapsedSeconds : secondsLeft
            return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
        }
        return String(format: "%d:%02d", secondsLeft / 60, secondsLeft % 60)
    }

    /// Work mode: latch onto one task. Switching from another logs the time spent on that one first.
    func startWork(_ occ: Occurrence) {
        if running { end(quiet: true) }
        result = nil
        workID = occ.id
        medium = occ.task.workPlace
        start(minutes: Focus.maxMinutes, picked: [occ.id], mode: .work)
        if medium == .offscreen { stayAwake(true); useStreak = 0; lastUse = Date(); turnDisplayOff(after: 4) }
    }

    /// Quick focus: starts at once, with no tasks. `minutes` nil = no limit.
    func startQuick(_ medium: FocusMedium, title: String = "", minutes: Int?) {
        if running { end(quiet: true) }
        result = nil
        self.medium = medium; quickTitle = title.trimmingCharacters(in: .whitespacesAndNewlines); noLimit = minutes == nil
        start(minutes: minutes ?? Focus.maxMinutes, picked: [], mode: .quick)
        useStreak = 0; lastUse = Date(); lastUseNudge = .distantPast
        stayAwake(true)
        if medium == .offscreen { turnDisplayOff(after: 4) }
    }

    private func stayAwake(_ on: Bool) {
        if let awake { ProcessInfo.processInfo.endActivity(awake); self.awake = nil }
        guard on, let medium else { return }
        awake = ProcessInfo.processInfo.beginActivity(options: medium == .paper ? [.idleDisplaySleepDisabled, .idleSystemSleepDisabled] : [.idleSystemSleepDisabled],
                                                      reason: "Ostinary quick focus")
    }
    /// (Never in a test copy.)
    func turnDisplayOff(after seconds: Double = 0) {
        guard !LaunchOptions.has("-dataDir") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.isOffScreen, !self.isPaused else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["displaysleepnow"]
            try? p.run()
        }
    }
    private func wakeDisplay() {
        guard !LaunchOptions.has("-dataDir") else { return }
        var id = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("Ostinary quick focus is over" as CFString, kIOPMUserActiveLocal, &id)
    }

    /// Off screen, using the Mac counts as away, except the first 10 seconds each time (to look at the clock, or stop).
    /// A new time starts after a minute without it.
    private func noteUse() {
        guard Self.idle < 2 else { if now.timeIntervalSince(lastUse) > 60 { useStreak = 0 }; return }
        useStreak += 1; lastUse = now
        guard useStreak > 10 else { return }
        awaySeconds += 1
        if awaySeconds >= 20, now.timeIntervalSince(lastUseNudge) > 120 {
            lastUseNudge = now
            model.notifier.deliver(AlertContent(kind: .nudge, title: "This session is off screen", body: "The Mac is in use, and that time is counted as away. Pause or end the session if you need the Mac.",
                                                symbol: "moon", tint: .pink), channels: [.banner])
        }
    }

    // Tasks done several times: one checked off while a session on it runs counts for that session.
    func noteUnits(_ t: PlanTask, ids: [String]) {
        let tag = t.id.uuidString + "|"
        guard running, picked.contains(where: { $0.hasPrefix(tag) }) else { return }
        units += ids.filter { id in !model.store.focusSessions.contains { $0.finishedIds.contains(id) } }
        unitMark = elapsedSeconds
        finished.removeAll { $0.hasPrefix(tag) }
        guard let id = picked.first(where: { $0.hasPrefix(tag) }), occurrence(id)?.isDone == true, isWorking || doneIDs.count >= picked.count else { return }
        DispatchQueue.main.async { [weak self] in self?.end(quiet: true) }
    }
    func noteUnitBack(_ id: String) { if running { units.removeAll { $0 == id } } }

    /// Work mode's Complete: ends the session and opens the check-off, with the time already filled in.
    /// `part`: only part of it was done (the reflection asks how much, and the rest stays on the list).
    func completeWork(part: Bool = false) {
        guard isWorking, let id = workID else { return }
        let occ = workOccurrence
        let taken = unitMinutes   // (of a task done several times, the time since the last one was checked off)
        finished = [id]
        end(quiet: true)
        // The reflection comes up right away, over everything, until it's written.
        if let occ { model.walls.reflect(on: [occ], minutes: taken, part: part) }
    }

    func start(minutes: Int, picked: [String], mode: Mode = .sprint) {
        self.mode = mode
        if mode != .work { workID = nil }
        if mode == .sprint { medium = nil }
        if mode != .quick { quickTitle = ""; noLimit = false }
        units = []; unitMark = 0
        self.minutes = minutes; self.picked = picked; finished = []
        bonusTicks = []; bonusCredited = []
        pausedAt = nil; pausedSeconds = 0; pauses = []; pauseReason = nil; autoResume = false; awaySinceInput = 0
        offComputer = nil; awaySeconds = 0; distractingSeconds = 0; distractingStreak = 0
        lastTickAt = Date()
        // The game: what it's for, and the challenge picked for it.
        let settings = model.store.settings, task = mode == .work ? workOccurrence?.task : nil
        goal = settings.driveOn(.meaning) && !settings.focusGoal.isEmpty ? settings.focusGoal : nil
        challenge = settings.driveOn(.creativity) ? nextChallenge.flatMap { mode == .work || !$0.workOnly ? $0 : nil } : nil
        guess = challenge == .estimate ? max(1, nextGuess ?? (task?.typicalMinutes ?? 30) * max(1, workOccurrence?.unitsLeft ?? 1)) : nil
        hardTask = task.map { $0.priorityLevel?.isHigh == true || ($0.hardnessLevel ?? 0) >= 4 } ?? false
        nextChallenge = nil; nextGuess = nil
        startedAt = Date(); endsAt = startedAt.addingTimeInterval(Double(minutes * 60)); now = startedAt
        sessionID = UUID(); result = nil; running = true
        startTimer()
        NoisePlayer.shared.session(on: true)
        save()
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: Quitting and reopening

    static var runFile: URL { LaunchOptions.dataDirectory.appendingPathComponent("focusRun.json") }
    private var savedAt = Date.distantPast

    /// Keeps the running session: when it starts, pauses or resumes, every 10 seconds while the clock runs (in case
    /// the app is stopped without quitting), and when Ostinary quits.
    func save() {
        guard running else { return }
        savedAt = Date()
        let r = FocusRun(savedAt: savedAt, sessionID: sessionID, mode: mode.rawValue, startedAt: startedAt, endsAt: endsAt, minutes: minutes,
                         picked: picked, finished: finished, workID: workID, medium: medium?.rawValue, quickTitle: quickTitle, noLimit: noLimit,
                         offComputer: offComputer, awaySeconds: awaySeconds, distractingSeconds: distractingSeconds,
                         bonusTicks: bonusTicks, bonusCredited: bonusCredited, units: units, unitMark: unitMark,
                         pausedAt: pausedAt, pausedSeconds: pausedSeconds, pauses: pauses, pauseReason: pauseReason, autoResume: autoResume,
                         goal: goal, challenge: challenge?.rawValue, guess: guess, hardTask: hardTask)
        try? JSONEncoder().encode(r).write(to: Self.runFile, options: .atomic)
    }

    /// At launch: carries on with the session that was running when Ostinary closed. Closed for less than 5 minutes
    /// (an update, say) and the clock just goes on. Longer than that is a pause from when it closed, like being away:
    /// it picks up again when you're back, and after more than an hour it waits for you. Work away from the computer
    /// goes on for up to that hour, since it doesn't need the app.
    func restore() {
        guard !running, let data = try? Data(contentsOf: Self.runFile) else { return }
        guard let r = try? JSONDecoder().decode(FocusRun.self, from: data), let mode = Mode(rawValue: r.mode) else {
            try? FileManager.default.removeItem(at: Self.runFile)
            return
        }
        self.mode = mode
        sessionID = r.sessionID; startedAt = r.startedAt; endsAt = r.endsAt; minutes = r.minutes
        picked = r.picked; finished = r.finished; workID = r.workID
        medium = r.medium.flatMap(FocusMedium.init); quickTitle = r.quickTitle; noLimit = r.noLimit; offComputer = r.offComputer
        awaySeconds = r.awaySeconds; distractingSeconds = r.distractingSeconds; distractingStreak = 0; awaySinceInput = 0
        bonusTicks = r.bonusTicks; bonusCredited = r.bonusCredited; units = r.units; unitMark = r.unitMark
        pausedAt = r.pausedAt; pausedSeconds = r.pausedSeconds; pauses = r.pauses; pauseReason = r.pauseReason; autoResume = r.autoResume
        goal = r.goal; challenge = r.challenge.flatMap(FocusChallenge.init); guess = r.guess; hardTask = r.hardTask
        result = nil; running = true
        now = Date(); lastTickAt = now; lastPauseNudge = now; useStreak = 0; lastUse = now
        if mode == .work, workOccurrence == nil {
            // Its task has been deleted since: the time up to then is logged.
            if pausedAt == nil { pausedAt = min(now, r.savedAt) }
            end(quiet: true)
            return
        }
        let closed = now.timeIntervalSince(r.savedAt)
        if pausedAt == nil, closed >= (keepsRunning ? Self.autoResumeLimit : Self.awayAfter) { pause(at: r.savedAt, reason: "closed") }
        startTimer()
        if !isPaused {
            NoisePlayer.shared.session(on: true)
            if isQuick || isOffScreen { stayAwake(true) }
        }
    }

    func toggleFinished(_ id: String) {
        if let i = finished.firstIndex(of: id) { finished.remove(at: i) } else { finished.append(id) }
        if !picked.isEmpty && doneIDs.count >= picked.count { end() }   // cleared the list: stop the clock
    }

    func addFiveMinutes() { endsAt = endsAt.addingTimeInterval(300); minutes += 5 }

    // MARK: Bonus tasks

    /// How many times this bonus task was done in this session so far.
    func bonusDone(_ id: UUID) -> Int {
        bonusTicks.filter { $0 == id }.count + bonusCredited.filter { $0.hasPrefix(id.uuidString + "|") }.count
    }

    /// Whether it can be ticked (again): not past its limit, counting this session's ticks.
    func canTickBonus(_ t: PlanTask) -> Bool {
        guard running, t.isBonus else { return false }
        guard let left = model.store.task(t.id)?.bonusLeft else { return true }
        return bonusTicks.filter { $0 == t.id }.count < left
    }

    func tickBonus(_ t: PlanTask) { if canTickBonus(t) { bonusTicks.append(t.id) } }

    func untickBonus(_ id: UUID) { if let i = bonusTicks.lastIndex(of: id) { bonusTicks.remove(at: i) } }

    /// A check-off happened (Store.onComplete): a bonus task done while a session runs counts for the session.
    func noteCompleted(_ t: PlanTask, key: String) {
        let id = "\(t.id.uuidString)|\(key)"
        guard running, t.isBonus, !bonusCredited.contains(id), !finished.contains(id) else { return }
        // It was an earlier session's, checked off only now.
        if model.store.focusSessions.contains(where: { $0.finishedIds.contains(id) || ($0.bonusIds ?? []).contains(id) }) { return }
        bonusCredited.append(id)
    }

    /// The ticked bonus tasks as check-offs to reflect on: each gets its own key ("…#2" for a second one today),
    /// and none goes past its task's limit.
    private func tickedBonusOccurrences() -> [Occurrence] {
        let today = Date().startOfDay
        var sim: [UUID: PlanTask] = [:]
        var out: [Occurrence] = []
        for id in bonusTicks {
            guard var t = sim[id] ?? model.store.task(id), t.isBonus, !t.bonusUsedUp else { continue }
            let key = t.nextBonusKey(on: today)
            out.append(Occurrence(task: model.store.task(id) ?? t, day: today, fixedKey: key))
            t.completions[key] = Date()   // only in this copy, to work out the next key
            sim[id] = t
        }
        return out
    }

    private func tick() {
        now = Date()
        let previous = lastTickAt
        lastTickAt = now
        // The timer doesn't run while the Mac sleeps: a long gap is a sleep we didn't hear about.
        if pausedAt == nil, !keepsRunning, now.timeIntervalSince(previous) > 60 { pause(at: previous, reason: "sleep") }
        if let p = pausedAt {
            if autoResume { checkBack(); return }
            // On a break: nothing counts. A reminder every 10 minutes, in case it's turned into something else.
            if now.timeIntervalSince(lastPauseNudge) >= 600 {
                lastPauseNudge = now
                let mins = Int(now.timeIntervalSince(p) / 60)
                model.notifier.deliver(AlertContent(kind: .nudge, title: "Still on a break?",
                    body: "Paused for \(mins) min\(mode == .work ? " from “\(workOccurrence?.task.title ?? "your task")”" : ""). Resume when you're back.",
                    symbol: "pause.circle", tint: .pink), channels: [.banner])
            }
            return
        }
        if now >= endsAt { end(); return }
        if now.timeIntervalSince(savedAt) >= 10 { save() }
        let engine = model.engine
        let away = engine.screenLocked || engine.displayAsleep
        if !keepsRunning {
            // Left the computer: 5 minutes with no input pauses it, from the last input.
            let idle = Self.idle
            if idle < 2 && !away { awaySinceInput = 0 }
            if idle >= Self.awayAfter { pause(at: now.addingTimeInterval(-idle), reason: "away"); return }
        }
        if away {
            // Off the computer, a locked screen is just where it's meant to be.
            if !keepsRunning { awaySeconds += 1; awaySinceInput += 1 }
            return
        }
        if isOffScreen { noteUse(); return }
        let app = NSWorkspace.shared.frontmostApplication?.localizedName
        if model.screenTime.isDistracting(app) {
            distractingSeconds += 1; distractingStreak += 1
            // A nudge after 20 seconds in a distracting app, at most once a minute.
            if distractingStreak >= 20 && now.timeIntervalSince(lastNudge) > 60 {
                lastNudge = now
                let title = mode == .work ? "Back to “\(workOccurrence?.task.title ?? "your task")”" : mode == .quick ? "Back to \(FocusSession.quickTitle(quickTitle, medium?.rawValue))" : "Back to focus: \(clock) left"
                let body = mode != .sprint ? "\(app ?? "This app") is on your distracting list."
                                         : "\(doneIDs.count) of \(picked.count) done. \(app ?? "This app") is on your distracting list."
                model.notifier.deliver(AlertContent(kind: .nudge, title: title, body: body, symbol: "scope", tint: .pink), channels: [.banner])
            }
        } else {
            distractingStreak = 0
        }
    }

    /// Ends the session and logs it. `quiet`: you ended it yourself, so no "Time!" alert.
    func end(quiet: Bool = false) {
        guard running else { return }
        timer?.invalidate(); timer = nil
        running = false
        try? FileManager.default.removeItem(at: Self.runFile)
        NoisePlayer.shared.session(on: false)
        stayAwake(false)
        // Ended while paused: it ended when the break began.
        let end = min(pausedAt ?? Date(), endsAt)
        let elapsed = max(1, Int(end.timeIntervalSince(startedAt)) - pausedSeconds)
        let lost = min(elapsed, awaySeconds + distractingSeconds)
        let percent = Focus.percent(elapsed: elapsed, lost: lost, paused: pausedSeconds)
        // Bonus tasks don't count toward clearing the list; each one finished is worth bonus points instead.
        let ticked = tickedBonusOccurrences()
        let extras = ticked.map(\.id) + bonusCredited
        let actual = Int((Double(elapsed) / 60).rounded())
        // What's already checked off counts now; the rest waits for its check-off (see FocusCredit).
        let claimed = finished.compactMap(occurrence) + ticked
        // (Of a task done several times, the ones checked off during the session count, and what's left is open.)
        let unitTasks = Set(units.compactMap { $0.split(separator: "|").first.map(String.init) })
        var standing = model.store.focusStanding(finished)
        standing.done = standing.done.filter { !unitTasks.contains($0.split(separator: "|").first.map(String.init) ?? "") } + units
        let partial = Set(units.filter { id in
            let tag = id.split(separator: "|").first.map { "\($0)|" } ?? ""
            return picked.first { $0.hasPrefix(tag) }.flatMap(occurrence)?.isDone != true
        }.compactMap { $0.split(separator: "#").first.map(String.init) })
        var s = FocusSession(id: sessionID, startedAt: startedAt, endedAt: end, plannedMinutes: minutes,
                             actualMinutes: actual, picked: picked.count, finished: standing.done.count, points: 0)
        s.finishedIds = standing.done
        s.finishedTitles = standing.done.compactMap { id in id.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) }.flatMap(model.store.task)?.title }
        if !partial.isEmpty { s.partialIds = partial.sorted() }
        s.finished = s.finishedItems()
        let hadUnits = !units.isEmpty
        units = []
        let pending = standing.pending + ticked.map(\.id)
        if !pending.isEmpty { s.pendingIds = pending }
        if !bonusCredited.isEmpty {
            s.bonus = bonusCredited.count; s.bonusIds = bonusCredited
            s.bonusTitles = bonusCredited.compactMap { occurrence($0)?.task.title }
        }
        bonusTicks = []; bonusCredited = []
        s.awaySeconds = awaySeconds; s.distractingSeconds = distractingSeconds; s.focusPercent = percent
        if !pauses.isEmpty { s.pauses = pauses; s.pausedSeconds = pausedSeconds }
        pausedAt = nil; pauseReason = nil; autoResume = false
        if mode == .work {
            s.mode = "work"; s.occurrenceID = workID; s.title = workOccurrence?.task.title
            workID = nil
        }
        if mode == .quick {
            s.mode = "quick"; s.medium = medium?.rawValue; s.title = quickTitle.isEmpty ? nil : quickTitle
        } else if mode == .work { s.medium = medium?.rawValue }
        s.goal = goal; s.challenge = challenge?.rawValue; s.guess = guess
        if challenge != nil, hardTask { s.hard = true }
        goal = nil; challenge = nil; guess = nil; hardTask = false
        // Work and quick sessions also score the time spent, like study sessions; sprints score what they finish.
        s.points = (s.scoresTime ? Focus.studyPoints(minutes: actual, focusPercent: percent) : 0) + s.finishScore(model.store.isBonusOccurrence)
        // Under a minute of work (picked by mistake, switched straight away) isn't worth a record.
        if s.scoresTime && elapsed < 60 && finished.isEmpty && !hadUnits && extras.isEmpty { mode = .sprint; medium = nil; return }
        model.store.saveFocusSession(s)
        result = s
        let quick = mode == .quick, dark = medium == .offscreen
        mode = .sprint; medium = nil
        if quiet { return }
        if quick {
            // Nobody is looking at the screen: it makes a sound, and the display comes on.
            if dark { wakeDisplay() }
            model.notifier.deliver(AlertContent(kind: .nudge, title: "Time is up: \(s.quickTitle)", body: "\(actual) min · \(percent)% focused · +\(s.points) points.", symbol: "scope", tint: .pink),
                                   channels: model.store.settings.defaultChannels.union([.notification, .sound]))
            model.screen = .focus
            return
        }
        // Time's up: the reflections for what you finished come up right away, over everything, until they're written.
        model.walls.reflect(on: claimed)
        model.notifier.deliver(AlertContent(kind: .nudge, title: "Focus session over: \(finished.count) ticked\(extras.isEmpty ? "" : " + \(extras.count) bonus")",
                                            body: "\(percent)% focused · +\(s.points) points. Each task you ticked gives its points when you check it off with a reflection.",
                                            symbol: "scope", tint: .pink), channels: model.store.settings.defaultChannels)
        model.screen = .focus
        model.windows.showMain()
    }

    /// "taskID|yyyy-MM-dd" → the occurrence. A bonus task's keeps its particular check-off ("…#2").
    func occurrence(_ id: String) -> Occurrence? {
        let parts = id.split(separator: "|").map(String.init)
        guard parts.count == 2, let uuid = UUID(uuidString: parts[0]), let t = model.store.task(uuid),
              let day = DateKey.date(parts[1]) else { return nil }
        return Occurrence(task: t, day: day, fixedKey: t.isBonus ? parts[1] : nil)
    }
}
