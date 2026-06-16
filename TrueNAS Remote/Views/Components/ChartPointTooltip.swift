import SwiftUI

/// Floating tooltip shown while the user hovers or scrubs over a chart.
/// Used with Swift Charts' chartXSelection + RuleMark annotation.
struct ChartPointTooltip: View {
    let time: Date
    /// Each entry: optional series label, formatted value string, dot color
    let entries: [(label: String?, value: String, color: Color)]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(time, format: .dateTime.hour().minute().second())
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
            ForEach(Array(entries.enumerated()), id: \.offset) { _, e in
                HStack(spacing: 4) {
                    Circle().fill(e.color).frame(width: 6, height: 6)
                    if let lbl = e.label {
                        Text(lbl).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Text(e.value)
                        .font(.system(size: 10).bold().monospacedDigit())
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1)
    }
}
