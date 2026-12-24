import SwiftUI
import Charts

struct TemperatureChartView: View, Equatable {
    let data: [ReportingPoint]
    var unit = SettingsViewModel.TemperatureUnit.celsius

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.data == rhs.data && lhs.unit == rhs.unit }

    @State private var selectedDate: Date? = nil

    private var yRange: ClosedRange<Double> {
        let vals = data.map { unit.value($0.value) }
        let lo = (vals.min() ?? unit.value(50)) - 5
        let hi = (vals.max() ?? unit.value(80)) + 5
        return lo...hi
    }

    var body: some View {
        Chart {
            // Tooltip cursor
            if let date = selectedDate,
               let nearest = data.min(by: { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }) {
                RuleMark(x: .value("Selected", nearest.time))
                    .foregroundStyle(.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, alignment: .leading, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartPointTooltip(time: nearest.time,
                                          entries: [(nil, unit.format(nearest.value), .orange)])
                    }
            }
            // Data
            ForEach(data) { point in
                AreaMark(
                    x: .value("Time", point.time),
                    y: .value("Temperature", unit.value(point.value))
                )
                .foregroundStyle(
                    LinearGradient(colors: [.orange.opacity(0.4), .orange.opacity(0.05)],
                                   startPoint: .top, endPoint: .bottom)
                )
                LineMark(
                    x: .value("Time", point.time),
                    y: .value("Temperature", unit.value(point.value))
                )
                .foregroundStyle(.orange)
                .lineStyle(StrokeStyle(lineWidth: 2))
            }
        }
        .chartYScale(domain: yRange)
        // Only the plot: clipping the whole chart cuts the top label in half.
        .chartPlotStyle { $0.clipped() }
        .chartXAxis {
            AxisMarks(values: .stride(by: .minute, count: 15)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .chartYAxis {
            AxisMarks { v in
                AxisGridLine()
                AxisValueLabel { Text("\(v.as(Double.self).map { Int($0) } ?? 0)\(unit.symbol)") }
            }
        }
        .chartXSelection(value: $selectedDate)
        .frame(height: 160)
    }
}

#Preview {
    let now = Date()
    let pts: [Double] = [68, 71, 69, 73, 70, 72, 68, 71, 74, 70, 69, 72]
    let data = pts.enumerated().map { i, t in
        ReportingPoint(time: now.addingTimeInterval(Double(i - pts.count) * 300), value: t)
    }
    TemperatureChartView(data: data).padding()
}
