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
        case .hard: "Work for at least 25 minutes on a task that is high priority or rated Hard."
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

    /// What a session's finished things (and its challenge) are worth. Time points are separate.
    func finishScore(_ isBonus: (String) -> Bool) -> Int {
        let done = finishedIds.filter { !isBonus($0) }.count
        let bonus = (bonusIds ?? []).count + finishedIds.count - done
        let pickedCount = isWork && occurrenceID.map(isBonus) == true ? 0 : picked
        return Focus.points(finished: done, picked: pickedCount, focusPercent: focusPercent, bonus: bonus) + challengePoints
    }

    /// One thing moved: to finished (checked off, under `as` if its key changed), pending or dropped.
    func moving(_ id: String, to standing: Standing, as newID: String? = nil, title: String? = nil, isBonus: (String) -> Bool) -> FocusSession {
        let newID = newID ?? id, main = isWork && occurrenceID == id
        func without(_ list: [String], _ x: String?) -> [String] {
            var l = list
            if let x, let i = l.firstIndex(of: x) { l.remove(at: i) }
            return l
        }
        var n = self
        var pending = without(pendingIds ?? [], id), bonusList = bonusIds ?? [], bonusNames = bonusTitles ?? []
        if n.finishedIds.contains(id) { n.finishedIds = without(n.finishedIds, id); n.finishedTitles = without(n.finishedTitles, title) }
        if bonusList.contains(id) { bonusList = without(bonusList, id); bonusNames = without(bonusNames, title) }
        switch standing {
        case .finished:
            if main || !isBonus(id) { n.finishedIds.append(newID); if let title { n.finishedTitles.append(title) } }
            else { bonusList.append(newID); if let title { bonusNames.append(title) } }
            if main { n.occurrenceID = newID }
        case .pending: pending.append(id)
        case .dropped: break
        }
        n.finished = n.finishedIds.count
        n.bonusIds = bonusList.isEmpty ? nil : bonusList
        n.bonusTitles = bonusList.isEmpty ? nil : bonusNames
        n.bonus = bonusList.isEmpty ? nil : bonusList.count
        n.pendingIds = pending.isEmpty ? nil : pending
        n.points = max(0, points + n.finishScore(isBonus) - finishScore(isBonus))
        return n
    }
}

extension Store {
    func isBonusOccurrence(_ id: String) -> Bool {
        id.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) }.flatMap(task)?.isBonus == true
    }

    /// Something from a focus session was checked off (finished), unchecked (pending) or not finished after all
    /// (dropped): its session's points follow.
    func focusMove(_ id: String, to standing: FocusSession.Standing, as newID: String? = nil) {
        let title = id.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) }.flatMap(task)?.title
        for s in focusSessions {
            let credited = s.finishedIds.contains(id) || (s.bonusIds ?? []).contains(id), waiting = (s.pendingIds ?? []).contains(id)
            switch standing {
            case .finished: if !waiting { continue }
            case .pending: if !credited { continue }
            case .dropped: if !credited && !waiting { continue }
            }
            saveFocusSession(s.moving(id, to: standing, as: newID, title: title, isBonus: isBonusOccurrence))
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
            if t.completions[parts[1]] != nil { done.append(id) } else if t.missed?[parts[1]] == nil { pending.append(id) }
        }
        return (done, pending)
    }
}
