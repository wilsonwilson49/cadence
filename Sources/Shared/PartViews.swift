import SwiftUI

// Doing a longer task a part at a time (Parts.swift), for the Mac and iPhone apps. Same as partBox() on the web.

/// What's typed on the "Part of it" side of the reflection form.
struct PartDraft {
    var on = false
    /// A number of things ("12 of 24 problems") instead of a percentage.
    var counting = false
    var done = ""
    var of = ""
    var unit = ""

    init() {}
    init(_ occ: Occurrence, on: Bool) {
        let t = occ.task
        self.on = on && t.canDoPart && !occ.isResolved
        counting = t.partSize != nil
        done = "\(TaskParts.guess(total: t.partTotal, had: occ.partDone))"
        of = t.partSize.map(String.init) ?? ""
        unit = t.partUnit
    }

    private static func number(_ s: String) -> Int? { Int(s.trimmingCharacters(in: .whitespaces)) }
    var total: Int? { counting ? Self.number(of).flatMap { (2...TaskParts.max).contains($0) ? $0 : nil } : 100 }
    /// nil until it says how much is done, out of how much.
    var answer: PartAnswer? {
        guard let total, let n = Self.number(done), n >= 1 else { return nil }
        return PartAnswer(done: n, of: counting ? total : nil, unit: unit)
    }
    /// It says that all of it is done, so it checks the task off.
    var isAll: Bool { answer?.isAll == true }

    /// To a count: what it was before, or blank to fill in. To a percentage: the same share.
    mutating func switchMeasure(_ occ: Occurrence) {
        if counting {
            let n = Self.number(done) ?? 0
            done = n > 0 ? "\(TaskParts.rescale(n, from: max(total ?? 100, n + 1), to: 100))" : "50"
            counting = false
        } else {
            of = occ.task.partSize.map(String.init) ?? ""
            unit = occ.task.partUnit
            done = occ.task.partSize.map { "\(TaskParts.guess(total: $0, had: occ.partDone))" } ?? ""
            counting = true
        }
    }
}

/// "How much is done now?": a percentage, or a number of things out of how many there are.
struct PartPicker: View {
    let occ: Occurrence
    @Binding var draft: PartDraft

    private var note: String {
        if draft.isAll { return "That is all of it, so this checks it off." }
        if draft.counting, draft.answer == nil { return "Write how many are done, and how many there are in all." }
        return occ.partDone > 0 ? "Before this: \(occ.task.partLabel(occ.partDone))." : "Nothing was done before this."
    }
    private var slider: Binding<Double> {
        let top = Double(draft.total ?? 100)
        return Binding(get: { min(top, max(0, Double(draft.done) ?? 0)) },
                       set: { v in draft.done = "\(max(1, draft.counting ? Int(v.rounded()) : max(5, Int((v / 5).rounded()) * 5)))" })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How much is done now?").fontWeight(.medium)
            HStack(spacing: 8) {
                number("50", $draft.done).accessibilityLabel(draft.counting ? "How many are done now" : "Percent done now")
                if draft.counting {
                    Text("of")
                    number("24", $draft.of).accessibilityLabel("How many there are in all")
                    TextField("problems", text: $draft.unit).textFieldStyle(.roundedBorder).frame(maxWidth: 150)
                        .accessibilityLabel("What they are")
                } else { Text("%") }
                Spacer(minLength: 0)
            }
            Slider(value: slider, in: 0...Double(draft.total ?? 100)).disabled(draft.total == nil).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(note).font(.app(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(draft.counting ? "Use a percentage instead" : "Count problems or pages instead") { draft.switchMeasure(occ) }
                    .buttonStyle(.borderless).font(.app(.caption)).fixedSize()
            }
        }
    }

    private func number(_ hint: String, _ text: Binding<String>) -> some View {
        TextField(hint, text: text).textFieldStyle(.roundedBorder).frame(width: 64).multilineTextAlignment(.trailing).monospacedDigit()
        #if os(iOS)
            .keyboardType(.numberPad)
        #endif
    }
}

/// For the reflection on a part of something longer.
let partPrompts = [
    "What did you get through?",
    "Where did you stop, and what comes next?",
    "What was harder than you expected?",
    "What do you still need to look up or ask about?",
    "How long do you think the rest will take?",
]

/// The open check circle of a task that is partly done: its outline fills up as far as it is done.
struct PartArc: View {
    let fraction: Double
    let color: Color
    var size: CGFloat
    var body: some View {
        Circle().trim(from: 0, to: min(1, max(0, fraction)))
            .stroke(color, style: StrokeStyle(lineWidth: size * 0.13, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .frame(width: size * 0.83, height: size * 0.83)
            .animation(.spring(duration: 0.4), value: fraction)
            .allowsHitTesting(false)
    }
}

/// How much there is to do, in the task editor: "24", "problems". Empty means progress is a percentage.
struct PartSizeFields: View {
    @Binding var task: PlanTask
    var body: some View {
        HStack {
            Text("How much there is")
            Spacer()
            TextField("24", text: Binding(get: { task.part?.of.map(String.init) ?? "" }, set: { s in
                // (Kept as typed while editing; saving tidies it up with setPartSize.)
                let n = Int(s.filter(\.isNumber))
                var p = task.part ?? TaskParts(); p.of = n; task.part = p
            }))
            .labelsHidden().frame(width: 56).multilineTextAlignment(.trailing)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .accessibilityLabel("How many there are in all")
            TextField("problems, pages…", text: Binding(get: { task.part?.unit ?? "" }, set: { s in
                var p = task.part ?? TaskParts(); p.unit = s.isEmpty ? nil : s; task.part = p
            }))
            .labelsHidden().frame(width: 130).accessibilityLabel("What they are")
        }
    }
    static let note = "Optional, for a longer task such as a problem set. It can be done a part at a time: check it off, choose “Part of it”, and the rest stays on your list. Progress is a percentage, or a count if you write how much there is here."

    /// Before saving: the size as typed in `edited`, applied to the progress `saved` has.
    static func tidy(_ edited: inout PlanTask, saved: PlanTask?) {
        guard let typed = edited.part else { return }
        edited.part = saved?.part
        edited.setPartSize(typed.of, unit: typed.unit)
    }
}
