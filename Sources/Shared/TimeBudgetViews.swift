import SwiftUI

// Time management pieces shared by the Mac and iPhone apps (rules in Model/TimeBudget.swift).

extension TimeBudget {
    static let palette: [Color] = [.blue, .teal, .green, .orange, .purple, .pink, .yellow, .red, .indigo, .brown]
    /// The color of the i-th time taker (same order as the web's).
    static func color(_ i: Int) -> Color { palette[i % palette.count] }
}

/// The period's time as one bar: each time taker in its color, then what's left in gray.
struct TimeBudgetBar: View {
    let summary: TimeBudget.Summary
    var height: CGFloat = 22
    var body: some View {
        GeometryReader { geo in
            let scale = max(summary.total, summary.taken, 1)
            HStack(spacing: 2) {
                ForEach(Array(summary.items.enumerated()), id: \.offset) { i, it in
                    if it.minutes > 0 {
                        Rectangle().fill(TimeBudget.color(i)).frame(width: max(2, geo.size.width * it.minutes / scale))
                    }
                }
                if summary.left > 0 { Rectangle().fill(Color.primary.opacity(0.08)) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("\(TimeBudget.format(summary.taken)) taken, \(TimeBudget.format(summary.left)) \(summary.left < 0 ? "over" : "left")")
    }
}
