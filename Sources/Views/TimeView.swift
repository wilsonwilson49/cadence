import SwiftUI

/// Time management: list what takes your time each day, week or month, and see how much of the week or month remains.
struct TimeManagementView: View {
    @EnvironmentObject private var store: Store
    @AppStorage("timePeriod") private var periodRaw = "week"
    @State private var name = ""
    @State private var hours = ""
    @State private var per = "week"

    var body: some View {
        let period = TimeBudget.Period(rawValue: periodRaw) ?? .week
        let takers = store.settings.timeTakers
        let sum = TimeBudget.summary(takers, period)
        VStack(spacing: 0) {
            ScreenHeader(title: "Time Management", subtitle: "List what takes your time each day, week or month, and see how much time remains.") {
                Picker("", selection: $periodRaw) {
                    ForEach(TimeBudget.Period.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Card { summary(sum, period) }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(text: "What takes your time", symbol: "hourglass", count: takers.count)
                        Card {
                            VStack(spacing: 0) {
                                ForEach(Array(takers.enumerated()), id: \.element.id) { i, t in
                                    if i > 0 { Divider() }
                                    row(t, color: TimeBudget.color(i), minutes: sum.items[i].minutes, period: period)
                                }
                                if !takers.isEmpty { Divider().padding(.vertical, 4) }
                                addRow
                            }
                        }
                        let missing = TimeBudget.common.filter { c in !takers.contains { $0.name.lowercased() == c.name.lowercased() } }
                        if !missing.isEmpty {
                            FlowLayout(spacing: 6) {
                                Text("Common ones:").font(.app(.caption)).foregroundStyle(.secondary)
                                ForEach(missing) { c in
                                    Button("\(c.name), \(TimeBudget.format(Double(c.minutes))) \(TimeBudget.perLabel(c.per))") { add(c) }
                                        .controlSize(.small)
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                    Text("A day's amount counts on every day of the week or month. A week's amount is spread over the days, so a 31-day month has 31/7 weeks of it, and a month's amount counts as 12/52 of a month in a week.")
                        .font(.app(.caption)).foregroundStyle(.secondary)
                }
                .padding(28)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private func summary(_ sum: TimeBudget.Summary, _ period: TimeBudget.Period) -> some View {
        let when = period == .week ? "this week" : "in \(Date().formatted(.dateTime.month(.wide)))"
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(TimeBudget.format(sum.left)).font(Theme.heading(34)).foregroundStyle(sum.left < 0 ? .red : .primary)
                Text(sum.left < 0 ? "over \(when)" : "left \(when)").font(.app(.title3)).foregroundStyle(.secondary)
                Spacer()
            }
            Text(sum.items.isEmpty ? "Add what takes your time below, such as sleep, school and practice."
                 : sum.left < 0
                 ? "What you listed needs more than the \(TimeBudget.format(sum.total)) there are \(when)."
                 : "Out of \(TimeBudget.format(sum.total)), \(TimeBudget.format(sum.taken)) are taken. That leaves about \(TimeBudget.format(sum.leftPerDay)) a day.")
                .foregroundStyle(.secondary)
            TimeBudgetBar(summary: sum)
            if !sum.items.isEmpty {
                FlowLegend(items: sum.items.enumerated().map { (TimeBudget.color($0.offset), "\($0.element.taker.name) \(TimeBudget.format($0.element.minutes))") }
                           + (sum.left > 0 ? [(Color.primary.opacity(0.15), "Left \(TimeBudget.format(sum.left))")] : []))
            }
        }
    }

    private func row(_ t: TimeTaker, color: Color, minutes: Double, period: TimeBudget.Period) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 10, height: 10)
            TextField("Name", text: binding(t.id, \.name)).textFieldStyle(.plain).font(.app(.body))
            TextField("Hours", value: Binding(get: { Double(t.minutes) / 60 }, set: { v in update(t.id) { $0.minutes = max(1, Int((v * 60).rounded())) } }),
                      format: .number.precision(.fractionLength(0...2)))
                .multilineTextAlignment(.trailing).frame(width: 56)
            Text("h").foregroundStyle(.secondary)
            Picker("", selection: binding(t.id, \.per)) {
                ForEach(TimeBudget.pers, id: \.self) { Text(TimeBudget.perLabel($0)).tag($0) }
            }
            .labelsHidden().fixedSize()
            Text("\(TimeBudget.format(minutes)) \(period == .week ? "a week" : "this month")")
                .font(.app(.caption).monospacedDigit()).foregroundStyle(.secondary).frame(width: 130, alignment: .trailing)
            Button { store.settings.timeTakers.removeAll { $0.id == t.id } } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove")
        }
        .padding(.vertical, 6)
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor)
            TextField("Add something that takes your time, e.g. Sleep", text: $name).textFieldStyle(.plain).onSubmit(addTyped)
            TextField("Hours", text: $hours).multilineTextAlignment(.trailing).frame(width: 56).onSubmit(addTyped)
            Text("h").foregroundStyle(.secondary)
            Picker("", selection: $per) {
                ForEach(TimeBudget.pers, id: \.self) { Text(TimeBudget.perLabel($0)).tag($0) }
            }
            .labelsHidden().fixedSize()
            Button("Add", action: addTyped)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || TimeBudget.parseHours(hours) == nil)
        }
        .padding(.vertical, 4)
    }

    private func addTyped() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let m = TimeBudget.parseHours(hours) else { return }
        add(TimeTaker(name: n, minutes: m, per: per))
        name = ""; hours = ""
    }
    private func add(_ t: TimeTaker) { var t = t; t.id = UUID(); store.settings.timeTakers.append(t) }
    private func update(_ id: UUID, _ change: (inout TimeTaker) -> Void) {
        guard let i = store.settings.timeTakers.firstIndex(where: { $0.id == id }) else { return }
        change(&store.settings.timeTakers[i])
    }
    private func binding<V>(_ id: UUID, _ key: WritableKeyPath<TimeTaker, V>) -> Binding<V> {
        Binding(get: { store.settings.timeTakers.first { $0.id == id }![keyPath: key] }, set: { v in update(id) { $0[keyPath: key] = v } })
    }
}

/// Colored dots with labels, wrapping onto more lines as needed.
private struct FlowLegend: View {
    let items: [(Color, String)]
    var body: some View {
        FlowLayout(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                HStack(spacing: 5) {
                    Circle().fill(it.0).frame(width: 8, height: 8)
                    Text(it.1).font(.app(.caption)).foregroundStyle(.secondary)
                }
            }
        }
    }
}
