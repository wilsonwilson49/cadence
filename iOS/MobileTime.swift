import SwiftUI

/// Time management: what takes your time each day, week or month, and how much of the week or month remains.
struct TimeScreen: View {
    @EnvironmentObject private var store: Store
    @AppStorage("timePeriod") private var periodRaw = "week"
    @State private var editing: TimeTaker?

    var body: some View {
        let period = TimeBudget.Period(rawValue: periodRaw) ?? .week
        let takers = store.settings.timeTakers
        let sum = TimeBudget.summary(takers, period)
        let when = period == .week ? "this week" : "in \(Date().formatted(.dateTime.month(.wide)))"
        List {
            Section {
                Picker("Period", selection: $periodRaw) {
                    ForEach(TimeBudget.Period.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(TimeBudget.format(sum.left)).font(.app(.largeTitle).bold()).foregroundStyle(sum.left < 0 ? .red : .primary)
                        Text(sum.left < 0 ? "over \(when)" : "left \(when)").foregroundStyle(.secondary)
                    }
                    Text(sum.items.isEmpty ? "Add what takes your time below, such as sleep, school and practice."
                         : sum.left < 0
                         ? "What you listed needs more than the \(TimeBudget.format(sum.total)) there are \(when)."
                         : "Out of \(TimeBudget.format(sum.total)), \(TimeBudget.format(sum.taken)) are taken. That leaves about \(TimeBudget.format(sum.leftPerDay)) a day.")
                        .font(.app(.callout)).foregroundStyle(.secondary)
                    TimeBudgetBar(summary: sum).padding(.top, 4)
                }
                .padding(.vertical, 4)
            }
            Section {
                ForEach(Array(takers.enumerated()), id: \.element.id) { i, t in
                    Button { editing = t } label: {
                        HStack {
                            Circle().fill(TimeBudget.color(i)).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.name).foregroundStyle(.primary)
                                Text("\(TimeBudget.format(Double(t.minutes))) \(TimeBudget.perLabel(t.per))").font(.app(.caption)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(TimeBudget.format(sum.items[i].minutes)).font(.app(.callout).monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { store.settings.timeTakers.remove(atOffsets: $0) }
                Button { editing = TimeTaker(name: "", minutes: 60, per: "week") } label: { Label("Add something that takes your time", systemImage: "plus") }
            } header: { Text("What takes your time") } footer: {
                Text("Each amount counts \(period == .week ? "in a week" : "in this month"): a day's amount on every day, a week's spread over the days, and a month's as 12/52 of it in a week.")
            }
            let missing = TimeBudget.common.filter { c in !takers.contains { $0.name.lowercased() == c.name.lowercased() } }
            if !missing.isEmpty {
                Section("Common ones") {
                    ForEach(missing) { c in
                        Button { var n = c; n.id = UUID(); store.settings.timeTakers.append(n) } label: {
                            Label("\(c.name), \(TimeBudget.format(Double(c.minutes))) \(TimeBudget.perLabel(c.per))", systemImage: "plus.circle")
                        }
                    }
                }
            }
        }
        .navigationTitle("Time Management")
        .sheet(item: $editing) { t in TimeTakerForm(taker: t, isNew: !takers.contains { $0.id == t.id }) }
    }
}

private struct TimeTakerForm: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var taker: TimeTaker
    let isNew: Bool
    @State private var hours = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name, e.g. Sleep", text: $taker.name)
                HStack {
                    TextField("Hours", text: $hours).keyboardType(.decimalPad)
                    Text("hours").foregroundStyle(.secondary)
                }
                Picker("Each", selection: $taker.per) {
                    ForEach(TimeBudget.pers, id: \.self) { Text(TimeBudget.perLabel($0)).tag($0) }
                }
                if !isNew {
                    Button("Remove", role: .destructive) { store.settings.timeTakers.removeAll { $0.id == taker.id }; dismiss() }
                }
            }
            .navigationTitle(isNew ? "Add" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let m = TimeBudget.parseHours(hours) else { return }
                        taker.minutes = m
                        taker.name = taker.name.trimmingCharacters(in: .whitespaces)
                        if let i = store.settings.timeTakers.firstIndex(where: { $0.id == taker.id }) { store.settings.timeTakers[i] = taker }
                        else { store.settings.timeTakers.append(taker) }
                        dismiss()
                    }
                    .disabled(taker.name.trimmingCharacters(in: .whitespaces).isEmpty || TimeBudget.parseHours(hours) == nil)
                }
            }
            .onAppear { hours = TimeBudget.hoursText(taker.minutes) }
        }
    }
}
