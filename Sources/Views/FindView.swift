import SwiftUI

/// Find (⌘K): screens, actions, tasks, projects, notes and reflections, and adding a task by typing it (the quick-add
/// words work here). Same as findResults on the web.
struct FindView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var sel = 0
    @FocusState private var focused: Bool

    struct Row: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let sub: String
        let go: () -> Void
    }

    private var rows: [Row] {
        let q = text.trimmingCharacters(in: .whitespaces)
        func has(_ s: String?) -> Bool { (s ?? "").localizedCaseInsensitiveContains(q) }
        var out: [Row] = []
        if !q.isEmpty {
            let p = QuickAdd(q)
            out.append(Row(id: "add", symbol: "plus", title: "Add “\(p.title.isEmpty ? q : p.title)”", sub: p.summary.isEmpty ? "a new task for today" : p.summary) {
                store.upsert(p.task(fallback: q, settings: store.settings))
            })
        }
        for s in Screen.allCases where q.isEmpty || has(s.title) {
            out.append(Row(id: "s-\(s.rawValue)", symbol: s.symbol, title: s.title, sub: "Go to") { model.screen = s })
        }
        let actions: [(String, String, () -> Void)] = [
            ("plus", "New task", { model.newTask() }), ("calendar", "New event", { model.newEvent() }),
            ("pencil.and.scribble", "Quick focus on paper", { model.screen = .focus; model.focus.startQuick(.paper, minutes: nil) }),
            ("moon", "Quick focus off screen", { model.screen = .focus; model.focus.startQuick(.offscreen, minutes: nil) }),
            ("sun.max", "Check in", { model.engine.triggerCheckIn(reason: .manual) }),
        ]
        for (sym, title, go) in actions where q.isEmpty || has(title) { out.append(Row(id: "a-\(title)", symbol: sym, title: title, sub: "Action", go: go)) }
        guard !q.isEmpty else { return Array(out.prefix(12)) }
        let tasks = store.tasks.filter { $0.archived != true && (has($0.title) || $0.tagList.contains(where: has) || has($0.notes)) }
            .sorted { (has($0.title) ? 0 : 1, $1.startDate) < (has($1.title) ? 0 : 1, $0.startDate) }.prefix(8)
        for t in tasks {
            let kind = t.isEvent ? "Event" : t.isHabit ? "Habit" : "Task"
            let when = t.planSummary ?? t.startDate.formatted(.dateTime.month(.abbreviated).day())
            out.append(Row(id: "t-\(t.id)", symbol: t.isEvent ? "calendar" : t.isHabit ? "arrow.triangle.2.circlepath" : "checklist",
                           title: t.title.isEmpty ? "Untitled" : t.title, sub: ([kind, when] + t.tagList.map { "#\($0)" }).joined(separator: " · ")) { model.edit(t) })
        }
        for l in store.activeLists where has(l.title) || has(l.notes) {
            out.append(Row(id: "l-\(l.id)", symbol: "checklist", title: l.title.isEmpty ? "Untitled list" : l.title, sub: "List") { model.openList(l.id) })
        }
        for p in store.projects where p.archived != true && (has(p.title) || p.rows().contains { has($0.item.title) }) {
            out.append(Row(id: "p-\(p.id)", symbol: "square.stack.3d.up", title: p.title.isEmpty ? "Untitled project" : p.title, sub: "Project") {
                model.openProjectID = p.id; model.screen = .projects
            })
        }
        for n in store.notes.filter({ has($0.title) || has($0.body) }).prefix(4) {
            out.append(Row(id: "n-\(n.id)", symbol: "note.text", title: n.title.isEmpty ? "Untitled note" : n.title, sub: "Note") { model.screen = .notes })
        }
        for r in store.reflections.filter({ has($0.text) || has($0.taskTitle) }).prefix(3) {
            out.append(Row(id: "r-\(r.id)", symbol: "text.quote", title: r.taskTitle, sub: "Reflection · " + String(r.text.prefix(80))) { model.screen = .reflections })
        }
        return Array(out.prefix(24))
    }

    var body: some View {
        let list = rows
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a task, note or screen, or type a task to add it", text: $text)
                    .textFieldStyle(.plain).font(.app(.title3)).focused($focused)
                    .onSubmit { go(list, sel) }
                    .onChange(of: text) { _, _ in sel = 0 }
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                            Button { go(list, i) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: r.symbol).frame(width: 20).foregroundStyle(i == sel ? Color.accentColor : .secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(r.title).fontWeight(.semibold).lineLimit(1)
                                        Text(r.sub).font(.app(.caption)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 6).fill(i == sel ? Color.accentColor.opacity(0.15) : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(i)
                        }
                        if list.isEmpty { Text("Nothing found.").foregroundStyle(.secondary).padding() }
                    }
                    .padding(6)
                }
                .onChange(of: sel) { _, s in proxy.scrollTo(s) }
            }
            .frame(height: 380)
            Divider()
            Text("↑ ↓ to choose · Return to open · Esc to close").font(.app(.caption)).foregroundStyle(.secondary).padding(8)
        }
        .frame(width: 600)
        .onAppear { focused = true }
        .onKeyPress(.downArrow) { sel = min(sel + 1, max(0, list.count - 1)); return .handled }
        .onKeyPress(.upArrow) { sel = max(sel - 1, 0); return .handled }
        .onExitCommand { dismiss() }
    }

    private func go(_ list: [Row], _ i: Int) {
        guard list.indices.contains(i) else { return }
        let r = list[i]
        dismiss()
        DispatchQueue.main.async { r.go() }
    }
}
