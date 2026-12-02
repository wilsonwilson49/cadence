import Foundation

// Points for finishing something arrive when it's checked off (with its reflection), not when it's ticked in the
// session: until then it waits in the session's `pendingIds`. "I didn't finish it" and "didn't do it" take it out for
// good; unchecking puts it back to waiting. Same rules on the web (finishScore / focusMove in model.js).

/// Optional rules picked before a session starts, worth extra points if they're kept. Same list as CHALLENGES (model.js).
enum FocusChallenge: String, CaseIterable, Identifiable {
    case nopause, clean, long, hard, estimate
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nopause: "No pauses"; case .clean: "Clean run"; case .long: "Long haul"; case .hard: "Hard one first"; case .estimate: "Estimate"
        }
    }
    var points: Int { switch self { case .nopause: 15; case .clean: 20; case .long: 25; case .hard: 15; case .estimate: 20 } }
    var detail: String {
        switch self {
        case .nopause: "Work for at least 25 minutes without pausing."
        case .clean: "Work for at least 25 minutes with less than 1 minute away or in distracting apps."
        case .long: "Work for at least 60 minutes and stay 90% focused."
        case .hard: "Work for at least 25 minutes on a task that is priority 1 or 2 or rated Hard."
        case .estimate: "Guess how long the task takes. Finish it within 15% of the guess."
        }
    }
    /// Needs a single task (Focus › Work).
    var workOnly: Bool { self == .hard || self == .estimate }
    var symbol: String {
        switch self {
        case .nopause: "pause.circle"; case .clean: "sparkles"; case .long: "hourglass"; case .hard: "mountain.2"; case .estimate: "ruler"
        }
    }

    func met(_ s: FocusSession) -> Bool {
        let m = s.actualMinutes
        switch self {
        case .nopause: return m >= 25 && (s.pauses ?? []).isEmpty
        case .clean: return m >= 25 && s.awaySeconds + s.distractingSeconds < 60
        case .long: return m >= 60 && s.focusPercent >= 90
        case .hard: return m >= 25 && s.hard == true
        case .estimate:
            guard let g = s.guess, g > 0 else { return false }
            return s.isWork && !s.finishedIds.isEmpty && abs(m - g) <= max(2, Int((Double(g) * 0.15).rounded()))
        }
    }
}

extension FocusSession {
    enum Standing { case finished, pending, dropped }
    var challengeKind: FocusChallenge? { challenge.flatMap(FocusChallenge.init(rawValue:)) }
    var challengeMet: Bool { challengeKind?.met(self) ?? false }
    var challengePoints: Int { challengeMet ? challengeKind?.points ?? 0 : 0 }

    private static func base(_ id: String) -> String { id.split(separator: "#", maxSplits: 1).first.map(String.init) ?? id }
    /// How many of its finished things are finished for good: a task done several times isn't while some are left.
    func finishedItems(_ isBonus: (String) -> Bool = { _ in false }) -> Int {
        let open = Set(partialIds ?? [])
        return Set(finishedIds.filter { !isBonus($0) }.map(Self.base)).filter { !open.contains($0) }.count
    }

    /// What a session's finished things (and its challenge) are worth. Time points are separate.
    func finishScore(_ isBonus: (String) -> Bool) -> Int {
        let done = finishedIds.filter { !isBonus($0) }.count
        let bonus = (bonusIds ?? []).count + finishedIds.count - done
        let pickedCount = isWork && occurrenceID.map(isBonus) == true ? 0 : picked
        return Focus.points(finished: done, picked: pickedCount, focusPercent: focusPercent, bonus: bonus, items: finishedItems(isBonus)) + challengePoints
    }

    /// One thing moved: to finished (checked off, under `as` if its key changed; several ids for a task done several
    /// times, with `partial` while some of them are left), pending (under `as`) or dropped.
    func moving(_ id: String, to standing: Standing, as newIDs: [String]? = nil, title: String? = nil, partial: Bool = false, isBonus: (String) -> Bool) -> FocusSession {
        let names = newIDs ?? [id], main = isWork && occurrenceID == id, bonusThing = isBonus(id)
        func without(_ list: [String], _ x: String?) -> [String] {
            var l = list
            if let x, let i = l.firstIndex(of: x) { l.remove(at: i) }
            return l
        }
        var n = self
        var pending = without(pendingIds ?? [], id), bonusList = bonusIds ?? [], bonusNames = bonusTitles ?? []
        if n.finishedIds.contains(id) { n.finishedIds = without(n.finishedIds, id); n.finishedTitles = without(n.finishedTitles, title) }
        if bonusList.contains(id) { bonusList = without(bonusList, id); bonusNames = without(bonusNames, title) }
        var open = partialIds ?? []
        func setOpen(_ x: String, _ on: Bool) {
            if on { if !open.contains(x) { open.append(x) } } else { open.removeAll { $0 == x } }
        }
        switch standing {
        case .finished:
            for x in names {
                if main || !bonusThing { n.finishedIds.append(x); if let title { n.finishedTitles.append(title) } }
                else { bonusList.append(x); if let title { bonusNames.append(title) } }
                setOpen(Self.base(x), partial)
            }
        case .pending: if !pending.contains(names[0]) { pending.append(names[0]) }
        case .dropped: break
        }
        // One of a task's several times taken back: the rest of them still count.
        if standing != .finished, !bonusThing, id.contains("#") {
            setOpen(Self.base(id), n.finishedIds.contains { Self.base($0) == Self.base(id) })
        }
        if main, standing != .dropped, names.count == 1 { n.occurrenceID = names[0] }
        n.partialIds = open.isEmpty ? nil : open
        n.finished = n.finishedItems()
        n.bonusIds = bonusList.isEmpty ? nil : bonusList
        n.bonusTitles = bonusList.isEmpty ? nil : bonusNames
        n.bonus = bonusList.isEmpty ? nil : bonusList.count
        n.pendingIds = pending.isEmpty ? nil : pending
        n.points = max(0, points + n.finishScore(isBonus) - finishScore(isBonus))
        return n
    }
}

/// Quick focus: a session with no tasks in it, for work away from the keyboard. Same as MEDIUMS on the web.
/// Tasks use the same two for where they're done (PlanTask.workPlace; PLACES on the web).
enum FocusMedium: String, CaseIterable, Identifiable {
    case paper, offscreen
    var id: String { rawValue }
    var title: String { self == .paper ? "On paper" : "Off screen" }
    /// For a task: where it's done.
    var placeTitle: String { self == .paper ? "Partly away from it" : "Off screen" }
    static func placeDetail(_ m: FocusMedium?) -> String {
        switch m {
        case nil: "A focus session on it pauses after 5 minutes without input, or when the computer sleeps, and resumes when you come back."
        case .paper: "For work on paper or in a book, with the computer now and then. A focus session on it keeps running while you are away from the keyboard or the computer sleeps, and using the computer is not counted as away."
        case .offscreen: "For work away from the screen. A focus session on it turns the display off on the Mac (the page goes black on the web). Using the computer is counted as away, except for the first 10 seconds each time."
        }
    }
    var symbol: String { self == .paper ? "pencil.and.scribble" : "moon" }
}

extension PlanTask {
    /// Where it's done (older tasks only have offComputer, which means partly away).
    var workPlace: FocusMedium? { place.flatMap(FocusMedium.init(rawValue:)) ?? (offComputer == true ? .paper : nil) }
    mutating func setWorkPlace(_ m: FocusMedium?) { place = m?.rawValue; offComputer = m == nil ? nil : true }
}

extension FocusSession {
    /// "Essay outline (on paper)", or "On paper".
    static func quickTitle(_ title: String?, _ medium: String?) -> String {
        let m = medium.flatMap(FocusMedium.init(rawValue:))?.title ?? "Quick focus"
        guard let title, !title.isEmpty else { return m }
        return "\(title) (\(m.lowercased()))"
    }
    var quickTitle: String { Self.quickTitle(title, medium) }
    /// Work and quick sessions score the time spent; sprints score what they finish.
    var scoresTime: Bool { isWork || isQuick }
}

extension Store {
    func isBonusOccurrence(_ id: String) -> Bool {
        id.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) }.flatMap(task)?.isBonus == true
    }

    /// Something from a focus session was checked off (finished), unchecked (pending) or not finished after all
    /// (dropped): its session's points follow. One check-off is credited once, to the newest session that's waiting for
    /// it; `as` lists the ids of a task's several times, and with more sessions waiting each gets one. `settled`:
    /// nothing is left of it, so no session waits for it any more.
    func focusMove(_ id: String, to standing: FocusSession.Standing, as newIDs: [String]? = nil, settled: Bool = true) {
        let title = id.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) }.flatMap(task)?.title
        func move(_ s: FocusSession, _ to: FocusSession.Standing, _ ids: [String]?, partial: Bool = false) {
            saveFocusSession(s.moving(id, to: to, as: ids, title: title, partial: partial, isBonus: isBonusOccurrence))
        }
        let list = sortedFocusSessions.filter { s in
            let credited = s.finishedIds.contains(id) || (s.bonusIds ?? []).contains(id), waiting = (s.pendingIds ?? []).contains(id)
            switch standing {
            case .finished: return waiting
            case .pending: return credited
            case .dropped: return credited || waiting
            }
        }
        switch standing {
        case .dropped: for s in list { move(s, .dropped, nil) }
        case .pending: if let s = list.first { move(s, .pending, newIDs) }
        case .finished:
            let ids = newIDs ?? [id], got = min(list.count, ids.count)
            for (i, s) in list.enumerated() {
                if i < got { move(s, .finished, i == 0 ? Array(ids[(got - 1)...]) : [ids[i - 1]], partial: i > 0 || !settled) }
                else if settled { move(s, .dropped, nil) }
            }
        }
    }

    /// Before November 29, 2026 a session gave its points as soon as something was ticked. Whatever was ticked then and
    /// never checked off loses them, as it does now. (Nothing is left to change after the first time.)
    func correctEarlySessions() {
        guard let since = DateKey.date("2026-11-29") else { return }
        for s in focusSessions where s.startedAt < since {
            for id in s.finishedIds {
                let parts = id.split(separator: "|").map(String.init)
                guard parts.count == 2, let uuid = UUID(uuidString: parts[0]), let t = task(uuid), t.completions[parts[1]] == nil else { continue }
                focusMove(id, to: .dropped)
            }
        }
    }

    /// Ticked in a focus session of the last week, and not checked off yet.
    var focusPending: [Occurrence] {
        let since = Date().addingTimeInterval(-7 * 86_400)
        var seen = Set<String>(), out: [Occurrence] = []
        for s in sortedFocusSessions where s.startedAt > since {
            for id in s.pendingIds ?? [] where seen.insert(id).inserted {
                let parts = id.split(separator: "|").map(String.init)
                guard parts.count == 2, let uuid = UUID(uuidString: parts[0]), let t = task(uuid), let day = DateKey.date(parts[1]) else { continue }
                let o = Occurrence(task: t, day: day, fixedKey: t.isBonus ? parts[1] : nil)
                if !o.isResolved { out.append(o) }
            }
        }
        return out
    }

    /// Splits what was ticked in a session into what's already checked off and what still waits for it.
    func focusStanding(_ ids: [String]) -> (done: [String], pending: [String]) {
        var done: [String] = [], pending: [String] = []
        for id in ids {
            let parts = id.split(separator: "|").map(String.init)
            guard parts.count == 2, let uuid = UUID(uuidString: parts[0]), let t = task(uuid) else { continue }
            if t.completions[parts[1]] != nil {
                // (Done several times: what it was ticked for is its last time.)
                done.append(t.timesCount > 1 ? DateKey.date(parts[1]).map { t.unitID(on: $0, t.timesCount) } ?? id : id)
            } else if t.missed?[parts[1]] == nil { pending.append(id) }
        }
        return (done, pending)
    }
}
