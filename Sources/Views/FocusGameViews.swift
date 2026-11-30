import SwiftUI
import AppKit
import AVFoundation

// Focus as a game (rules in Model/FocusGame.swift): the quests and pickers around a session, and Focus › Progress.
// Same as gameview.js on the web.

private func dur(_ m: Int) -> String { m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min" }
private func plural(_ n: Int, _ w: String) -> String { "\(n) \(w)\(n == 1 ? "" : "s")" }

extension FocusGame {
    /// How a running session's challenge stands, with a few words (challengeState on the web).
    enum Standing { case on, kept, broken }
    static func state(_ c: FocusChallenge, minutes: Int, lost: Int, percent: Int, paused: Bool, hard: Bool, guess: Int) -> (Standing, String) {
        func left(_ n: Int) -> String { "\(n - minutes) more minute\(n - minutes == 1 ? "" : "s")" }
        switch c {
        case .nopause: return paused ? (.broken, "The session was paused.") : minutes >= 25 ? (.kept, "Kept so far.") : (.on, "\(left(25)) without a pause.")
        case .clean: return lost >= 60 ? (.broken, "More than 1 minute was away or distracted.") : minutes >= 25 ? (.kept, "Kept so far.") : (.on, "\(left(25)), with \(60 - lost) seconds to spare.")
        case .long: return minutes < 60 ? (.on, "\(left(60)), now \(percent)% focused.") : percent >= 90 ? (.kept, "Kept so far.") : (.on, "Now \(percent)% focused. It needs 90%.")
        case .hard: return !hard ? (.broken, "This task is not high priority or rated Hard.") : minutes >= 25 ? (.kept, "Kept.") : (.on, "\(left(25)) on it.")
        case .estimate:
            let slack = max(2, Int((Double(guess) * 0.15).rounded()))
            return minutes > guess + slack ? (.broken, "Past the guess of \(guess) minutes.") : (.on, "Complete it between \(max(1, guess - slack)) and \(guess + slack) minutes.")
        }
    }
}

/// Today's three quests.
struct QuestsCard: View {
    @EnvironmentObject private var store: Store
    var body: some View {
        if store.settings.driveOn(.scarcity) {
            let q = FocusGame.quests(on: DateKey.string(Date()), store.focusSessions)
            let hours = 24 - Calendar.current.component(.hour, from: Date())
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Today's quests", systemImage: "hourglass").font(.app(.headline))
                    Text("\(q.done) of 3").foregroundStyle(.secondary)
                    Spacer()
                    Text(q.done == 3 ? "All done, +\(q.points) points" : "Gone at midnight, in \(plural(hours, "hour")). All three give +\(FocusGame.questAll).")
                        .foregroundStyle(.secondary)
                }
                .font(.app(.caption))
                HStack(alignment: .top, spacing: 10) {
                    ForEach(q.quests) { x in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                if x.done { Image(systemName: "checkmark").foregroundStyle(.green) }
                                Text(x.title).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 6)
                                Text("+\(x.points)").bold().foregroundStyle(x.done ? .green : .secondary)
                            }
                            .font(.app(.callout))
                            Spacer(minLength: 0)
                            ProgressView(value: Double(x.value), total: Double(x.target)).tint(x.done ? .green : Theme.accent)
                            Text("\(x.value) of \(x.target)").font(.app(.caption2)).foregroundStyle(.secondary)
                        }
                        .padding(10).frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(x.done ? Color.green.opacity(0.5) : Color.primary.opacity(0.12)))
                    }
                }
            }
            .padding(14).background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }
}

/// From 5 PM with no session yet: what midnight does to the streak.
struct StreakNotice: View {
    @EnvironmentObject private var store: Store
    var body: some View {
        let st = FocusGame.streak(store.focusSessions)
        if store.settings.driveOn(.avoidance), st.atRisk, Calendar.current.component(.hour, from: Date()) >= 17 {
            Label("There is no session yet today. At midnight \(st.rest > 0 ? "a rest day is used, and the streak of \(plural(st.current, "day")) goes on." : "the streak of \(plural(st.current, "day")) ends.")",
                  systemImage: "flame")
                .font(.app(.callout)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.orange.opacity(0.1)))
        }
    }
}

/// Goal and challenge, picked before a session. `work`: one task (two more challenges fit).
struct GamePickers: View {
    let work: Bool
    let openProgress: () -> Void
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var focus: FocusEngine
    var body: some View {
        let s = store.settings, list = FocusChallenge.allCases.filter { work || !$0.workOnly }
        if s.driveOn(.meaning) || s.driveOn(.creativity) {
            VStack(alignment: .leading, spacing: 10) {
                if s.driveOn(.meaning) {
                    HStack {
                        Picker("This session is for", selection: Binding(get: { s.focusGoal }, set: { store.settings.focusGoal = $0 })) {
                            Text("No goal").tag("")
                            ForEach(s.focusGoals) { Text($0.title).tag($0.id) }
                        }
                        .fixedSize()
                        Button("New goal…", action: openProgress).buttonStyle(.link)
                    }
                }
                if s.driveOn(.creativity) {
                    HStack(spacing: 6) {
                        Text("Challenge").font(.app(.callout).weight(.semibold))
                        Text("optional, for extra points").font(.app(.caption)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        ForEach(list) { c in
                            Button { focus.nextChallenge = focus.nextChallenge == c ? nil : c } label: {
                                Label("\(c.title) +\(c.points)", systemImage: c.symbol)
                            }
                            .buttonStyle(.bordered).tint(focus.nextChallenge == c ? Theme.accent : nil).help(c.detail)
                        }
                    }
                    if let c = focus.nextChallenge, list.contains(c) {
                        Text(c.detail).font(.app(.caption)).foregroundStyle(.secondary)
                        if c == .estimate {
                            HStack(spacing: 6) {
                                Text("Guess")
                                TextField("usual", value: $focus.nextGuess, format: .number).textFieldStyle(.roundedBorder).frame(width: 64)
                                Text("minutes (left empty, it is the time the task usually takes)").foregroundStyle(.secondary)
                            }
                            .font(.app(.caption))
                        }
                    }
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }
}

/// While a session runs: what it's for, and how the challenge stands.
struct RunningGameLine: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var focus: FocusEngine
    var body: some View {
        let goal = store.settings.focusGoals.first { $0.id == focus.goal }
        if goal != nil || focus.challenge != nil {
            HStack(spacing: 16) {
                if let goal { Label { Text("For ") + Text(goal.title).bold() } icon: { Image(systemName: "flag") } }
                if let c = focus.challenge {
                    let (st, words) = focus.challengeState(c)
                    Label("\(c.title) +\(c.points): \(words)", systemImage: st == .broken ? "xmark" : st == .kept ? "checkmark" : c.symbol)
                        .foregroundStyle(st == .kept ? Color.green : .secondary)
                }
            }
            .font(.app(.callout))
        }
    }
}

/// After a session: the challenge, quests it finished, and what it turned up.
struct GameOutcome: View {
    let session: FocusSession
    @Binding var revealed: Set<UUID>
    @EnvironmentObject private var store: Store
    var body: some View {
        let r = session, key = DateKey.string(r.startedAt)
        VStack(alignment: .leading, spacing: 4) {
            if let c = r.challengeKind {
                if r.challengeMet { Label("Challenge kept: \(c.title), +\(c.points) points", systemImage: "checkmark").foregroundStyle(.green) }
                else if c == .estimate, !(r.pendingIds ?? []).isEmpty {
                    Text("The estimate of \(dur(r.guess ?? 0)) counts once the task is checked off (it took \(dur(r.actualMinutes))).").foregroundStyle(.secondary)
                } else { Text("Challenge not kept: \(c.title)").foregroundStyle(.secondary) }
            }
            if store.settings.driveOn(.scarcity) {
                let before = FocusGame.quests(on: key, store.focusSessions.filter { $0.id != r.id }).quests
                ForEach(FocusGame.quests(on: key, store.focusSessions).quests.filter { q in q.done && before.first { $0.id == q.id }?.done == false }) { q in
                    Label("Quest done: \(q.title), +\(q.points) points", systemImage: "checkmark").foregroundStyle(.green)
                }
            }
            if store.settings.driveOn(.curiosity), let card = FocusGame.find(r) {
                if revealed.contains(r.id) {
                    TermCard(card: card, count: 1, big: true).frame(maxWidth: 320).transition(.scale(scale: 0.9).combined(with: .opacity))
                } else {
                    Button { withAnimation { _ = revealed.insert(r.id) } } label: { Label("This session turned something up. Show it", systemImage: "questionmark.diamond") }
                        .controlSize(.small).padding(.top, 4)
                }
            }
        }
        .font(.app(.caption))
    }
}

struct TermCard: View {
    let card: FocusGame.Card
    let count: Int
    var big = false
    var body: some View {
        let edge: Color = card.tier == .rare ? .orange : card.tier == .uncommon ? Theme.accent : .secondary
        VStack(alignment: .leading, spacing: 2) {
            Text(count > 0 ? card.title : "?").font(.app(.callout).weight(.semibold))
            Text(card.tier.title + (card.tier.points > 0 ? " · +\(card.tier.points)" : "") + (count > 1 ? " · ×\(count)" : "")).font(.app(.caption2)).foregroundStyle(.secondary)
            if big { Text(card.text).font(.app(.caption)) }
        }
        .padding(.vertical, 7).padding(.leading, 12).padding(.trailing, 8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.primary.opacity(0.05)))
        .overlay(alignment: .leading) { Rectangle().fill(edge).frame(width: 3) }
        .opacity(count > 0 ? 1 : 0.4).help(count > 0 ? card.text : "Not found yet")
    }
}

/// The eight drives as a shape: the drives on top are about reward, the ones at the bottom about urgency.
struct OctagonChart: View {
    let levels: [Double]
    let off: Set<FocusGame.Drive>
    /// Octalysis order, clockwise from the top.
    static let ring: [FocusGame.Drive] = [.meaning, .creativity, .social, .curiosity, .avoidance, .scarcity, .ownership, .accomplishment]
    var body: some View {
        GeometryReader { g in
            let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2), R = min(g.size.width / 2 - 92, g.size.height / 2 - 26)
            let pt = { (i: Int, r: Double) -> CGPoint in let a = -Double.pi / 2 + Double(i) * .pi / 4; return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
            let poly = { (r: (Int) -> Double) -> Path in Path { p in for i in 0..<8 { i == 0 ? p.move(to: pt(i, r(i))) : p.addLine(to: pt(i, r(i))) }; p.closeSubpath() } }
            let shape = poly { i in let d = Self.ring[i]; return off.contains(d) ? 0 : max(4, R * levels[FocusGame.Drive.allCases.firstIndex(of: d)!]) }
            ForEach([1.0, 0.66, 0.33], id: \.self) { k in poly { _ in R * k }.stroke(Color.primary.opacity(0.15)) }
            Path { p in for i in 0..<8 { p.move(to: c); p.addLine(to: pt(i, R)) } }.stroke(Color.primary.opacity(0.12))
            shape.fill(Theme.accent.opacity(0.28)); shape.stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            ForEach(0..<8, id: \.self) { i in
                let p = pt(i, R + 14), w = 84.0
                Text(Self.ring[i].title).font(.app(.caption2)).foregroundStyle(off.contains(Self.ring[i]) ? .tertiary : .primary)
                    .frame(width: w, alignment: abs(p.x - c.x) < 8 ? .center : p.x < c.x ? .trailing : .leading)
                    .position(x: abs(p.x - c.x) < 8 ? p.x : p.x < c.x ? p.x - w / 2 : p.x + w / 2, y: p.y)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Self.ring.map { "\($0.title) \(Int(levels[FocusGame.Drive.allCases.firstIndex(of: $0)!] * 100)) percent" }.joined(separator: ", "))
    }
}

/// Plays the piece: one soft triangle wave per note.
@MainActor
final class PiecePlayer: ObservableObject {
    @Published private(set) var current: Int?
    private var engine: AVAudioEngine?
    private var work: [DispatchWorkItem] = []
    var playing: Bool { engine != nil }

    func toggle(_ notes: [FocusGame.Note]) { if playing { stop() } else { play(notes) } }

    func stop() {
        work.forEach { $0.cancel() }; work = []
        engine?.stop(); engine = nil; current = nil
    }

    private func play(_ notes: [FocusGame.Note]) {
        guard !notes.isEmpty else { return }
        let rate = 44_100.0, beat = 0.26, tail = 0.25
        let total = notes.reduce(0.0) { $0 + Double($1.beats) * beat } + tail
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total * rate)), let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { out[i] = 0 }
        var t = 0.0, starts: [Double] = []
        for n in notes {
            starts.append(t)
            let len = Double(n.beats) * beat, f = 440 * pow(2, Double(n.midi - 69) / 12), first = Int(t * rate), count = Int((len + tail) * rate)
            for k in 0..<count where first + k < Int(buffer.frameLength) {
                let x = Double(k) / rate, phase = (x * f).truncatingRemainder(dividingBy: 1)
                let env = min(1, x / 0.02) * exp(-x * 5.3 / (len + tail))
                out[first + k] += Float((4 * abs(phase - 0.5) - 1) * env * 0.22)
            }
            t += len
        }
        let e = AVAudioEngine(), node = AVAudioPlayerNode()
        e.attach(node); e.connect(node, to: e.mainMixerNode, format: format)
        guard (try? e.start()) != nil else { return }
        engine = e
        node.scheduleBuffer(buffer, completionHandler: nil); node.play()
        for (i, s) in starts.enumerated() { after(s) { [weak self] in self?.current = i } }
        after(total) { [weak self] in self?.stop() }
    }
    private func after(_ s: Double, _ f: @escaping () -> Void) {
        let w = DispatchWorkItem(block: f); work.append(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }
}

/// The piece as a staff; long ones scroll sideways.
struct StaffView: View {
    let notes: [FocusGame.Note]
    let current: Int?
    private func y(_ step: Int) -> CGFloat { 74 - CGFloat(step) * 4.5 }
    private var xs: [CGFloat] { notes.reduce(into: ([], 30)) { (a: inout ([CGFloat], CGFloat), n) in a.0.append(a.1); a.1 += 16 + CGFloat(n.beats) * 8 }.0 }
    var body: some View {
        let xs = xs, width = (xs.last ?? 0) + 60
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    Canvas { g, size in
                        for s in [2, 4, 6, 8, 10] { g.stroke(Path { $0.move(to: CGPoint(x: 4, y: y(s))); $0.addLine(to: CGPoint(x: size.width - 4, y: y(s))) }, with: .color(.secondary.opacity(0.6)), lineWidth: 0.8) }
                        for x in [4, size.width - 4] { g.stroke(Path { $0.move(to: CGPoint(x: x, y: y(10))); $0.addLine(to: CGPoint(x: x, y: y(2))) }, with: .color(.secondary), lineWidth: 1.5) }
                        for (i, n) in notes.enumerated() {
                            let x = xs[i], cy = y(n.step), ink: GraphicsContext.Shading = .color(i == current ? Theme.accent : .primary), up = n.step < 6
                            if n.step <= 0 || n.step >= 12 { let ly = y(n.step <= 0 ? 0 : 12); g.stroke(Path { $0.move(to: CGPoint(x: x - 9, y: ly)); $0.addLine(to: CGPoint(x: x + 9, y: ly)) }, with: .color(.secondary), lineWidth: 0.9) }
                            var head = g; head.translateBy(x: x, y: cy); head.rotate(by: .degrees(-18))
                            let oval = Path(ellipseIn: CGRect(x: -5.6, y: -4, width: 11.2, height: 8))
                            if n.beats >= 2 { head.stroke(oval, with: ink, lineWidth: 1.8) } else { head.fill(oval, with: ink) }
                            if n.beats < 4 { let sx = x + (up ? 5 : -5); g.stroke(Path { $0.move(to: CGPoint(x: sx, y: cy)); $0.addLine(to: CGPoint(x: sx, y: cy + (up ? -26 : 26))) }, with: ink, lineWidth: 1.4) }
                            if n.beats == 3 { g.fill(Path(ellipseIn: CGRect(x: x + 8.4, y: cy - 3.6, width: 3.2, height: 3.2)), with: ink) }
                        }
                    }
                    HStack(spacing: 0) { ForEach(Array(notes.enumerated()), id: \.offset) { i, n in Color.clear.frame(width: 16 + CGFloat(n.beats) * 8, height: 104).id(i).help(n.at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) } }.padding(.leading, 18)
                }
                .frame(width: width, height: 104)
            }
            .onChange(of: current) { _, i in if let i { withAnimation { proxy.scrollTo(i, anchor: .center) } } }
        }
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Color.primary.opacity(0.1)))
    }
}

/// Focus › Progress: the octagon and one section per drive.
struct FocusProgressView: View {
    @EnvironmentObject private var store: Store
    @StateObject private var player = PiecePlayer()
    @State private var newGoal = ""
    @State private var copied = false

    var body: some View {
        let all = store.focusSessions, levels = FocusGame.levels(all), s = store.settings
        let off = Set(FocusGame.Drive.allCases.filter { !s.driveOn($0) })
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 20) {
                OctagonChart(levels: levels, off: off).frame(width: 380, height: 270)
                VStack(alignment: .leading, spacing: 8) {
                    Label("Eight drives", systemImage: "octagon").font(.app(.headline))
                    Text("The game follows the Octalysis framework by Yu-kai Chou, which sorts what keeps people going into eight drives. Each drive here has one feature, and the shape shows how much each has been in use over the last 30 days. The upper ones work by reward and the lower ones by urgency, so a shape that leans to the top is the one to aim for.")
                    Text("Everything is worked out from your sessions. Any part can be hidden.")
                    if !off.isEmpty {
                        HStack { ForEach(FocusGame.Drive.allCases.filter(off.contains)) { d in Button("Show \(d.thing.lowercased())") { toggle(d) }.controlSize(.small) } }
                    }
                }
                .font(.app(.callout)).foregroundStyle(.secondary)
            }
            .padding(14).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color(nsColor: .controlBackgroundColor)))
            section(.meaning, levels) { goals(all) }
            section(.accomplishment, levels) { badges(all) }
            section(.creativity, levels) {
                ForEach(FocusChallenge.allCases) { c in
                    let tried = all.filter { $0.challenge == c.rawValue }
                    HStack { Label(c.title, systemImage: c.symbol).bold(); Text(c.detail).foregroundStyle(.secondary); Spacer(); Text("+\(c.points) · kept \(tried.filter(\.challengeMet).count) of \(tried.count)") }.font(.app(.callout))
                }
            }
            section(.ownership, levels) { ownership(all) }
            section(.social, levels) { pace(all) }
            section(.scarcity, levels) { questWeek(all) }
            section(.curiosity, levels) { finds(all) }
            section(.avoidance, levels) { streak(all) }
        }
        .onDisappear { player.stop() }
    }

    private func toggle(_ d: FocusGame.Drive) {
        if let i = store.settings.focusDrivesOff.firstIndex(of: d.rawValue) { store.settings.focusDrivesOff.remove(at: i) } else { store.settings.focusDrivesOff.append(d.rawValue) }
    }

    @ViewBuilder private func section<C: View>(_ d: FocusGame.Drive, _ levels: [Double], @ViewBuilder _ content: () -> C) -> some View {
        if store.settings.driveOn(d) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Label(d.thing, systemImage: d.symbol).font(.app(.headline))
                    Text("\(d.sub) · \(Int((levels[FocusGame.Drive.allCases.firstIndex(of: d)!] * 100).rounded()))%").font(.app(.caption)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Hide") { toggle(d) }.buttonStyle(.link).font(.app(.caption)).help("Hide this part of the game")
                }
                Text(d.text).font(.app(.caption)).foregroundStyle(.secondary)
                content()
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    @ViewBuilder private func goals(_ all: [FocusSession]) -> some View {
        let m = FocusGame.goalMinutes(all)
        if store.settings.focusGoals.isEmpty { Text("There are no goals yet.").font(.app(.callout)).foregroundStyle(.secondary) }
        ForEach(store.settings.focusGoals) { g in
            HStack {
                if g.id == store.settings.focusGoal { Image(systemName: "flag.fill").foregroundStyle(Theme.accent) }
                Text(g.title).lineLimit(1)
                Spacer()
                Text(dur(m[g.id] ?? 0)).bold()
                if g.id == store.settings.focusGoal { Text("current").font(.app(.caption)).foregroundStyle(.secondary) }
                else { Button("Make current") { store.settings.focusGoal = g.id }.controlSize(.small) }
                Button { store.settings.focusGoals.removeAll { $0.id == g.id }; if store.settings.focusGoal == g.id { store.settings.focusGoal = "" } } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove this goal (its sessions keep their time)")
            }
        }
        HStack {
            TextField("A goal, such as: get ready for the chemistry olympiad", text: $newGoal).textFieldStyle(.roundedBorder).onSubmit(addGoal)
            Button("Add", action: addGoal).disabled(newGoal.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
    private func addGoal() {
        let t = newGoal.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let g = FocusGoal(title: t)
        store.settings.focusGoals.append(g)
        if store.settings.focusGoal.isEmpty { store.settings.focusGoal = g.id }
        newGoal = ""
    }

    private func badges(_ all: [FocusSession]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(FocusGame.badges(all)) { b in
                VStack(alignment: .leading, spacing: 3) {
                    Image(systemName: b.symbol).font(.app(.title3)).foregroundStyle(b.earned ? Color.orange : .secondary)
                    Text(b.title).bold()
                    Text(b.text).font(.app(.caption2)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if b.earned { Text("earned").font(.app(.caption2)).foregroundStyle(.green) }
                    else { ProgressView(value: Double(b.value), total: Double(b.target)); Text("\(b.value) of \(b.target)").font(.app(.caption2)).foregroundStyle(.secondary) }
                }
                .padding(10).frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading).opacity(b.earned ? 1 : 0.75)
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(b.earned ? Color.orange.opacity(0.5) : Color.primary.opacity(0.12)))
            }
        }
    }

    @ViewBuilder private func ownership(_ all: [FocusSession]) -> some View {
        let notes = FocusGame.piece(all), col = FocusGame.collection(all)
        if notes.isEmpty { Text("The first session of 5 minutes or more writes the first note.").font(.app(.callout)).foregroundStyle(.secondary) }
        else {
            StaffView(notes: notes, current: player.current)
            HStack {
                Button { player.toggle(notes) } label: { Label(player.playing ? "Stop" : "Play", systemImage: player.playing ? "stop.fill" : "play.fill") }
                Text("The last \(plural(notes.count, "session")). The more focused a session, the higher its note, and the longer it lasted, the longer the note.").font(.app(.caption)).foregroundStyle(.secondary)
            }
        }
        Text("Collection").font(.app(.callout).weight(.semibold)) + Text("  \(col.count) of \(FocusGame.cards.count)").font(.app(.callout)).foregroundColor(.secondary)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) { ForEach(FocusGame.cards) { TermCard(card: $0, count: col[$0.id] ?? 0) } }
    }

    @ViewBuilder private func pace(_ all: [FocusSession]) -> some View {
        let p = FocusGame.pace(all), diff = p.now - p.then, top = Double(max(p.now, p.lastWeek, 1))
        ForEach([("This week", p.now), ("Last week by now", p.then), ("All of last week", p.lastWeek)], id: \.0) { l, v in
            HStack { Text(l).frame(width: 130, alignment: .leading); ProgressView(value: Double(v), total: top).tint(l == "This week" ? .green : Theme.accent); Text(dur(v)).bold().frame(width: 100, alignment: .trailing) }.font(.app(.callout))
        }
        HStack {
            Text(diff == 0 ? "You are level with last week." : diff > 0 ? "You are \(dur(diff)) ahead of last week at this point." : "You are \(dur(-diff)) behind last week at this point.").font(.app(.callout))
            Spacer()
            Button(copied ? "Copied" : "Copy summary") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(FocusGame.summary(all), forType: .string)
                copied = true; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
            }
        }
    }

    @ViewBuilder private func questWeek(_ all: [FocusSession]) -> some View {
        HStack {
            ForEach(0..<7, id: \.self) { i in
                let d = Date().adding(days: i - 6), k = DateKey.string(d), q = k < FocusGame.since ? nil : FocusGame.quests(on: k, all)
                VStack(spacing: 4) {
                    Text(d.formatted(.dateTime.weekday(.abbreviated))).foregroundStyle(.secondary)
                    HStack(spacing: 4) { ForEach(0..<3, id: \.self) { n in Circle().strokeBorder(n < (q?.done ?? 0) ? Color.green : .secondary.opacity(0.5), lineWidth: 1.5).background(Circle().fill(n < (q?.done ?? 0) ? Color.green : .clear)).frame(width: 9, height: 9) } }
                    Text((q?.points ?? 0) > 0 ? "+\(q!.points)" : " ").foregroundStyle(.secondary)
                }
                .font(.app(.caption2)).frame(maxWidth: .infinity)
            }
        }
        Text("In all, quests have given \(FocusGame.questPoints(all)) points.").font(.app(.caption)).foregroundStyle(.secondary)
    }

    @ViewBuilder private func finds(_ all: [FocusSession]) -> some View {
        let list = all.sorted { $0.startedAt > $1.startedAt }.compactMap { s in FocusGame.find(s).map { (s, $0) } }.prefix(5)
        if list.isEmpty { Text("Nothing yet. A session of 15 minutes or more, at least 75% focused, usually turns something up.").font(.app(.callout)).foregroundStyle(.secondary) }
        else {
            ForEach(Array(list), id: \.0.id) { s, c in
                HStack { TermCard(card: c, count: 1).frame(width: 150); Text(c.text).foregroundStyle(.secondary); Spacer(); Text(s.startedAt.formatted(.dateTime.month(.abbreviated).day()) + (c.tier.points > 0 ? " · +\(c.tier.points)" : "")).foregroundStyle(.secondary) }.font(.app(.callout))
            }
            Text("About 3 of 4 sessions of 15 minutes at 75% focused turn something up. Of those, 3 in 10 are uncommon (+5) and 1 in 10 is rare (+15).").font(.app(.caption)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func streak(_ all: [FocusSession]) -> some View {
        let st = FocusGame.streak(all), days = Set(all.map { DateKey.string($0.startedAt) }), rested = Set(st.rested)
        HStack(spacing: 24) {
            ForEach([("\(st.current)", st.current == 1 ? "day in a row" : "days in a row"), ("\(st.best)", "best"), ("\(st.rest)", "of \(FocusGame.maxRest) rest days")], id: \.1) { n, l in
                HStack(alignment: .firstTextBaseline, spacing: 5) { Text(n).font(.app(.title2).weight(.bold)).monospacedDigit(); Text(l).foregroundStyle(.secondary) }
            }
        }
        HStack(spacing: 3) {
            ForEach(0..<35, id: \.self) { i in
                let d = Date().adding(days: i - 34), k = DateKey.string(d)
                RoundedRectangle(cornerRadius: 2).fill(days.contains(k) ? Theme.accent : rested.contains(k) ? Theme.accent.opacity(0.35) : Color.primary.opacity(0.1)).frame(height: 18)
                    .help(d.formatted(.dateTime.month(.abbreviated).day()) + (days.contains(k) ? ": session" : rested.contains(k) ? ": rest day used" : ""))
            }
        }
    }
}
