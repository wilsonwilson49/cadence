import AppKit
import ServiceManagement
import SwiftUI

enum Screen: String, CaseIterable, Identifiable {
    case home, today, week, month, todo, projects, time, study, flashcards, notes, reminders, habits, reflections, focus, screentime, booking, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "Home"
        case .today: return "Today"
        case .week: return "Week"
        case .month: return "Month"
        case .todo: return "To-Do List"
        case .projects: return "Projects"
        case .time: return "Time Management"
        case .study: return "Study"
        case .flashcards: return "Flashcards"
        case .notes: return "Notes"
        case .reminders: return "Reminders"
        case .reflections: return "Reflections"
        case .habits: return "Habits"
        case .focus: return "Focus"
        case .screentime: return "Screen Time"
        case .booking: return "Booking"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .home: return "house"
        case .today: return "sun.max"
        case .week: return "calendar.day.timeline.left"
        case .month: return "calendar"
        case .todo: return "checklist"
        case .projects: return "square.stack.3d.up"
        case .time: return "hourglass"
        case .study: return "graduationcap"
        case .flashcards: return "rectangle.on.rectangle.angled"
        case .notes: return "note.text"
        case .reminders: return "bell.badge"
        case .reflections: return "text.quote"
        case .habits: return "arrow.triangle.2.circlepath.circle"
        case .focus: return "scope"
        case .screentime: return "desktopcomputer"
        case .booking: return "person.crop.circle.badge.clock"
        case .settings: return "gearshape"
        }
    }
}

/// Owns the app's long-lived objects and the navigation state shared by all windows.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let store: Store
    let google: GoogleCalendar
    let sync: SyncService
    let calendly = CalendlyService()
    private(set) lazy var importer = CalendarImporter(model: self)
    let notifier = Notifier.shared
    let windows = WindowManager()
    private(set) lazy var engine = ReminderEngine(model: self)
    private(set) lazy var screenTime = ScreenTimeTracker(model: self)
    private(set) lazy var focus = FocusEngine(model: self)
    private(set) lazy var study = StudyEngine(model: self)
    /// Notes in Google Docs.
    private(set) lazy var docs = NoteDocs(sync: sync)
    private(set) lazy var nag = NagEngine(model: self)
    /// Full-screen walls (focus reflections, the screen-time decision, "what happened while you were away?").
    private(set) lazy var walls = Walls(model: self)
    /// Screen time walls: the allowance after you sit down, and the away check.
    private(set) lazy var guardian = ScreenGuard(model: self)

    @Published var screen: Screen = .home { didSet { if screen != .week { weekSelection = [:]; weekSelecting = false } } }
    /// Week calendar: tasks picked for changing all at once (by occurrence id), and whether a plain click picks.
    @Published var weekSelection: [String: Occurrence] = [:]
    @Published var weekSelecting = false
    /// Week calendar: what the mouse is over (not published: hovering shouldn't redraw anything).
    var weekHoverOcc: Occurrence?
    var weekHoverPoint: (day: Date, minutes: Int?)?
    var weekClipboard: [PlanTask] = []
    var weekUndo: [[PlanTask]] = []
    /// Week calendar: a click picks instead of opening details while Select is on or ⌘/⇧ is held.
    func weekPick(_ item: CalendarItem) -> Bool {
        guard screen == .week, case .task(let o) = item else { return false }
        let mods = NSEvent.modifierFlags
        guard weekSelecting || mods.contains(.command) || mods.contains(.shift) else { return false }
        if weekSelection[o.id] != nil { weekSelection[o.id] = nil } else { weekSelection[o.id] = o }
        return true
    }
    @Published var reflectionTarget: Occurrence?
    /// Find (⌘K) is open.
    @Published var finding = false
    /// The To-Do list shows only tasks with this tag ("" = all).
    @Published var todoTag = ""
    /// True when the open reflection is for "didn't do it" rather than a check-off.
    @Published var reflectionMissed = false
    /// Filled in as "how long it took" on the reflection form (from a work session).
    @Published var reflectionMinutes: Int?
    /// Opens on "Part of it".
    @Published var reflectionPart = false
    @Published var editingTask: PlanTask?
    /// A new task or habit started from a list goes in that list (the editor's List picker starts on it).
    var editingListID: UUID?
    /// The list open on the To-Do List screen (nil = everything).
    @Published var todoListID: UUID?
    /// The project open on the Projects screen (nil = the list of projects).
    @Published var openProjectID: UUID?
    /// Onboarding (OnboardingView) is open; `onboardingRetake` when it was opened from Settings › Pressure.
    @Published var onboarding = false
    var onboardingRetake = false
    var onboardingPage: Int?

    private init() {
        store = Store(directory: LaunchOptions.dataDirectory)
        google = GoogleCalendar(store: store)
        sync = SyncService(store: store)
        // Google through the website: the Mac reuses the account's Google connection.
        google.serverCall = { [unowned sync] method, path, query, body in
            try await sync.apiCall(method, path, query: query, body: body)
        }
        sync.onSignedIn = { [unowned google] in Task { await google.checkServer() } }
        sync.onSignedOut = { [unowned google] in google.resetServerMode() }
        // A bonus task checked off while a focus session runs counts for the session.
        store.onComplete = { [unowned self] t, key in self.focus.noteCompleted(t, key: key) }
        store.onUnits = { [unowned self] t, _, ids in self.focus.noteUnits(t, ids: ids) }
        store.onUnitBack = { [unowned self] id in self.focus.noteUnitBack(id) }
        // Checking off (or unchecking) a Google Tasks item updates it in Google.
        store.onGoogleTaskChange = { [unowned google] t, status in
            Task { try? await google.updateGoogleTask(listID: t.sourceCalendar ?? "@default", taskID: t.googleTaskID ?? "", fields: ["status": status]) }
        }
    }

    func start() {
        windows.model = self
        notifier.setup(model: self)
        google.restore()
        engine.start()
        screenTime.start()
        nag.start()
        guardian.start()
        _ = study   // resumes a study session that was running when Cadence quit
        focus.restore()   // and a focus session
        if focus.running { screen = .focus }
        LoginItem.applyDefault()
        sync.start()
        calendly.restore()
        importer.start()
        #if DEBUG
        DebugDriver.prepare(self)
        #endif
        // Opened at login (or by the keep-alive agent): stay in the menu bar; the check-in below still appears.
        // A copy that just took over from another opens the window, since you were using it.
        let quiet = LaunchOptions.has("-background") || (AppDelegate.launchedAtLogin && StayRunning.dockMode != .always)
        if StayRunning.tookOver || !quiet { windows.showMain() } else { windows.updateDockIcon() }
        // (Not the first time: onboarding comes first.)
        if store.settings.checkInOnLaunch && !store.settings.pressureMode.isEmpty && !LaunchOptions.has("-noCheckIn") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.engine.triggerCheckIn(reason: .launch) }
        }
        #if DEBUG
        DebugDriver.run(self)
        #endif
    }

    // MARK: Actions used across views

    /// Opens onboarding once, until a pressure mode has been picked on any device. When signed in it waits for the
    /// first sync, so a mode picked on another device arrives first.
    func checkOnboarding() {
        guard !onboarding, store.settings.pressureMode.isEmpty, !LaunchOptions.has("-noOnboarding") else { return }
        guard !sync.isSignedIn || sync.lastSynced != nil else { return }
        onboardingRetake = false
        onboarding = true
    }

    /// The onboarding questions again, from Settings › Pressure.
    func retakeOnboarding() {
        onboardingRetake = true; onboardingPage = nil
        onboarding = true
        windows.showMain()
    }

    func newTask(on day: Date = Date(), minutes: Int? = nil, list: UUID? = nil) {
        editingListID = list
        editingTask = PlanTask(title: "", startDate: day.startOfDay, timeMinutes: minutes,
                               channels: store.settings.defaultChannels).withDefaults(store.settings)
        windows.showMain()
    }

    /// Start a new task at a moment inside an existing task or event, so its
    /// reminders fire while the other one is still going.
    func newTask(at moment: Date) {
        let m = moment.minutesSinceMidnight / 5 * 5
        newTask(on: moment, minutes: min(m, 23 * 60 + 55))
    }

    /// A new event: next whole hour (or 9 AM on other days), one hour, 10-minute heads-up.
    func newEvent(on day: Date = Date(), minutes: Int? = nil) {
        let now = Date()
        let m = minutes ?? (day.isSameDay(now) ? min(23 * 60, (Calendar.current.component(.hour, from: now) + 1) * 60) : 9 * 60)
        var t = PlanTask(title: "", startDate: day.startOfDay, timeMinutes: m, durationMinutes: 60,
                         reminderOffsets: [10], channels: store.settings.defaultChannels, color: .teal)
        t.kind = "event"
        t.busy = true   // events you make here start closed
        editingTask = t
        windows.showMain()
    }

    /// A new habit: daily, building something new (or replacing a bad habit from the scorecard).
    func newHabit(style: String = "build", replaces: String? = nil, list: UUID? = nil) {
        var t = PlanTask(title: "", startDate: Date().startOfDay, recurrence: Recurrence(frequency: .daily),
                         channels: store.settings.defaultChannels, color: store.list(list)?.color ?? .green)
        editingListID = list
        t.kind = "habit"; t.busy = false
        var h = HabitInfo(); h.style = style; h.replaces = replaces
        t.habit = h
        editingTask = t
        windows.showMain()
    }

    /// Quick edit from any calendar (week, month, booking): new title, start, length or open/closed.
    /// nil leaves a field as it is. A repeating item keeps its days and moves every repeat to the new time.
    /// Changes to events synced with Google go to Google too.
    func applyEdit(_ item: CalendarItem, title: String? = nil, start: Date? = nil, minutes: Int? = nil, busy: Bool? = nil) {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch item {
        case .task(let occ):
            guard var t = store.task(occ.task.id) else { return }
            if let title, !title.isEmpty { t.title = title }
            let fixedDays = t.recurrence.isRepeating || t.isLongTerm || t.isCycle
            if let start {
                if !fixedDays {
                    if t.isDayTask { t.dueDate = start.startOfDay }
                    t.startDate = start.startOfDay
                }
                t.timeMinutes = start.minutesSinceMidnight
            }
            if let minutes { t.durationMinutes = max(5, minutes) }
            if let busy { t.busy = busy }
            guard t != store.task(t.id) else { return }
            store.upsert(t)
            if t.source == "google", let eid = t.googleEventID, google.isConnected {
                let s = t.timeMinutes.map { dayAt(fixedDays ? occ.day : t.startDate, minutes: $0) }
                let moveTime = !fixedDays && (start != nil || minutes != nil) && s != nil
                Task { try? await google.patch(calendarID: t.sourceCalendar ?? "primary", eventID: eid, title: title.flatMap { $0.isEmpty ? nil : $0 },
                                               start: moveTime ? s : nil, end: moveTime ? s?.adding(minutes: t.durationMinutes) : nil, busy: busy) }
            }
        case .google(let e):
            let raw = e.id.split(separator: "|", maxSplits: 1).last.map(String.init) ?? e.id
            let s = start ?? e.start
            let len = minutes.map { TimeInterval($0 * 60) } ?? e.end.timeIntervalSince(e.start)
            let moved = !e.isAllDay && (start != nil || minutes != nil)
            Task { try? await google.patch(calendarID: e.calendarID, eventID: raw, title: title.flatMap { $0.isEmpty ? nil : $0 },
                                           start: moved ? s : nil, end: moved ? s.addingTimeInterval(len) : nil, busy: busy) }
        }
    }

    /// Deletes a Google Calendar event shown on the calendars.
    func deleteGoogleEvent(_ e: GoogleEvent) {
        let raw = e.id.split(separator: "|", maxSplits: 1).last.map(String.init) ?? e.id
        Task { try? await google.deleteEvent(calendarID: e.calendarID, eventID: raw) }
    }

    func edit(_ task: PlanTask) {
        editingListID = nil
        editingTask = store.task(task.id) ?? task
        windows.showMain()
    }

    /// Opens a list on the To-Do List screen (nil: everything).
    func openList(_ id: UUID?) {
        todoListID = id
        screen = .todo
        windows.showMain()
    }

    /// Completing requires a reflection, so "checking" an item opens the reflection form.
    func toggle(_ occ: Occurrence) {
        if occ.isDone { store.uncomplete(occ) } else { beginReflection(occ) }
    }

    func beginReflection(_ occ: Occurrence, missed: Bool = false, minutes: Int? = nil, part: Bool = false) {
        windows.showMain()
        reflectionMissed = missed
        reflectionMinutes = missed ? nil : minutes
        reflectionPart = part
        // Re-read the task so the sheet sees the latest state.
        if let t = store.task(occ.task.id) { reflectionTarget = Occurrence(task: t, day: occ.day, fixedKey: occ.fixedKey) }
    }

    /// The X box: "didn't do it / couldn't" asks why; clicking it again undoes it.
    func toggleMissed(_ occ: Occurrence) {
        if occ.isMissed { store.unmiss(occ) } else { beginReflection(occ, missed: true) }
    }

    /// Focus › Work: latches onto this task right away (headline, clock, blocking) and shows it.
    func workOn(_ occ: Occurrence) {
        focus.startWork(occ)
        screen = .focus
        windows.showMain()
    }

    func openChecklist() {
        screen = .today
        windows.showMain()
    }
}

/// The main window and check-in window are managed with AppKit so they can be
/// reopened from anywhere (menu bar, notifications, wake events).
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    weak var model: AppModel?
    private(set) var mainWindow: NSWindow?
    private(set) var checkInWindow: NSWindow?
    private var checkInReason = ""

    private func inject<V: View>(_ view: V) -> some View {
        let m = model ?? AppModel.shared
        return view.environmentObject(m).environmentObject(m.store).environmentObject(m.google)
            .environmentObject(m.engine).environmentObject(m.sync)
            .environmentObject(m.calendly).environmentObject(m.importer)
            .environmentObject(m.focus).environmentObject(m.screenTime).environmentObject(m.study).environmentObject(m.docs)
            .tint(Theme.accent)
            .modifier(AppFontScope())
    }

    // MARK: Running in the background

    /// The Dock icon follows Settings › Running: while a window is open (default), never, or always.
    /// Cadence keeps running in the menu bar either way.
    func updateDockIcon() {
        let visible = [mainWindow, checkInWindow].contains { $0?.isVisible == true }
        let policy: NSApplication.ActivationPolicy
        switch StayRunning.dockMode {
        case .never: policy = .accessory
        case .always: policy = .regular
        case .window: policy = visible ? .regular : .accessory
        }
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        if policy == .regular { AppIconArt.applyToDock() }
    }

    /// ⌘Q with "⌘Q closes the windows" on: everything goes away except the menu bar icon.
    func closeAll() {
        mainWindow?.close()
        checkInWindow?.orderOut(nil)
        updateDockIcon()
    }

    func windowWillClose(_ notification: Notification) {
        // Let the window finish closing, then drop the Dock icon if nothing else is open.
        DispatchQueue.main.async { [weak self] in self?.updateDockIcon() }
    }

    func showMain() {
        if !LaunchOptions.has("-noActivate") && StayRunning.dockMode != .never { NSApp.setActivationPolicy(.regular); AppIconArt.applyToDock() }
        if mainWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Ostinary"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 900, height: 600)
            w.contentViewController = NSHostingController(rootView: inject(RootView()))
            w.setContentSize(NSSize(width: 1180, height: 760))
            w.center()
            w.setFrameAutosaveName("CadenceMain")
            w.delegate = self
            mainWindow = w
        }
        if !LaunchOptions.has("-noActivate") { NSApp.activate(ignoringOtherApps: true) }
        if LaunchOptions.has("-noActivate") { mainWindow?.orderFront(nil) } else { mainWindow?.makeKeyAndOrderFront(nil) }
    }

    func showCheckIn(reason: String) {
        checkInReason = reason
        let root = inject(CheckInView(reason: reason, onClose: { [weak self] in self?.closeCheckIn() }))
        if let w = checkInWindow {
            (w.contentViewController as? NSHostingController<AnyView>)?.rootView = AnyView(root)
        } else {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
                             styleMask: [.titled, .closable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.level = .floating
            w.delegate = self
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.contentViewController = NSHostingController(rootView: AnyView(root))
            w.setContentSize(NSSize(width: 560, height: 620))
            checkInWindow = w
        }
        checkInWindow?.center()
        if !LaunchOptions.has("-noActivate") { NSApp.activate(ignoringOtherApps: true) }
        checkInWindow?.makeKeyAndOrderFront(nil)
    }

    func closeCheckIn() {
        checkInWindow?.orderOut(nil)
        model?.engine.resetNudgeTimer()
        updateDockIcon()
    }
}

/// Opening at login is on by default. Once you change it in Settings, Cadence leaves your choice alone.
enum LoginItem {
    private static let choiceKey = "loginItemUserChoice"

    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// First launches (and copies that were never registered) turn it on, unless you've turned it off.
    /// Test runs (-dataDir) never touch your login items.
    static func applyDefault() {
        guard !LaunchOptions.has("-dataDir"), !UserDefaults.standard.bool(forKey: choiceKey) else { return }
        switch SMAppService.mainApp.status {
        case .enabled, .requiresApproval: return
        default: try? SMAppService.mainApp.register()
        }
    }

    /// From the Settings switch: remembered, so the default never overrides it.
    static func set(_ on: Bool) throws {
        UserDefaults.standard.set(true, forKey: choiceKey)
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
