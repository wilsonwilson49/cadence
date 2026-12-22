import SwiftUI

/// The first-run questions: how often you put things off, then the pressure mode that suits you (PressureMode).
/// Shown once, until a mode has been picked on any device, and again from Settings › Pressure. The web has the same
/// pages (onboardingDialog in app.js).
struct OnboardingView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    /// From Settings: straight to the questions, and Back from the first one closes it.
    let retake: Bool
    @State private var page: Int
    @State private var answers: [Int?] = Array(repeating: nil, count: PressureQuiz.questions.count)
    @State private var picked: PressureMode?

    init(retake: Bool = false, page: Int? = nil) {
        self.retake = retake
        _page = State(initialValue: page ?? (retake ? 1 : 0))
    }

    private var count: Int { PressureQuiz.questions.count }
    private var resultPage: Int { count + 1 }
    private var suggested: PressureMode { PressureQuiz.suggestion(answers) }
    private var choice: PressureMode { picked ?? suggested }

    var body: some View {
        VStack(spacing: 0) {
            if page > 0 { progress.padding(.horizontal, 28).padding(.top, 22) }
            ScrollView {
                Group {
                    if page == 0 { welcome }
                    else if page <= count { question(PressureQuiz.questions[page - 1]) }
                    else { result }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            Divider()
            footer.padding(.horizontal, 28).padding(.vertical, 14)
        }
        #if os(macOS)
        .frame(width: 600, height: page == 0 ? 400 : 620)
        #endif
        .animation(.easeOut(duration: 0.2), value: page)
        // Picked on another device while this one waited on the welcome page: nothing to ask any more.
        .onChange(of: store.settings.pressureMode) { _, v in if !retake && page == 0 && !v.isEmpty { dismiss() } }
    }

    // MARK: Pages

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "gauge.with.dots.needle.50percent")
                .font(.system(size: 40, weight: .regular)).foregroundStyle(Theme.accent)
            Text("Welcome to Ostinary").font(Theme.heading(28))
            Text("Ostinary keeps your tasks, calendar, focus sessions and habits in one place, and reminds you about them.")
                .font(.app(.body))
            Text("First, four questions about how you work. Your answers decide how often Ostinary reminds you and how hard it keeps after you when you put something off.")
                .font(.app(.body)).foregroundStyle(.secondary)
            Text("You can change this at any time in Settings › Pressure.")
                .font(.app(.callout)).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func question(_ q: PressureQuiz.Question) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Question \(q.id + 1) of \(count)").font(.app(.callout)).foregroundStyle(.secondary)
            Text(q.text).font(Theme.heading(22)).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                ForEach(Array(q.answers.enumerated()), id: \.offset) { i, a in
                    let on = answers[q.id] == i
                    Button {
                        answers[q.id] = i
                        // On to the next page a moment later, so the pick shows first.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { if page == q.id + 1 { page += 1 } }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Theme.accent : .secondary)
                            Text(a).font(.app(.body)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(card(on))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your pressure mode").font(.app(.callout)).foregroundStyle(.secondary)
            Text("Based on your answers, \(suggested.title) suits you best.").font(Theme.heading(22))
                .fixedSize(horizontal: false, vertical: true)
            Text("You can pick a different one. Each says what it does.").font(.app(.callout)).foregroundStyle(.secondary)
            VStack(spacing: 8) {
                ForEach(PressureMode.allCases) { m in modeCard(m) }
            }
            Text("Tasks you already have are not changed. You can switch modes, or change any of these settings, at any time in Settings › Pressure.")
                .font(.app(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func modeCard(_ m: PressureMode) -> some View {
        let on = m == choice
        return Button { picked = m } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Image(systemName: m.symbol).font(.system(size: 22)).foregroundStyle(on ? Theme.accent : .secondary).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(m.title).font(.app(.headline)).foregroundStyle(.primary)
                            if m == suggested {
                                Text("Suggested").font(.app(.caption).weight(.medium)).foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Capsule().fill(Theme.accent.opacity(0.14)))
                            }
                        }
                        Text(m.who).font(.app(.callout)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.accent : .secondary)
                }
                if on {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(m.does, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(Color.secondary).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                                Text(line).font(.app(.callout)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.leading, 40)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(card(on))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Pieces

    private func card(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(on ? Theme.accent.opacity(0.10) : Color.primary.opacity(0.04))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Theme.accent.opacity(0.7) : Color.primary.opacity(0.10)))
    }

    /// One bar per question and one for the result.
    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(1...resultPage, id: \.self) { i in
                Capsule().fill(i <= page ? Theme.accent : Color.primary.opacity(0.12)).frame(height: 4)
            }
        }
    }

    private var footer: some View {
        HStack {
            if page == 0 {
                Button("Skip for now", action: skip)
            } else {
                Button(retake && page == 1 ? "Cancel" : "Back") { if retake && page == 1 { dismiss() } else { page -= 1 } }
            }
            Spacer()
            if page == 0 {
                Button("Start") { page = 1 }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else if page <= count {
                Button("Next") { page += 1 }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(answers[page - 1] == nil)
            } else {
                Button("Use \(choice.title)") { finish(choice) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    private func finish(_ m: PressureMode) {
        var s = store.settings
        m.apply(to: &s)
        store.settings = s
        dismiss()
    }

    /// Keeps the settings as they are; Settings › Pressure can still pick a mode later.
    private func skip() {
        store.settings.pressureMode = PressureMode.current(store.settings)?.rawValue ?? "custom"
        dismiss()
    }
}
