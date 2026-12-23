import SwiftUI
import Charts

struct ReportingView: View {
    @Environment(ReportingViewModel.self) private var vm
    @Environment(SettingsViewModel.self)  private var settings

    var body: some View {
        ScrollView {
            // LazyVStack — only renders visible charts instead of all 7 at once.
            // Plain VStack would hold 7 full Chart views in memory simultaneously
            // (each with LineMark + AreaMark + RuleMark + PointMark) and re-render
            // them all on every vm update. LazyVStack builds each card on first
            // scroll-into-view and destroys it when scrolled far off screen.
            LazyVStack(spacing: 12) {
                ReportingChartCard(title: "CPU Usage", icon: "cpu", unit: "%",
                                   series: vm.cpuSeries, yDomain: 0...100,
                                   timeRange: vm.selectedRange)
                ReportingChartCard(title: "System Load", icon: "gauge.with.dots.needle.bottom.50percent", unit: "",
                                   series: vm.loadSeries, timeRange: vm.selectedRange)
                ReportingChartCard(title: "Memory", icon: "memorychip", unit: " GB",
                                   series: vm.memorySeries.map { s in
                                       ReportingSeries(name: s.name,
                                                       points: s.points.map {
                                                           ReportingPoint(time: $0.time, value: $0.value / 1e9)
                                                       })
                                   }, timeRange: vm.selectedRange)
                ReportingChartCard(title: "Network I/O", icon: "network", unit: " MB/s",
                                   series: vm.networkSeries.map { s in
                                       ReportingSeries(name: s.name,
                                                       points: s.points.map {
                                                           ReportingPoint(time: $0.time, value: $0.value / 1e6)
                                                       })
                                   }, timeRange: vm.selectedRange)
                ReportingChartCard(title: "ZFS ARC Size", icon: "cylinder.split.1x2.fill", unit: " GB",
                                   series: vm.arcSeries.prefix(1).map { s in
                                       ReportingSeries(name: s.name,
                                                       points: s.points.map {
                                                           ReportingPoint(time: $0.time, value: $0.value / 1e9)
                                                       })
                                   }, timeRange: vm.selectedRange)
                ReportingChartCard(title: "CPU Temperature", icon: "thermometer.medium", unit: " °C",
                                   series: vm.tempSeries, timeRange: vm.selectedRange)
                if !vm.diskSeries.isEmpty {
                    ReportingChartCard(title: "Disk I/O", icon: "internaldrive", unit: " MB/s",
                                       series: vm.diskSeries.map { s in
                                           ReportingSeries(name: s.name,
                                                           points: s.points.map {
                                                               ReportingPoint(time: $0.time, value: $0.value / 1e6)
                                                           })
                                       }, timeRange: vm.selectedRange)
                }
            }
            .padding(.horizontal)
            .padding(.vertical)
        }
        .pageLoading(vm.isLoading && vm.cpuSeries.isEmpty)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                Picker("Range", selection: Bindable(vm).selectedRange) {
                    ForEach(ReportingViewModel.TimeRange.allCases, id: \.self) { r in
                        Text(r.label).tag(r)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 10)
                Divider()
            }
            .background(.bar)
        }
        .navigationTitle("Reporting")
        .loadFailures(vm.failures)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if vm.isLoading { ProgressView().controlSize(.small) }
            }
        }
        .task(id: vm.selectedRange) { await vm.refresh() }
    }
}

// MARK: - Chart Card (polished — #4)
struct ReportingChartCard: View {
    let title: String
    let icon: String
    let unit: String
    let series: [ReportingSeries]
    var yDomain: ClosedRange<Double>? = nil
    var timeRange: ReportingViewModel.TimeRange = .hour

    private let colors: [Color] = [.blue, .orange, .green, .purple, .red, .teal]
    @State private var selectedDate: Date? = nil

    // Latest value from the first (or only) series
    private var currentValue: Double? {
        series.first?.points.last?.value
    }
    // Average value for the first series
    private var avgValue: Double? {
        guard let pts = series.first?.points, !pts.isEmpty else { return nil }
        return pts.map(\.value).reduce(0, +) / Double(pts.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Header ──────────────────────────────────────────────
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                let displayVal = selectedDate.flatMap { nearestPoints(to: $0).first?.value } ?? currentValue
                if let val = displayVal {
                    Text(formatValue(val))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(colors[0])
                }
            }
            .padding(.bottom, 10)

            if series.isEmpty || series.allSatisfy({ $0.points.isEmpty }) {
                Text("No data").font(.caption).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 100, alignment: .center)
            } else {
                // ── Chart ────────────────────────────────────────────
                Chart {
                    // Hover/touch cursor with tooltip
                    if let date = selectedDate {
                        let pts = nearestPoints(to: date)
                        if let first = pts.first {
                            RuleMark(x: .value("Selected", date))
                                .foregroundStyle(.secondary.opacity(0.4))
                                .lineStyle(StrokeStyle(lineWidth: 1))
                                .annotation(
                                    position: .top, alignment: .leading, spacing: 4,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                                ) {
                                    ChartPointTooltip(
                                        time: first.time,
                                        entries: pts.map { p in
                                            (series.count > 1 ? p.name : nil, formatValue(p.value), p.color)
                                        }
                                    )
                                }
                        }
                    }

                    // Average rule line (single-series only)
                    if series.count == 1, let avg = avgValue {
                        RuleMark(y: .value("Avg", avg))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .foregroundStyle(.secondary.opacity(0.5))
                            .annotation(position: .trailing, alignment: .center) {
                                Text(formatValue(avg))
                                    .font(.system(size: 9)).foregroundStyle(.secondary)
                            }
                    }

                    ForEach(Array(series.enumerated()), id: \.offset) { idx, s in
                        let color = colors[idx % colors.count]

                        // Area under the line (single series only)
                        if series.count == 1 {
                            ForEach(s.points) { pt in
                                AreaMark(x: .value("Time", pt.time),
                                         y: .value(s.name, pt.value))
                                    .foregroundStyle(
                                        LinearGradient(
                                            gradient: Gradient(stops: [
                                                .init(color: color.opacity(0.25), location: 0),
                                                .init(color: color.opacity(0),    location: 1),
                                            ]),
                                            startPoint: .top, endPoint: .bottom)
                                    )
                                    .interpolationMethod(.catmullRom)
                            }
                        }

                        // Line
                        ForEach(s.points) { pt in
                            LineMark(x: .value("Time", pt.time),
                                     y: .value(s.name, pt.value),
                                     series: .value("Series", s.name))
                                .foregroundStyle(color)
                                .lineStyle(StrokeStyle(lineWidth: 1.5))
                                .interpolationMethod(.catmullRom)
                        }

                        // Endpoint dot on the last data point
                        if let last = s.points.last {
                            PointMark(x: .value("Time", last.time),
                                      y: .value(s.name, last.value))
                                .foregroundStyle(color)
                                .symbolSize(28)
                        }
                    }
                }
                .if(yDomain != nil) { $0.chartYScale(domain: yDomain!) }
                .chartXAxis {
                    switch timeRange {
                    case .hour:
                        AxisMarks(values: .stride(by: .minute, count: 15)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                .foregroundStyle(Color.secondary.opacity(0.2))
                            AxisValueLabel(format: .dateTime.hour().minute())
                                .font(.system(size: 9))
                        }
                    case .day:
                        AxisMarks(values: .stride(by: .hour, count: 4)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                .foregroundStyle(Color.secondary.opacity(0.2))
                            AxisValueLabel(format: .dateTime.hour())
                                .font(.system(size: 9))
                        }
                    case .week:
                        AxisMarks(values: .stride(by: .day, count: 1)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                .foregroundStyle(Color.secondary.opacity(0.2))
                            AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                                .font(.system(size: 9))
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(Color.secondary.opacity(0.15))
                        AxisValueLabel {
                            if let d = v.as(Double.self) {
                                Text(formatValue(d)).font(.system(size: 9))
                            }
                        }
                    }
                }
                .chartPlotStyle { plot in
                    plot.background(Color.secondary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                }
                .chartXSelection(value: $selectedDate)
                .frame(height: 140)
                .padding(.bottom, series.count > 1 ? 6 : 0)

                // ── Legend (multi-series) ────────────────────────────
                if series.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(Array(series.enumerated()), id: \.offset) { idx, s in
                                HStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(colors[idx % colors.count])
                                        .frame(width: 12, height: 3)
                                    Text(s.name)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func nearestPoints(to date: Date) -> [(name: String, time: Date, value: Double, color: Color)] {
        series.enumerated().compactMap { idx, s in
            guard let nearest = s.points.min(by: {
                abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date))
            }) else { return nil }
            return (s.name, nearest.time, nearest.value, colors[idx % colors.count])
        }
    }

    // Format value with unit for display
    private func formatValue(_ v: Double) -> String {
        // Use fewer decimal places for large numbers
        if abs(v) >= 100 { return String(format: "%.0f\(unit)", v) }
        if abs(v) >= 10  { return String(format: "%.1f\(unit)", v) }
        return String(format: "%.2f\(unit)", v)
    }
}

// MARK: - View modifier helper
private extension View {
    @ViewBuilder func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition { transform(self) } else { self }
    }
}

#Preview {
    ReportingView()
        .environment(ReportingViewModel())
        .environment(SettingsViewModel())
}
