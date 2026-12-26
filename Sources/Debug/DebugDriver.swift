#if DEBUG
import AppKit
import SwiftUI

/// Launch-argument hooks for headless verification (GUI scripting is unavailable on this Mac):
///   -dataDir <path>   use a separate data folder
///   -demo             seed sample tasks/reflections into an empty store
///   -noBlock          never hide apps or redirect browser tabs (use for every test copy)
///   -screen <name>    open a sidebar screen (today|week|month|todo|reflections|booking|settings)
///   -list [n]         open list n (from 0) on the To-Do List screen; -demo adds two sample lists
///   -coverTest        checks the full-screen cover with invisible windows, prints the results, then quits with ⌥⌘Q
///   -onboarding [n]   show onboarding (at page n: 0 welcome, 1–4 questions, 5 the modes); test copies skip it otherwise
///   -checkin          show the check-in window
///   -banner           show a sample on-screen banner
///   -reflect          open the reflection sheet for the first open item today
///   -edit             open the task editor for the first recurring task
///   -tick             run the reminder engine once with a fake "nudge due" state
/// The app writes "<title> <windowNumber>" lines to <dataDir>/windows.txt for `screencapture -l`.
@MainActor
enum DebugDriver {
    private static func timesTest(_ model: AppModel) {
        var lastInput = Date()
        FocusEngine.idleOverride = { Date().timeIntervalSince(lastInput) }
        let f = model.focus, st = model.store, text = (0..<20).map { "word\($0)" }.joined(separator: " ")
        func say(_ s: String) { print(s); fflush(stdout) }
        func at(_ s: Double, _ step: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: step) }
        var t = PlanTask(title: "Problems", startDate: Date().startOfDay, channels: []).withDefaults(st.settings)
        t.times = 3
        func occ() -> Occurrence { Occurrence(task: st.task(t.id)!, day: Date().startOfDay) }
        at(1) { st.upsert(t); f.startWork(occ()); say("work: \(f.isWorking)") }
        at(3) { st.completeSome(occ(), reflections: [text]); say("one: \(occ().unitsDone) of 3, units \(f.units.count), still working \(f.isWorking)") }
        at(4) { st.takeBack(occ()); say("taken back: units \(f.units.count)"); st.completeSome(occ(), reflections: [text, text]); say("two: \(occ().unitsDone) of 3, units \(f.units.count)") }
        at(5) { f.end(quiet: true); let r = f.result!; say("stopped: finished \(r.finished), ids \(r.finishedIds.count), partial \(r.partialIds?.count ?? 0), points \(r.points) (expect 0, 2, 1, 30)") }
        at(6) { f.startWork(occ()) }
        at(8) { st.completeSome(occ(), reflections: [text]) }
        at(9) { let r = f.result!; say("last one: running \(f.running), finished \(r.finished), points \(r.points) (expect false, 1, 35)") }
        at(10) { f.startQuick(.paper, title: "Essay", minutes: nil); lastInput = Date().addingTimeInterval(-600); say("paper: quick \(f.isQuick), clock \(f.clock)") }
        at(13) { say("paper, 10 min without input: paused \(f.isPaused), away \(f.awaySeconds) (expect false, 0)"); f.end(quiet: true); say("under a minute: saved \(st.focusSessions.contains { $0.isQuick }) (expect false)") }
        at(14) { f.startQuick(.offscreen, minutes: 1); say("off screen \(f.isOffScreen), clock \(f.clock)") }
        let use = Timer(timeInterval: 0.5, repeats: true) { _ in lastInput = Date() }
        at(15) { RunLoop.main.add(use, forMode: .common) }
        at(22) { say("7 s of use: away \(f.awaySeconds) (expect 0)") }
        at(31) { use.invalidate(); lastInput = Date().addingTimeInterval(-5); say("16 s of use: away \(f.awaySeconds) (expect about 6)") }
        at(40) { say("9 s later: away \(f.awaySeconds) (no more), paused \(f.isPaused)") }
        at(76) {
            let r = f.result
            say("time up: running \(f.running), mode \(r?.mode ?? "-"), medium \(r?.medium ?? "-"), \(r?.focusPercent ?? -1)%, title \(r?.quickTitle ?? "-"), saved \(st.focusSessions.contains { $0.isQuick })")
            exit(0)
        }
    }

    private static func awayTest(_ model: AppModel) {
        var lastInput = Date()
        FocusEngine.idleOverride = { Date().timeIntervalSince(lastInput) }
        let f = model.focus
        let t0 = Date()
        func log(_ what: String) {
            let p = f.pausedAt.map { String(format: "%.1f", $0.timeIntervalSince(t0)) } ?? "-"
            print(String(format: "[%5.1f] %@ · paused=%@ at %@ reason=%@ elapsed=%d away=%d", Date().timeIntervalSince(t0), what,
                         f.isPaused ? "yes" : "no", p, f.pauseReason ?? "-", f.elapsedSeconds, f.awaySeconds))
            fflush(stdout)
        }
        func at(_ s: Double, _ step: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: step) }
        at(1) {
            guard let o = model.store.todayChecklist().first(where: { !$0.isResolved && !$0.isEvent }) else { print("no task"); exit(1) }
            if let i = model.store.tasks.firstIndex(where: { $0.id == o.task.id }) { model.store.tasks[i].offComputer = nil }
            f.startWork(o); lastInput = Date(); log("started work on “\(o.task.title)”, using the computer")
        }
        at(3) { lastInput = Date(); log("left the computer") }
        at(5) { log("2 s away (not yet)") }
        at(7.5) { log("4.5 s away: expect paused from ~3.0, reason away") }
        at(9) { lastInput = Date(); log("back (input)") }
        at(10.5) { log("expect running again, pause 3.0–9.0 left out") }
        at(11) { lastInput = Date().addingTimeInterval(-1); NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil); log("Mac goes to sleep: expect paused from ~10.0, reason sleep") }
        at(12.5) { lastInput = Date(); log("input before it's actually asleep: expect still paused") }
        at(14) { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil); lastInput = Date(); log("woke up, input") }
        at(15.5) { log("expect running again") }
        at(16) { lastInput = Date(); log("left again") }
        at(25) { log("9 s away, past the 6 s limit") }
        at(25.5) { lastInput = Date(); log("back") }
        at(27) { log("expect still paused (waited too long), reason kept") }
        at(28) { f.resume(); log("resumed by hand") }
        at(30) {
            print("session 1 counted:", f.liveSegments.map { String(format: "%.1f–%.1f", $0.start.timeIntervalSince(t0), $0.end.timeIntervalSince(t0)) }.joined(separator: ", "),
                  "· paused \(f.totalPausedSeconds) s")
            f.end(quiet: true)
            guard let o = model.store.todayChecklist().first(where: { !$0.isResolved && !$0.isEvent }),
                  let i = model.store.tasks.firstIndex(where: { $0.id == o.task.id }) else { exit(1) }
            model.store.tasks[i].offComputer = true
            f.startWork(Occurrence(task: model.store.tasks[i], day: o.day)); lastInput = Date()
            log("off-computer task: started, then walked away")
        }
        at(36) { log("6 s away: expect NOT paused (off the computer), away 0") }
        at(37) { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil); log("sleep: expect NOT paused") }
        at(38) { f.end(quiet: true); print("done"); fflush(stdout); exit(0) }
    }

    /// Off-computer work switched on and off, and pauses in the focus score.
    private static func offTest(_ model: AppModel) {
        var lastInput = Date()
        FocusEngine.idleOverride = { Date().timeIntervalSince(lastInput) }
        let f = model.focus, st = model.store, today = Date().startOfDay
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "PASS" : "FAIL", what, "· paused \(f.isPaused), away \(f.awaySeconds), \(f.focusPercent)%"); fflush(stdout)
        }
        func at(_ s: Double, _ step: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: step) }
        func add(_ title: String, _ place: FocusMedium?) -> Occurrence {
            var t = PlanTask(title: title, startDate: today, channels: []).withDefaults(st.settings)
            t.setWorkPlace(place); st.upsert(t)
            return Occurrence(task: t, day: today)
        }
        let desk = add("Desk", nil), paper = add("Paper", .paper), dark = add("Dark", .offscreen)
        at(1) { f.startWork(desk); lastInput = Date(); check(!f.isOffComputer && !f.keepsRunning, "a task at the computer: off") }
        at(2) { f.setOffComputer(true); check(f.isOffComputer && f.keepsRunning, "switched on") }
        at(8) { check(!f.isPaused && f.focusPercent == 100, "6 s without input: still running") }
        at(8.5) { lastInput = Date(); f.setOffComputer(false); check(!f.isOffComputer && f.medium == nil, "switched off") }
        at(13) { check(f.isPaused && f.pauseReason == "away", "4.5 s without input: paused") }
        at(13.5) { lastInput = Date() }
        at(15) {
            let want = Focus.percent(elapsed: f.elapsedSeconds, lost: 0, paused: f.totalPausedSeconds)
            check(!f.isPaused && f.totalPausedSeconds >= 4 && f.focusPercent == want && want < 100, "back: \(f.elapsedSeconds) s worked, \(f.totalPausedSeconds) s paused lowers the score")
            f.startWork(paper); check(f.isOffComputer && f.offComputer == nil, "a task on paper: on by itself, and the last session's switch is gone")
            f.setOffComputer(false); check(!f.keepsRunning, "and it can be switched off")
            f.startWork(dark); check(f.isOffScreen && !f.isOffComputer, "an off-screen task: its own rules")
            f.setOffComputer(false); check(!f.isOffScreen && !f.keepsRunning, "switched off: like any other task")
            f.setOffComputer(true); check(f.isOffScreen, "back on: off screen again")
            f.start(minutes: 10, picked: [desk.id, dark.id]); check(f.isOffComputer && !f.isOffScreen, "a sprint with an off-screen task: on")
            f.start(minutes: 10, picked: [desk.id]); lastInput = Date(); check(!f.isOffComputer, "a sprint at the computer: off")
        }
        for x in [17.0, 19.0] { at(x) { lastInput = Date() } }   // (at the computer until the pause)
        at(20) { f.pause() }
        at(28) { f.resume(); lastInput = Date() }
        at(29) {
            let e = f.elapsedSeconds, p = f.totalPausedSeconds
            f.end(quiet: true)
            let r = f.result
            check(r?.focusPercent == Focus.percent(elapsed: e, lost: 0, paused: p) && (r?.focusPercent ?? 100) < 70 && r?.pausedSeconds == p,
                  "saved: \(e) s worked and \(p) s paused by hand = \(r?.focusPercent ?? -1)%")
            check([(40, 0, 0), (40, 0, 5), (40, 0, 10), (30, 0, 30), (40, 4, 0), (40, 4, 10), (10, 20, 0), (0, 0, 5)]
                .map { Focus.percent(elapsed: $0.0 * 60, lost: $0.1 * 60, paused: $0.2 * 60) } == [100, 94, 89, 67, 90, 80, 0, 1], "the same scores as the web")
            exit(0)
        }
    }

    private static func keepLaunch(_ model: AppModel, _ step: String) {
        let f = model.focus
        func say(_ what: String) {
            print(what, "· running \(f.running), “\(f.workOccurrence?.task.title ?? "-")”, \(f.elapsedSeconds) s since \(Int(f.startedAt.timeIntervalSince1970)), paused \(f.isPaused), screen \(model.screen)"); fflush(stdout)
        }
        if step == "check" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { say("reopened") }; return }
        let t = PlanTask(title: "Calculus set 4", startDate: Date().startOfDay, channels: []).withDefaults(model.store.settings)
        model.store.upsert(t)
        f.startWork(Occurrence(task: t, day: t.startDate)); say("started")
        if step == "quit" { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { say("quitting"); NSApp.terminate(nil) } }
    }

    private static func keepTest(_ model: AppModel) {
        var idle = 100.0
        FocusEngine.idleOverride = { idle }
        let st = model.store, today = Date().startOfDay
        var fails = 0
        func check(_ ok: Bool, _ what: String, _ f: FocusEngine? = nil) {
            if !ok { fails += 1 }
            print(ok ? "PASS" : "FAIL", what, f.map { "· \($0.elapsedSeconds / 60) min worked, paused \($0.isPaused) (\($0.pauseReason ?? "-")), \($0.totalPausedSeconds) s paused before, \($0.focusPercent)%" } ?? ""); fflush(stdout)
        }
        func at(_ s: Double, _ step: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: step) }
        func add(_ title: String, _ change: (inout PlanTask) -> Void = { _ in }) -> Occurrence {
            var t = PlanTask(title: title, startDate: today, channels: []).withDefaults(st.settings)
            change(&t); st.upsert(t)
            return Occurrence(task: t, day: today)
        }
        func text(_ r: FocusRun) -> String {
            let e = JSONEncoder(); e.outputFormatting = .sortedKeys
            var r = r; r.savedAt = .distantPast
            return String(decoding: (try? e.encode(r)) ?? Data(), as: UTF8.self)
        }
        func onDisk() -> FocusRun? { (try? Data(contentsOf: FocusEngine.runFile)).flatMap { try? JSONDecoder().decode(FocusRun.self, from: $0) } }
        /// Starts a session, makes it `worked` minutes old, closes Ostinary for `closed` minutes, opens it again.
        func reopen(worked: Double, closed: Double, meanwhile: () -> Void = {}, _ begin: (FocusEngine) -> Void) -> FocusEngine {
            let a = FocusEngine(model: model)
            begin(a); a.save()
            guard var r = onDisk() else { check(false, "nothing was saved"); return a }
            a.end(quiet: true)
            if onDisk() != nil { check(false, "still on disk after the session ended") }
            let gone = closed * 60, old = gone + worked * 60
            r.savedAt -= gone; r.pausedAt = r.pausedAt.map { $0 - gone }
            r.startedAt -= old; r.endsAt -= old
            try? JSONEncoder().encode(r).write(to: FocusEngine.runFile)
            meanwhile()
            let b = FocusEngine(model: model); b.restore()
            return b
        }
        func near(_ a: Int, _ b: Int) -> Bool { abs(a - b) <= 3 }
        let desk = add("Desk"), two = add("Two"), three = add("Three"), gone = add("Gone")
        let bonus = add("Bonus") { $0.kind = "bonus"; $0.bonusLimit = 3 }

        let short = reopen(worked: 40, closed: 0.3) { $0.startWork(desk) }
        check(short.isWorking && short.workID == desk.id && !short.isPaused && near(short.elapsedSeconds, 2418) && short.focusPercent == 100, "closed 20 s: carries on", short)
        let four = reopen(worked: 40, closed: 4) { $0.startWork(desk) }
        check(four.isWorking && !four.isPaused && near(four.elapsedSeconds, 44 * 60), "closed 4 min: carries on", four)
        let twenty = reopen(worked: 40, closed: 20) { $0.startWork(desk) }
        check(twenty.isPaused && twenty.pauseReason == "closed" && near(twenty.elapsedSeconds, 2400) && near(twenty.pauseSeconds, 1200), "closed 20 min: paused from when it closed", twenty)
        let hours = reopen(worked: 40, closed: 180) { $0.startWork(desk) }
        check(hours.isPaused && near(hours.elapsedSeconds, 2400), "closed 3 h: paused", hours)
        let mine = reopen(worked: 40, closed: 20) { $0.startWork(desk); $0.pause() }
        check(mine.isPaused && mine.pauseReason == nil, "paused by hand before closing: still your pause", mine)
        let sprint = reopen(worked: 10, closed: 20) {
            $0.start(minutes: 60, picked: [desk.id, two.id, three.id]); $0.toggleFinished(two.id); $0.tickBonus(bonus.task); $0.setOffComputer(true)
        }
        check(sprint.running && sprint.mode == .sprint && !sprint.isPaused && sprint.finished == [two.id] && sprint.picked.count == 3 && sprint.bonusTicks == [bonus.task.id]
              && sprint.isOffComputer && near(sprint.secondsLeft, 1800), "an off-computer sprint, closed 20 min: ran on, its ticks and switch kept", sprint)
        let offLong = reopen(worked: 10, closed: 90) { $0.startWork(desk); $0.setOffComputer(true) }
        check(offLong.isPaused && offLong.isOffComputer && near(offLong.elapsedSeconds, 600), "off-computer work, closed 90 min: paused", offLong)
        let over = reopen(worked: 24, closed: 3) { $0.start(minutes: 25, picked: [desk.id]) }
        check(over.running, "a 25 min sprint whose time ran out while closed", over)
        let quick = reopen(worked: 10, closed: 20) { $0.startQuick(.paper, title: "Essay", minutes: nil) }
        check(quick.isQuick && quick.quickTitle == "Essay" && quick.medium == .paper && quick.noLimit && !quick.isPaused && near(quick.elapsedSeconds, 1800), "quick focus on paper, closed 20 min: ran on", quick)
        let before = st.focusSessions.count
        let deleted = reopen(worked: 40, closed: 20, meanwhile: { st.delete(taskID: gone.task.id) }) { $0.startWork(gone) }
        check(!deleted.running && deleted.result?.actualMinutes == 40 && st.focusSessions.count == before + 1 && onDisk() == nil, "its task was deleted meanwhile: 40 min logged, nothing running")

        // Every field comes back.
        let full = FocusRun(savedAt: Date(), sessionID: UUID(), mode: "work", startedAt: Date() - 3000.25, endsAt: Date() + 9000.5, minutes: 480, picked: [desk.id], finished: [two.id],
                            workID: desk.id, medium: "paper", quickTitle: "q", noLimit: true, offComputer: false, awaySeconds: 11, distractingSeconds: 22, bonusTicks: [bonus.task.id],
                            bonusCredited: ["b|1"], units: ["u|1#2"], unitMark: 33, pausedAt: Date() - 100.125, pausedSeconds: 44, pauses: [FocusPause(start: Date() - 2000, end: Date() - 1956, reason: "away")],
                            pauseReason: "sleep", autoResume: true, goal: "goal", challenge: "estimate", guess: 55, hardTask: true)
        try? JSONEncoder().encode(full).write(to: FocusEngine.runFile)
        let all = FocusEngine(model: model); all.restore(); all.save()
        check(onDisk().map(text) == text(full), "every field is the same after a round trip")
        all.end(quiet: true)
        try? Data("not json".utf8).write(to: FocusEngine.runFile)
        let bad = FocusEngine(model: model); bad.restore()
        check(!bad.running && !FileManager.default.fileExists(atPath: FocusEngine.runFile.path), "an unreadable file is ignored and removed")

        at(3) {
            check(twenty.isPaused, "nobody at the Mac yet: the 20 min one still waits", twenty)
            check(!over.running && over.result?.actualMinutes == 25, "the sprint ended at its 25 min")
            idle = 0
        }
        at(6) {
            check(!twenty.isPaused && near(twenty.totalPausedSeconds, 1203) && twenty.focusPercent == 80, "back at the Mac: running again, 40 min worked and 20 closed = 80%", twenty)
            check(hours.isPaused && mine.isPaused && offLong.isPaused, "the 3 h one, your own pause and the 90 min one wait for you", hours)
            hours.resume()
            check(!hours.isPaused && near(hours.elapsedSeconds, 2400), "and resume when you say so", hours)
            check(short.isWorking && !short.isPaused, "the short one is still running", short)
            print(fails == 0 ? "ALL PASS" : "\(fails) FAILED"); fflush(stdout)
            exit(0)
        }
    }

    static func prepare(_ model: AppModel) {
        if LaunchOptions.has("-demo") && model.store.tasks.isEmpty {
            seed(model.store)
            if let i = model.store.tasks.firstIndex(where: { $0.title == "Read 20 pages" }) {
                model.store.tasks[i].steps = ["Put the phone in another room", "Read 20 pages", "Write down one idea"].map { HabitStep(title: $0) }
            }
        }
        if LaunchOptions.has("-demo") && model.store.courses.isEmpty { model.store.courses = Course.demo() }
        if LaunchOptions.has("-demo") && model.store.notes.isEmpty {
            var n = Note(title: "Chem test topics", rich: RichBlock.demo)
            n.pinned = true
            model.store.notes = [n, Note(title: "Ideas", body: "Ostinary: study timer in the menu bar")]
        }
        // -study <timed|dynamic|offline>: opens Study with a session running (class period: on the first demo course).
        if let m = LaunchOptions.value("-study"), let mode = StudyMode(rawValue: m) {
            model.screen = .study
            let course = model.store.activeCourses.first { $0.title == "Chemistry" } ?? model.store.activeCourses.first
            var r = StudyRun.make(mode, course: mode == .timed ? nil : course, title: mode == .timed ? "AMC 10 practice" : "")
            r.startedAt = Date().addingTimeInterval(-500)
            if mode == .offline { r.screenSeconds = 42 }
            model.study.start(r)
        }
        if LaunchOptions.has("-demo") && model.store.projects.isEmpty {
            model.store.projects = [Project.demo(), Project(title: "Plan the family trip", color: .teal,
                                                             due: DateKey.string(Date().adding(days: 40)),
                                                             items: [ProjectItem(title: "Pick dates"), ProjectItem(title: "Book flights", due: DateKey.string(Date().adding(days: 10)))])]
        }
        if LaunchOptions.has("-demo") && model.store.settings.timeTakers.isEmpty {
            model.store.settings.timeTakers = Array(TimeBudget.common.prefix(4)) + [TimeTaker(name: "Tutoring", minutes: 390, per: "month")]
        }
        if LaunchOptions.has("-demo") && model.store.lists.isEmpty { seedLists(model.store) }
        if LaunchOptions.has("-demo") && model.store.settings.blockedSites.isEmpty {
            model.store.settings.blockedSites = ["youtube.com", "reddit.com"]
            model.store.settings.allowedSites = ["music.youtube.com"]
        }
        if let s = LaunchOptions.value("-screen"), let screen = Screen(rawValue: s) { model.screen = screen }
        if LaunchOptions.has("-list") {
            let lists = model.store.activeLists, i = LaunchOptions.value("-list").flatMap(Int.init) ?? 0
            if lists.indices.contains(i) { model.todoListID = lists[i].id; model.screen = .todo }
        }
        // Test copies skip onboarding (it would cover every screenshot) unless -onboarding [page] asks for it.
        if LaunchOptions.has("-onboarding") {
            model.store.settings.pressureMode = ""
            model.onboardingPage = LaunchOptions.value("-onboarding").flatMap(Int.init)
        } else if LaunchOptions.value("-dataDir") != nil && model.store.settings.pressureMode.isEmpty {
            model.store.settings.pressureMode = PressureMode.current(model.store.settings)?.rawValue ?? "custom"
        }
        // -exportIcons <dir> [font family]: writes the icon PNGs (mac, ios, web) in that font, then quits.
        if let i = LaunchOptions.args.firstIndex(of: "-exportIcons"), i + 1 < LaunchOptions.args.count {
            let dir = URL(fileURLWithPath: LaunchOptions.args[i + 1])
            let family = i + 2 < LaunchOptions.args.count && !LaunchOptions.args[i + 2].hasPrefix("-") ? LaunchOptions.args[i + 2] : AppFont.defaultFamily
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? AppIconArt.export(to: dir, family: family)
            exit(0)
        }
        // -firefoxProbe [pid] [outfile]: whether Firefox's address bar can be read (only the host is printed), then quits.
        if let i = LaunchOptions.args.firstIndex(of: "-firefoxProbe") {
            let rest = LaunchOptions.args.dropFirst(i + 1).prefix { !$0.hasPrefix("-") }
            let pid = rest.first.flatMap { pid_t($0) }
            let out = FirefoxControl.probe(pid: pid)
            if let file = rest.dropFirst(pid == nil ? 0 : 1).first { try? out.write(toFile: file, atomically: true, encoding: .utf8) }
            print(out)
            exit(0)
        }
        // -firefoxSend <pid> <url> <outfile>: sends that Firefox's open tab to the url, as blocking does, and says whether
        // it got there (hosts only). For a throwaway profile.
        if let i = LaunchOptions.args.firstIndex(of: "-firefoxSend"), LaunchOptions.args.count > i + 3,
           let pid = pid_t(LaunchOptions.args[i + 1]), let page = URL(string: LaunchOptions.args[i + 2]) {
            let file = LaunchOptions.args[i + 3]
            _ = FirefoxControl.currentHost(pid: pid)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let before = FirefoxControl.currentHost(pid: pid) ?? "-"
                FirefoxControl.sendFrontTab(pid: pid, appURL: nil, to: page) { ok in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        try? "before \(before), sent in place \(ok), after \(FirefoxControl.currentHost(pid: pid) ?? "-")".write(toFile: file, atomically: true, encoding: .utf8)
                        FirefoxControl.release()
                        exit(0)
                    }
                }
            }
            return
        }
        // -gameDemo: six weeks of focus sessions and two goals (for Focus › Progress: -screen focus -focusProgress).
        if LaunchOptions.has("-gameDemo") && model.store.focusSessions.isEmpty {
            let goals = [FocusGoal(title: "Chemistry olympiad"), FocusGoal(title: "Write better essays")]
            model.store.settings.focusGoals = goals; model.store.settings.focusGoal = goals[1].id
            var seed: UInt32 = 5
            func rnd(_ n: Int) -> Int { seed = seed &* 1103515245 &+ 12345; return Int(seed >> 16) % n }
            for d in 0..<40 where ![11, 26, 27].contains(d) {
                for _ in 0..<(1 + rnd(3)) {
                    let m = 10 + rnd(70), at = Date().startOfDay.adding(days: -d).addingTimeInterval(Double((7 + rnd(d == 0 ? 6 : 13)) * 3600 + rnd(50) * 60)), fin = rnd(3)
                    var s = FocusSession(startedAt: at, endedAt: at.addingTimeInterval(Double(m * 60)), plannedMinutes: 60, actualMinutes: m, picked: 3, finished: fin, points: 10 + rnd(40))
                    s.finishedIds = (0..<fin).map { "X\($0)|2026-11-01" }; s.focusPercent = 70 + rnd(31); s.awaySeconds = rnd(80)
                    if rnd(2) == 0 { s.goal = goals[rnd(2)].id }
                    if rnd(3) == 0 { s.challenge = ["nopause", "clean", "long"][rnd(3)] }
                    model.store.saveFocusSession(s)
                }
            }
        }
        // -musicDemo <link>: opens the music window on it (nothing plays until it's pressed).
        // -noteDocs: Notes as if connected to Google Docs. -noteType <text>: types it at the start of the open note (no window needs focus).
        if LaunchOptions.has("-noteDocs"), let n = model.store.sortedNotes.first {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                model.docs.pretend(.init(configured: true, granted: true, on: true, notes: [n.id.uuidString: .init(state: "on", url: "https://docs.google.com/document/d/x/edit", kept: ["an image"])]))
            }
        }
        if let text = LaunchOptions.value("-noteType") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                NoteEditorView.Coordinator.current?.web.callAsyncJavaScript("cadence.focus(); document.execCommand('insertText', false, text); await new Promise(r => setTimeout(r, 400)); return document.body.innerText", arguments: ["text": text], in: nil, in: .page) { r in
                    print("note page:", r); fflush(stdout)
                }
            }
        }
        if LaunchOptions.value("-noteShot") != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                NoteEditorView.Coordinator.current?.web.takeSnapshot(with: nil) { image, _ in
                    if let d = image?.tiffRepresentation, let png = NSBitmapImageRep(data: d)?.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: LaunchOptions.value("-noteShot")!)) }
                }
            }
        }
        if let link = LaunchOptions.value("-musicDemo") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MusicWindow.shared.open(FocusMusic(title: "Test music", url: link), site: "") } }
        if let file = LaunchOptions.value("-musicShot") { DispatchQueue.main.asyncAfter(deadline: .now() + 11) { MusicWindow.shared.snapshot(to: file) } }
        // -soundTest (with -silent, which mutes it, and -focusNoise <colour>): a session's noise through start, pause, resume,
        // switch and end. Prints what plays, then quits.
        if LaunchOptions.has("-soundTest") {
            let f = model.focus, n = NoisePlayer.shared, t0 = Date()
            func at(_ s: Double, _ what: String, _ step: @escaping () -> Void) {
                DispatchQueue.main.asyncAfter(deadline: .now() + s) {
                    step()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { print(String(format: "[%4.1f] %@ · playing %@", Date().timeIntervalSince(t0), what, n.playing?.rawValue ?? "nothing")); fflush(stdout) }
                }
            }
            let open = model.store.todayChecklist().filter { !$0.isResolved && !$0.isEvent }
            at(1, "before a session") {}
            at(3, "Listen") { n.listening = true }
            at(5, "Listen off") { n.listening = false }
            at(7, "session started") { f.startWork(open[0]) }
            at(9, "paused") { f.pause() }
            at(11, "resumed") { f.resume() }
            at(13, "switched task") { f.startWork(open[1]) }
            at(15, "ended") { f.end(quiet: true) }
            at(17, "started and stopped at once") { f.startWork(open[0]); f.end(quiet: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 21) { exit(0) }
            return
        }
        // -awayTest (with -silent -awayAfter 3 -autoResumeLimit 6): a scripted run of the automatic pause, with
        // a stand-in for the time since your last input. Prints what happened, then quits.
        if LaunchOptions.has("-awayTest") { awayTest(model); return }
        // -snap <png>: the main window (or the -wallPreview one) draws itself to a file after 7 s (works with the screen locked).
        if let out = LaunchOptions.value("-snap") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
                guard let v = (NSApp.windows.first { $0.title == "Wall preview" } ?? NSApp.windows.first { $0.frame.width > 700 })?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
            }
        }
        // -offTest (with -silent -awayAfter 3): the Off-computer work switch, and pauses in the focus score.
        if LaunchOptions.has("-offTest") { offTest(model); return }
        // -keepTest (with -silent): a running session after Ostinary was closed for a while, each case on its own engine.
        if LaunchOptions.has("-keepTest") { keepTest(model); return }
        // -keepLaunch quit|start|check (with -dataDir): starts a session and quits after 6 s (or waits to be killed), and
        // on the next launch prints what is running.
        if let step = LaunchOptions.value("-keepLaunch") { keepLaunch(model, step); return }
        // -workDemo: logs a few work/focus/study sessions today (for the calendar strip), then starts work mode
        // on the first open item.
        if LaunchOptions.has("-workDemo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let today = Date().startOfDay
                if model.store.focusSessions.isEmpty {
                    for (h, len, title, work) in [(7.0, 50, "Lab report", true), (10.5, 25, "", false)] {
                        let s = today.addingTimeInterval(h * 3600), e = s.addingTimeInterval(Double(len * 60))
                        var f = FocusSession(startedAt: s, endedAt: e, plannedMinutes: len, actualMinutes: len, picked: 1, finished: 1, points: 30)
                        if work { f.mode = "work"; f.title = title }
                        model.store.saveFocusSession(f)
                    }
                    let s = today.addingTimeInterval(13 * 3600)
                    var log = StudyLog(mode: .timed, courseID: nil, title: "Chemistry", startedAt: s, endedAt: s.addingTimeInterval(70 * 60))
                    log.minutes = 70
                    model.store.studyLogs.append(log)
                }
                if let o = model.store.todayChecklist().first(where: { !$0.isResolved && !$0.isEvent }) { model.workOn(o) }
                // -pauseDemo: pauses it a few seconds in (for screenshots of the paused state).
                if LaunchOptions.has("-pauseDemo") { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { model.focus.pause() } }
            }
        }
        // -timesDemo [today|reflect|edit|work|quick|paper]: a task done 5 times (2 done), an ordinary one and one carried
        // over, then that screen.
        if let mode = LaunchOptions.value("-timesDemo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let today = Date().startOfDay
                if !model.store.tasks.contains(where: { $0.title == "Geometry problems" }) {
                    var g = PlanTask(title: "Geometry problems", startDate: today, channels: []).withDefaults(model.store.settings)
                    g.times = 5
                    model.store.tasks += [g, PlanTask(title: "Email the coach", startDate: today, channels: []).withDefaults(model.store.settings),
                                          PlanTask(title: "Return the library book", startDate: today.adding(days: -2), channels: []).withDefaults(model.store.settings)]
                    let text = "The angle chase took a while, but drawing the circle through the three points made the last step easy to see today."
                    model.store.completeSome(Occurrence(task: g, day: today), reflections: [text, text], minutes: 24)
                }
                guard let t = model.store.tasks.first(where: { $0.title == "Geometry problems" }) else { return }
                let o = Occurrence(task: t, day: today)
                switch mode {
                case "reflect": model.screen = .today; model.beginReflection(o)
                case "edit": model.newTask()
                case "find":
                    var tagged = PlanTask(title: "Lab report", startDate: today.adding(days: 2), channels: []).withDefaults(model.store.settings)
                    tagged.tags = ["school", "chem"]; model.store.upsert(tagged)
                    let host = NSHostingController(rootView: FindView().environmentObject(model).environmentObject(model.store))
                    host.sizingOptions = .preferredContentSize
                    let w = NSPanel(contentViewController: host)
                    w.styleMask = [.titled, .nonactivatingPanel]
                    w.setFrameOrigin(NSPoint(x: 60, y: 100))
                    w.orderFrontRegardless()
                    menuWindow = w
                case "tags":
                    var tagged = PlanTask(title: "Lab report", startDate: today, channels: []).withDefaults(model.store.settings)
                    tagged.tags = ["school", "chem"]; model.store.upsert(tagged)
                    model.screen = .today
                case "form", "editor":
                    // (In a window of its own: a sheet can't be captured.)
                    let view = mode == "form" ? AnyView(ReflectionForm(occurrence: o, minWords: 20, initialMinutes: 45, onSubmit: { _, _, _ in }, onCancel: {}))
                        : AnyView(TaskEditor(task: { var n = PlanTask(title: "Geometry problems", startDate: today, channels: model.store.settings.defaultChannels).withDefaults(model.store.settings); n.times = 5; return n }(), isNew: true))
                    let host = NSHostingController(rootView: view.environmentObject(model).environmentObject(model.store).environmentObject(model.google).environmentObject(model.sync))
                    host.sizingOptions = .preferredContentSize
                    let w = NSPanel(contentViewController: host)
                    w.styleMask = [.titled, .nonactivatingPanel]
                    w.setFrameOrigin(NSPoint(x: 60, y: 100))
                    w.orderFrontRegardless()
                    menuWindow = w
                case "work": model.screen = .focus; model.focus.startWork(o)
                case "quick": model.screen = .focus   // (with -focusMode quick)
                case "paper": model.screen = .focus; model.focus.startQuick(.paper, title: "Essay outline", minutes: 25)
                default: model.screen = .today
                }
            }
        }
        // -partDemo [today|form|formAll|editor|work|reflections]: a problem set that is 12 of 24 done and an essay that is
        // 40% done, then Today, the reflection form or the editor in a window of its own, a work session or Reflections.
        if let mode = LaunchOptions.value("-partDemo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let store = model.store, today = Date().startOfDay
                let words = Array(repeating: "word", count: max(20, store.settings.minReflectionWords)).joined(separator: " ")
                var set = PlanTask(title: "Calculus problem set 7", startDate: today, channels: []).withDefaults(store.settings)
                set.setPartSize(24, unit: "problems")
                let essay = PlanTask(title: "History essay", startDate: today, channels: []).withDefaults(store.settings)
                store.upsert(set); store.upsert(essay)
                let occ = { (t: PlanTask) in Occurrence(task: store.task(t.id)!, day: today) }
                store.completePart(occ(set), PartAnswer(done: 6, of: 24, unit: "problems"), reflection: words, minutes: 25)
                store.completePart(occ(set), PartAnswer(done: 12, of: 24, unit: "problems"), reflection: words, minutes: 40)
                store.completePart(occ(essay), PartAnswer(done: 40), reflection: words)
                switch mode {
                case "form", "formAll", "editor":
                    let view = mode == "editor" ? AnyView(TaskEditor(task: store.task(set.id)!, isNew: false))
                        : AnyView(ReflectionForm(occurrence: occ(set), minWords: 20, startsOnPart: mode == "form", onSubmit: { _, _, _ in }, onCancel: {}))
                    let host = NSHostingController(rootView: view.environmentObject(model).environmentObject(model.store).environmentObject(model.google).environmentObject(model.sync))
                    host.sizingOptions = .preferredContentSize
                    let w = NSPanel(contentViewController: host)
                    w.styleMask = [.titled, .nonactivatingPanel]
                    w.setFrameOrigin(NSPoint(x: 60, y: 100))
                    w.orderFrontRegardless()
                    menuWindow = w
                case "work": model.screen = .focus; model.focus.startWork(occ(set))
                case "reflections": model.screen = .reflections
                default: model.screen = .today
                }
            }
        }
        // -optionalDemo [today|editor]: an optional task, one with no deadline, and an optional one from yesterday (which
        // should be gone), then Today or the editor of a new optional task in a window of its own.
        if let mode = LaunchOptions.value("-optionalDemo") ?? (LaunchOptions.has("-optionalDemo") ? "today" : nil) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let today = Date().startOfDay, s = model.store.settings
                if !model.store.tasks.contains(where: { $0.title == "Stretch for 10 minutes" }) {
                    var stretch = PlanTask(title: "Stretch for 10 minutes", startDate: today, channels: [], color: .green).withDefaults(s)
                    stretch.optional = true
                    var dune = PlanTask(title: "Read Dune", startDate: today.adding(days: -3), channels: [], color: .purple).withDefaults(s)
                    dune.dueDate = nil
                    var old = PlanTask(title: "Optional from yesterday", startDate: today.adding(days: -1), channels: []).withDefaults(s)
                    old.optional = true
                    model.store.tasks += [stretch, dune, old]
                }
                switch mode {
                case "editor":
                    var n = PlanTask(title: "Stretch for 10 minutes", startDate: today, channels: s.defaultChannels).withDefaults(s)
                    n.optional = true
                    let host = NSHostingController(rootView: TaskEditor(task: n, isNew: true).environmentObject(model).environmentObject(model.store)
                        .environmentObject(model.google).environmentObject(model.sync))
                    host.sizingOptions = .preferredContentSize
                    let w = NSPanel(contentViewController: host)
                    w.styleMask = [.titled, .nonactivatingPanel]
                    w.setFrameOrigin(NSPoint(x: 60, y: 100))
                    w.orderFrontRegardless()
                    menuWindow = w
                default: model.screen = .today
                }
            }
        }
        // -timesTest: units checked off during work, and what counts as away in quick sessions (prints and quits).
        if LaunchOptions.has("-timesTest") { timesTest(model) }
        // -bonusDemo [edit|sprint|work]: adds bonus tasks (once; every day up to twice, done once today; back two weeks
        // after it's done, 4 times), then shows
        // Today, a new bonus task in the editor, a sprint with the push-ups ticked twice, or work mode on one.
        if let mode = LaunchOptions.value("-bonusDemo") ?? (LaunchOptions.has("-bonusDemo") ? "today" : nil) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let today = Date().startOfDay
                if !model.store.tasks.contains(where: \.isBonus) {
                    var desk = PlanTask(title: "Tidy the desk", startDate: today, channels: [], color: .yellow)
                    desk.kind = "bonus"
                    var push = PlanTask(title: "20 push-ups", startDate: today, channels: [], color: .orange)
                    push.kind = "bonus"; push.bonusLimit = 2; push.priority = "high"; push.recurrence.frequency = .daily
                    push.completions[DateKey.string(today)] = Date()
                    var fridge = PlanTask(title: "Deep-clean the fridge", startDate: today, channels: [], color: .teal)
                    fridge.kind = "bonus"; fridge.cycleGapDays = 14; fridge.cycleTimes = 4
                    model.store.upsert(desk); model.store.upsert(push); model.store.upsert(fridge)
                }
                switch mode {
                case "edit":
                    if let t = model.store.tasks.first(where: { $0.title == "20 push-ups" }) { model.edit(t) }
                case "sprint", "sprintEnd":
                    let picks = model.store.todayChecklist().filter { !$0.isResolved && !$0.isEvent }.prefix(3).map(\.id)
                    model.focus.start(minutes: 25, picked: Array(picks))
                    if let p = model.store.tasks.first(where: { $0.title == "20 push-ups" }) { model.focus.tickBonus(p); model.focus.tickBonus(p) }
                    model.screen = .focus; model.windows.showMain()
                    // sprintEnd (with -wallPreview skip): time's up a moment later, so the reflections and score show.
                    if mode == "sprintEnd" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.focus.end() } }
                case "work":
                    if let o = model.store.openBonusTasks().first(where: { $0.task.title == "Tidy the desk" }) { model.workOn(o) }
                default:
                    model.screen = .today; model.windows.showMain()
                }
            }
        }
        if LaunchOptions.has("-coverTest") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { coverTest() } }
        // -wallPickTest (with -wallPreview decision): scrolls the wall's list to its end, clicks the last row and prints
        // which task that started.
        if LaunchOptions.has("-wallPickTest") { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { wallPickTest(model) } }
        // -wallPreview decision|away|reflect|note: shows that wall (or what the other screens show) in an ordinary window.
        // With -wallKeepGoing, the decision wall opens with "Keep going…" already unfolded.
        if let w = LaunchOptions.value("-wallPreview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                switch w {
                case "skip": break
                case "note":
                    let win = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
                    win.contentViewController = NSHostingController(rootView: CoverNote(text: "Ostinary: time to decide what's next", moveHere: {})
                        .frame(width: 900, height: 500).background(Color(nsColor: ScreenCover.color)).modifier(AppFontScope()))
                    win.title = "Other screen preview"; win.isReleasedWhenClosed = false
                    win.center(); win.orderFrontRegardless()
                    keep.append(win)
                case "decision": model.walls.show(.decision)
                case "away": model.walls.show(.away(from: Date().addingTimeInterval(-47 * 60), to: Date()))
                default:
                    let occs = model.store.todayChecklist().filter { !$0.isResolved && !$0.isEvent }.prefix(2)
                    model.walls.reflect(on: Array(occs), minutes: 35)
                }
            }
        }
        // -keepAliveTest on|off (with -stayRunningTest and a renamed bundle ID): turns the launch agent on or off.
        if let v = LaunchOptions.value("-keepAliveTest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { try? StayRunning.setKeepAlive(v == "on") }
        }
        // -nagPreview pushy|strict: shows that reminder window (for screenshots).
        if let l = LaunchOptions.value("-nagPreview"), let level = NagLevel(rawValue: l) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.nag.preview(level) }
        }
        // -weekSelect: Week calendar in Select mode with today's tasks picked.
        if LaunchOptions.args.contains("-weekSelect") {
            model.screen = .week; model.weekSelecting = true
            for o in model.store.occurrences(on: Date()) where !o.isResolved && !o.isUntilDone { model.weekSelection[o.id] = o }
        }
        // -openProject [outline|timeline|map]: opens the first project in that view.
        if let i = LaunchOptions.args.firstIndex(of: "-openProject") {
            model.screen = .projects
            model.openProjectID = model.store.activeProjects.first { $0.title.hasPrefix("Science") }?.id ?? model.store.activeProjects.first?.id
            if i + 1 < LaunchOptions.args.count, let m = ProjectViewMode(rawValue: LaunchOptions.args[i + 1].capitalized) {
                UserDefaults.standard.set(m.rawValue, forKey: "projectViewMode")
            }
        }
    }

    static func run(_ model: AppModel) {
        // -editTest: the same edits a drag, a bottom-edge drag and the quick-edit popover make, written to edit-result.txt.
        if LaunchOptions.has("-editTest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let store = model.store
                var log: [String] = []
                let today = Date().startOfDay
                if let t = store.tasks.first(where: { !$0.recurrence.isRepeating && $0.timeMinutes != nil && !$0.isHabit && $0.archived != true }) {
                    let occ = Occurrence(task: t, day: t.startDate.startOfDay)
                    let s = occ.start!
                    model.applyEdit(.task(occ), start: s.adding(days: 1).adding(minutes: 45))
                    var u = store.task(t.id)!
                    log.append("move: \(t.title) \(DateKey.string(t.startDate)) \(t.timeMinutes!) -> \(DateKey.string(u.startDate)) \(u.timeMinutes!)")
                    model.applyEdit(.task(Occurrence(task: u, day: u.startDate)), minutes: 75)
                    u = store.task(t.id)!
                    log.append("resize: \(t.durationMinutes) -> \(u.durationMinutes)")
                    model.applyEdit(.task(Occurrence(task: u, day: u.startDate)), title: "Renamed", busy: true)
                    u = store.task(t.id)!
                    log.append("quick: title=\(u.title) busy=\(u.isBusy)")
                }
                if let r = store.tasks.first(where: { $0.recurrence.isRepeating && $0.timeMinutes != nil }) {
                    let day = r.nextOccurrence(onOrAfter: today) ?? today
                    let occ = Occurrence(task: r, day: day)
                    model.applyEdit(.task(occ), start: occ.start!.adding(days: 2).adding(minutes: 30))
                    let u = store.task(r.id)!
                    log.append("repeating: start \(DateKey.string(r.startDate)) -> \(DateKey.string(u.startDate)), time \(r.timeMinutes!) -> \(u.timeMinutes!)")
                }
                try? log.joined(separator: "\n").write(to: LaunchOptions.dataDirectory.appendingPathComponent("edit-result.txt"), atomically: true, encoding: .utf8)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if LaunchOptions.has("-checkin") { model.windows.showCheckIn(reason: "Welcome back — check your list") }
            if LaunchOptions.has("-banner") {
                let occ = model.store.todayChecklist().first { !$0.isDone }
                Notifier.shared.deliver(AlertContent(kind: .task, title: occ?.task.title ?? "Stretch break",
                                                     body: "Starting now. Check it off with a reflection when you're done.",
                                                     symbol: "checkmark.circle", tint: occ?.task.color.color ?? .blue,
                                                     occurrence: occ), channels: [.banner])
                Notifier.shared.deliver(AlertContent(kind: .nudge, title: "Checklist check — 3 left",
                                                     body: "Morning run, Read 20 pages, Weekly review",
                                                     symbol: "checklist", tint: .indigo), channels: [.banner])
            }
            if LaunchOptions.has("-reflect"), let occ = model.store.todayChecklist().first(where: { !$0.isDone }) {
                model.beginReflection(occ)
            }
            if LaunchOptions.has("-overlap"),
               let occ = model.store.occurrences(on: Date()).first(where: { $0.task.title == "Deep work block" }),
               let st = occ.start, let en = occ.end {
                model.newTask(at: st.addingTimeInterval(en.timeIntervalSince(st) / 2))
            }
            if LaunchOptions.has("-midtask") {
                // A long task running now, plus a short one starting ~30s from now inside it.
                let now = Date()
                var long = PlanTask(title: "Long focus session", startDate: now.startOfDay,
                                    timeMinutes: now.minutesSinceMidnight - 30, durationMinutes: 120,
                                    channels: [.banner], color: .teal)
                long.reminderOffsets = [0]
                let inMin = now.minutesSinceMidnight + (Calendar.current.component(.second, from: now) > 30 ? 2 : 1)
                var short = PlanTask(title: "Stretch break (mid-task)", startDate: now.startOfDay,
                                     timeMinutes: inMin, durationMinutes: 5, channels: [.banner], color: .orange)
                short.reminderOffsets = [0]
                model.store.upsert(long)
                model.store.upsert(short)
            }
            if LaunchOptions.has("-edit"), let t = model.store.tasks.first(where: \.recurrence.isRepeating) {
                model.edit(t)
            }
            // -editFollowUp: a new task set to follow the first open one (the editor's "After another task").
            if LaunchOptions.has("-editFollowUp"), let t = model.store.todayChecklist().first(where: { !$0.isEvent })?.task {
                model.editingTask = PlanTask(title: "Proofread it", startDate: Date().startOfDay, after: t.id, afterMinutes: 15)
                model.windows.showMain()
            }
        }
        runSyncTest(model)
        runClickScan(model)
        reportSync(model)
        runFocusTest(model)
        if LaunchOptions.has("-menuWindow") { showMenuWindow(model) }
        if LaunchOptions.has("-detailWindow") { showDetailWindow(model) }
        // -renderMenu <file.png>: draws the menu bar dropdown to an image (no screen-recording permission needed).
        if let out = LaunchOptions.value("-renderMenu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let view = MenuBarView()
                    .environmentObject(model).environmentObject(model.store).environmentObject(model.google)
                    .environmentObject(model.engine).environmentObject(model.sync).environmentObject(model.calendly)
                    .environmentObject(model.importer).environmentObject(model.focus).environmentObject(model.screenTime)
                    .environmentObject(model.study)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, .dark)
                let r = ImageRenderer(content: view)
                r.scale = 2
                if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: out))
                }
            }
        }
        if LaunchOptions.has("-openMenuBar") {
            // Click our own menu bar icon, so the real dropdown can be screenshotted.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                func find(_ v: NSView) -> NSStatusBarButton? {
                    if let b = v as? NSStatusBarButton { return b }
                    for s in v.subviews { if let b = find(s) { return b } }
                    return nil
                }
                for w in NSApp.windows where String(describing: type(of: w)).contains("StatusBar") {
                    if let v = w.contentView, let b = find(v) { b.performClick(nil); break }
                }
            }
        }
        let delay = Double(LaunchOptions.value("-listAfter") ?? "") ?? 3.5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { writeWindowList(model) }
    }

    /// -focusTest: a short focus session (two items finished), then report the saved session to <dataDir>/focus-result.txt.
    static func runFocusTest(_ model: AppModel) {
        guard LaunchOptions.has("-focusTest") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            let open = model.store.todayChecklist().filter { !$0.isResolved }.map(\.id)
            model.focus.start(minutes: 1, picked: Array(open.prefix(3)))
            for id in open.prefix(2) { model.focus.toggleFinished(id) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                model.focus.end()
                let r = model.focus.result
                let line = "focus picked=\(r?.picked ?? -1) finished=\(r?.finished ?? -1) percent=\(r?.focusPercent ?? -1) points=\(r?.points ?? -1) saved=\(model.store.focusSessions.contains { $0.id == r?.id }) totalSessions=\(model.store.focusSessions.count) screenToday=\(model.screenTime.totalToday)s front=\(model.screenTime.frontmostApp ?? "-")"
                try? line.write(to: LaunchOptions.dataDirectory.appendingPathComponent("focus-result.txt"), atomically: true, encoding: .utf8)
            }
        }
    }

    /// -syncTest <server> <account.json>: sign in, sync, add a Mac task, sync again, report, sign out.
    static func runSyncTest(_ model: AppModel) {
        guard let i = LaunchOptions.args.firstIndex(of: "-syncTest"), i + 2 < LaunchOptions.args.count else { return }
        let server = LaunchOptions.args[i + 1]
        let accountFile = LaunchOptions.args[i + 2]
        let out = LaunchOptions.dataDirectory.appendingPathComponent("sync-result.txt")
        Task { @MainActor in
            var log: [String] = []
            guard let data = FileManager.default.contents(atPath: accountFile),
                  let acct = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
            let sync = model.sync
            sync.serverURL = server
            await sync.signIn(username: acct["username"] ?? "", password: acct["password"] ?? "", create: false)
            log.append("signedIn=\(sync.isSignedIn) status=\(sync.status)")
            @MainActor func waitIdle() async {
                for _ in 0..<60 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if sync.status != .syncing { break }
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            await waitIdle()
            if LaunchOptions.has("-stay") { return }   // only signs in
            log.append("diag status=\(sync.status) lastSynced=\(String(describing: sync.lastSynced)) keychainToken=\(Keychain.string(account: "session-token") != nil)")
            log.append("afterPull tasks=\(model.store.tasks.count) reflections=\(model.store.reflections.count)")
            log.append("titles=" + model.store.tasks.map(\.title).sorted().joined(separator: ","))
            log.append("readDone=\(model.store.tasks.first { $0.title == "Read 20 pages" }?.completions.keys.sorted() ?? [])")
            log.append("reflection=\(model.store.reflections.first?.text.prefix(40) ?? "none")")
            log.append("minWords=\(model.store.settings.minReflectionWords)")
            log.append("todayChecklist=" + model.store.todayChecklist().map(\.task.title).sorted().joined(separator: ", "))
            log.append("todayEvents=" + model.store.events(on: Date()).map(\.task.title).sorted().joined(separator: ", "))
            log.append("tomorrowEvents=" + model.store.events(on: Date().adding(days: 1)).map(\.task.title).sorted().joined(separator: ", "))
            let imported = model.store.tasks.filter { $0.source != nil }
            log.append("imported=" + imported.map { "\($0.title)[\($0.source ?? "")\($0.archived == true ? ",archived" : "")\($0.isSilent ? ",silent" : "")]" }.sorted().joined(separator: "; "))
            if LaunchOptions.has("-googleTest") {
                await model.google.checkServer()
                for _ in 0..<20 { if !model.google.events.isEmpty { break }; try? await Task.sleep(nanoseconds: 250_000_000) }
                log.append("google viaServer=\(model.google.viaServer) connected=\(model.google.isConnected) account=\(model.google.account ?? "-") calendars=\(model.google.calendars.map(\.summary)) eventsLoaded=\(model.google.events.values.map(\.title).sorted())")
                await model.importer.importNow()
                log.append("import: \(model.importer.lastSummary ?? "-")")
                log.append("googleTasks=" + model.store.tasks.filter { $0.source == "google" }.map { "\($0.title)[\($0.isSilent ? "silent" : "loud")\($0.archived == true ? ",archived" : ""),\($0.isBusy ? "closed" : "open")]" }.sorted().joined(separator: "; "))
                let busy = (try? await model.google.busyIntervals(from: Date().startOfDay, to: Date().startOfDay.adding(days: 1)))?.count ?? -1
                log.append("freebusy intervals=\(busy)")
                // Cadence → Google sync: create, import (no duplicate), edit, delete.
                let start = dayAt(Date(), minutes: 16 * 60)
                if let ev = try? await model.google.create(NewGoogleEvent(title: "Mac synced event", details: "from the Mac", start: start, end: start.adding(minutes: 45))) {
                    let raw = ev.id.split(separator: "|", maxSplits: 1).last.map(String.init) ?? ev.id
                    var t = PlanTask(id: stableUUID("google:\(raw)"), title: "Mac synced event", notes: "from the Mac", startDate: Date().startOfDay,
                                     timeMinutes: 16 * 60, durationMinutes: 45, channels: [], color: .teal)
                    t.kind = "event"; t.source = "google"; t.googleEventID = raw; t.sourceCalendar = ev.calendarID
                    model.store.upsert(t)
                    await model.importer.importNow(includeCalendly: false)
                    let copies = model.store.tasks.filter { $0.googleEventID == raw && $0.archived != true }.count
                    try? await model.google.update(calendarID: ev.calendarID, eventID: raw,
                                                   NewGoogleEvent(title: "Mac synced event (edited)", details: "from the Mac", start: start, end: start.adding(minutes: 45), busy: false))
                    let afterEdit = try? await model.google.fetchEvent(calendarID: ev.calendarID, eventID: raw)
                    try? await model.google.deleteEvent(calendarID: ev.calendarID, eventID: raw)
                    let afterDelete = try? await model.google.fetchEvent(calendarID: ev.calendarID, eventID: raw)
                    log.append("mac sync: created=\(raw) copiesAfterImport=\(copies) notes=\(model.store.task(t.id)?.notes ?? "-") googleTitleAfterEdit=\(afterEdit?.title ?? "-") openAfterEdit=\(afterEdit?.transparent == true) goneAfterDelete=\(afterDelete == nil)")
                } else {
                    log.append("mac sync: create failed")
                }
            }
            model.store.upsert(PlanTask(title: "Created on the Mac", startDate: Date().startOfDay, timeMinutes: 20 * 60))
            sync.sync()
            try? await Task.sleep(nanoseconds: 500_000_000)
            await waitIdle()
            log.append("afterPush status=\(sync.status)")
            if !LaunchOptions.has("-keepSignedIn") {
                sync.signOut()
                log.append("signedOut")
            }
            try? log.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
        }
    }

    /// -clickScan: clicks down the sidebar (x = 90 pt) every 6 pt and records which screen each click selects.
    static func runClickScan(_ model: AppModel) {
        guard LaunchOptions.has("-clickScan") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard let w = model.windows.mainWindow, let content = w.contentView else { return }
            let height = content.bounds.height
            var lines = ["window \(Int(w.frame.width))x\(Int(height))"]
            var y: CGFloat = 20
            @MainActor func step() {
                guard y < height - 20 else {
                    let url = LaunchOptions.dataDirectory.appendingPathComponent("clickscan.txt")
                    try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
                    return
                }
                model.screen = .booking   // known baseline that is not near the top rows
                let before = model.screen
                let pt = NSPoint(x: 90, y: height - y)   // window coords are bottom-up
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        w.sendEvent(e)
                    }
                }
                let yy = y
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { MainActor.assumeIsolated {
                    let after = model.screen
                    lines.append("y=\(Int(yy)) -> \(after == before ? "(no change)" : after.rawValue)")
                    y += 6
                    step()
                } }
            }
            step()
        }
    }

    /// -reportSync: after launch, write whether this copy still considers itself signed in.
    static func reportSync(_ model: AppModel) {
        guard LaunchOptions.has("-reportSync") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            let s = model.sync
            let line = "relaunch signedIn=\(s.isSignedIn) user=\(s.username ?? "-") server=\(s.serverURL) status=\(s.status) lastSynced=\(s.lastSynced != nil) tasks=\(model.store.tasks.count)"
            try? line.write(to: LaunchOptions.dataDirectory.appendingPathComponent("relaunch.txt"), atomically: true, encoding: .utf8)
        }
    }

    /// -menuWindow: the menu bar dropdown's content in a normal window, sized to fit the same way, for screenshots.
    static func showMenuWindow(_ model: AppModel) {
        let host = NSHostingController(rootView: MenuBarView()
            .environmentObject(model).environmentObject(model.store).environmentObject(model.google)
            .environmentObject(model.engine).environmentObject(model.sync).environmentObject(model.calendly)
            .environmentObject(model.importer).environmentObject(model.focus).environmentObject(model.screenTime).environmentObject(model.study))
        host.sizingOptions = .preferredContentSize
        let w = NSPanel(contentViewController: host)
        w.styleMask = [.titled, .nonactivatingPanel]
        w.title = "Menu bar"
        w.setFrameOrigin(NSPoint(x: 60, y: 200))
        w.orderFrontRegardless()
        menuWindow = w
    }
    private static var menuWindow: NSWindow?

    /// -detailWindow: the click-on-a-block popover (with quick edit) for the first timed event, in a panel for screenshots.
    static func showDetailWindow(_ model: AppModel) {
        guard let t = model.store.tasks.first(where: { $0.timeMinutes != nil && !$0.recurrence.isRepeating && !$0.isHabit }) else { return }
        let item = CalendarItem.task(Occurrence(task: t, day: t.startDate.startOfDay))
        let host = NSHostingController(rootView: ItemDetail(item: item) {}
            .environmentObject(model).environmentObject(model.store).environmentObject(model.google))
        host.sizingOptions = .preferredContentSize
        let w = NSPanel(contentViewController: host)
        w.styleMask = [.titled, .nonactivatingPanel]
        w.title = "Detail"
        w.setFrameOrigin(NSPoint(x: 60, y: 200))
        w.orderFrontRegardless()
        menuWindow = w
    }

    static func writeWindowList(_ model: AppModel) {
        let lines = NSApp.windows.filter(\.isVisible).map { w -> String in
            let kind = w === model.windows.mainWindow ? "main"
                : w === model.windows.checkInWindow ? "checkin"
                : w.isSheet ? "sheet"
                : w is NSPanel ? "panel" : "other"
            return "\(kind) \(w.windowNumber) \(Int(w.frame.width))x\(Int(w.frame.height))"
        }
        let url = LaunchOptions.dataDirectory.appendingPathComponent("windows.txt")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Windows a debug flag opened, kept alive.
    private static var keep: [NSWindow] = []

    /// -coverTest: the cover's layout on the real screens, with invisible click-through windows, then ⌥⌘Q from the cover.
    static func wallPickTest(_ model: AppModel) {
        func scrolls(_ v: NSView) -> [NSScrollView] { v.subviews.flatMap { (($0 as? NSScrollView).map { [$0] } ?? []) + scrolls($0) } }
        guard let w = NSApp.windows.first(where: { $0.title == "Wall preview" }), let root = w.contentView,
              let list = scrolls(root).filter({ $0.enclosingScrollView != nil && !($0.documentView is NSTextView) }).first, let doc = list.documentView else { print("FAIL no list"); return }
        let hidden = doc.frame.height - list.contentView.bounds.height
        list.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? max(0, hidden) : 0)); list.reflectScrolledClipView(list.contentView)
        let expected = (model.store.workList() + model.store.openBonusTasks()).last?.task.title ?? "-"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let r = list.convert(list.bounds, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: r.midX, y: r.minY + 28), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let got = model.focus.workOccurrence?.task.title ?? "nothing"
                print("\(got == expected && !model.walls.isShowing ? "PASS" : "FAIL") scrolled \(Int(hidden)) pt, clicked the last row: working on “\(got)” (expected “\(expected)”), wall gone: \(!model.walls.isShowing)")
                fflush(stdout)
            }
        }
    }

    private static func coverTest() {
        func say(_ s: String) { print(s); fflush(stdout) }
        func check(_ name: String, _ c: ScreenCover) {
            let covers = c.testCovers, screens = NSScreen.screens
            let ids = Set(screens.map(ScreenCover.id))
            let framesOK = covers.allSatisfy { cv in screens.first { ScreenCover.id($0) == cv.screen }?.frame == cv.frame }
            let ok = covers.count == screens.count && Set(covers.map(\.screen)) == ids && covers.filter(\.isMain).count == 1
                && framesOK && covers.allSatisfy(\.visible)
            say("\(ok ? "PASS" : "FAIL") \(name): \(covers.count) covers on \(screens.count) screens, wall on \(covers.first(where: \.isMain)?.screen ?? 0), active \(NSApp.isActive)")
            if !ok { for cv in covers { say("  cover \(cv.screen) main \(cv.isMain) visible \(cv.visible) frame \(cv.frame) screen \(screens.first { ScreenCover.id($0) == cv.screen }?.frame ?? .zero)") } }
        }
        say("before: active \(NSApp.isActive)")
        ScreenCover.invisibleForTests = true
        let options = NSApp.presentationOptions
        let c = ScreenCover(main: AnyView(Text("wall")), other: { _ in AnyView(Text("other")) })
        c.show()
        check("show", c)
        let main = NSScreen.main.map(ScreenCover.id)
        say("\(c.testCovers.first(where: \.isMain)?.screen == main ? "PASS" : "FAIL") the wall is on the main screen")
        if let i = c.testCovers.firstIndex(where: { !$0.isMain }) {
            let target = c.testCovers[i].screen
            c.testMoveWall(to: i)
            check("move the wall to another screen", c)
            say("\(c.testCovers.first(where: \.isMain)?.screen == target ? "PASS" : "FAIL") the wall moved to screen \(target)")
        } else { say("SKIP moving the wall (one screen)") }
        c.testLoseWallScreen()
        check("the wall's screen goes away", c)
        c.update(main: AnyView(Text("wall 2")), other: { _ in AnyView(Text("other 2")) })
        check("new content", c)
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { check("screens changed, after 0.5 s", c) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            check("screens changed, after 2.5 s", c)
            say("\(NSApp.presentationOptions == options ? "PASS" : "FAIL") -noBlock leaves the Dock, menu bar and ⌘-Tab alone")
            say("\(NSApp.isActive ? "FAIL" : "PASS") -noBlock doesn't bring the app forward")
            let windows = c.testWindows
            c.hide()
            say("\(!c.isUp && windows.allSatisfy { !$0.isVisible } ? "PASS" : "FAIL") hide takes every cover down")
            let d = ScreenCover(main: AnyView(Text("wall")), other: { _ in AnyView(Text("other")) })
            d.show()
            guard let w = d.testWindows.first,
                  let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0,
                                           windowNumber: w.windowNumber, context: nil, characters: "œ", charactersIgnoringModifiers: "q",
                                           isARepeat: false, keyCode: 12) else { say("FAIL no key event"); return }
            say("pressing ⌥⌘Q on the cover (the app should quit now)")
            _ = w.performKeyEquivalent(with: e)
            say("FAIL still running after ⌥⌘Q")
        }
    }

    /// Two sample lists for screenshots: a class with tasks and habits, and an instrument.
    private static func seedLists(_ store: Store) {
        let today = Date().startOfDay
        func task(_ title: String, _ day: Int, _ change: (inout PlanTask) -> Void = { _ in }) -> PlanTask {
            var t = PlanTask(title: title, startDate: today.adding(days: day), channels: store.settings.defaultChannels).withDefaults(store.settings)
            change(&t)
            return t
        }
        func habit(_ t: inout PlanTask, color: TaskColor, doneDaysAgo: [Int]) {
            t.kind = "habit"; t.habit = HabitInfo(); t.mode = nil; t.busy = false; t.color = color
            if t.recurrence.frequency == .none { t.recurrence = Recurrence(frequency: .daily) }
            for d in doneDaysAgo { t.completions[DateKey.string(today.adding(days: -d))] = today.adding(days: -d).addingTimeInterval(19 * 3600) }
        }
        let practice = task("Practice problems for 20 minutes", -8) { habit(&$0, color: .purple, doneDaysAgo: [1, 2, 3, 4]) }
        let cards = task("Review flashcards", -14) {
            $0.recurrence = Recurrence(frequency: .weekly, weekdays: [3, 5])
            habit(&$0, color: .purple, doneDaysAgo: [])
        }
        let read = task("Read chapter 5", 0)
        let pset = task("Problem set 4", 1) { $0.priority = Priority.p2.stored }
        let lab = task("Lab report: titration", 4) { $0.priority = Priority.p1.stored; $0.tags = ["lab"] }
        let quiz = task("Quiz corrections", -3) { $0.completions[DateKey.string(today.adding(days: -1))] = today.adding(days: -1).addingTimeInterval(17 * 3600) }
        let scales = task("Practice scales", -20) { habit(&$0, color: .teal, doneDaysAgo: [1, 2, 4]) }
        let piece = task("Learn the second page of the nocturne", -2)
        store.tasks += [practice, cards, read, pset, lab, quiz, scales, piece]
        var chem = TaskList(title: "AP Chemistry", color: .purple, taskIDs: [practice.id, cards.id, read.id, pset.id, lab.id, quiz.id])
        chem.notes = "Room 204. Unit test on stoichiometry next Friday."
        chem.createdAt = Date().addingTimeInterval(-60)
        store.lists = [chem, TaskList(title: "Piano", color: .teal, taskIDs: [scales.id, piece.id])]
    }

    private static func seed(_ store: Store) {
        let today = Date().startOfDay
        func t(_ title: String, _ day: Int, _ time: Int?, dur: Int = 30, _ color: TaskColor,
               freq: Frequency = .none, weekdays: [Int] = [], notes: String = "") -> PlanTask {
            var task = PlanTask(title: title, notes: notes, startDate: today.adding(days: day), timeMinutes: time,
                                durationMinutes: dur, color: color)
            task.recurrence = Recurrence(frequency: freq, weekdays: weekdays)
            task.reminderOffsets = time == nil ? [0] : [0, 10]
            return task
        }
        var tasks = [
            t("Morning run", -20, 7 * 60, dur: 45, .green, freq: .weekly, weekdays: [2, 4, 6]),
            t("Read 20 pages", -30, nil, .purple, freq: .daily),
            t("Stand-up meeting", -14, 10 * 60, dur: 15, .blue, freq: .weekly, weekdays: [2, 3, 4, 5, 6]),
            t("Deep work block", -14, 13 * 60, dur: 120, .teal, freq: .weekly, weekdays: [2, 3, 4, 5, 6]),
            t("Weekly review", -9, 16 * 60 + 30, dur: 45, .orange, freq: .weekly, weekdays: [6]),
            t("Pay rent", -29, nil, .red, freq: .monthly),
            t("Call grandma", 0, 19 * 60, .pink),
            t("Submit expense report", -2, nil, .yellow),
            t("Dentist appointment", 3, 15 * 60, dur: 60, .gray),
            t("Plan next sprint", 1, 14 * 60, dur: 60, .blue),
            t("Water plants", -3, nil, .green, freq: .daily, notes: "Every 3 days"),
        ]
        tasks[10].recurrence.interval = 3
        // Some history so the calendars and reflections have content.
        var reflections: [Reflection] = []
        let samples = [
            "Got out the door before checking my phone, which made a big difference. Legs felt heavy for the first mile but loosened up. Next time I want to sleep earlier.",
            "Read about habit stacking and it clicked: attaching reading to my evening tea makes it automatic. Twenty pages went by quickly tonight and I want to keep going.",
            "Stand-up ran long because we debated the release plan. I should bring a written summary next time so we can decide faster and keep it to fifteen minutes.",
        ]
        for (i, idx) in [0, 1, 2].enumerated() {
            for back in 1...3 {
                let day = today.adding(days: -back)
                if tasks[idx].occurs(on: day) {
                    tasks[idx].completions[DateKey.string(day)] = day.adding(minutes: 20 * 60)
                    reflections.append(Reflection(taskID: tasks[idx].id, taskTitle: tasks[idx].title,
                                                  occurrenceKey: DateKey.string(day), text: samples[i],
                                                  createdAt: day.adding(minutes: 20 * 60 + back * 7)))
                }
            }
        }
        store.tasks = tasks
        store.reflections = reflections.sorted { $0.createdAt > $1.createdAt }
    }
}
#endif
