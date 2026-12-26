import SwiftUI

// MARK: - Root content

struct WatchContentView: View {
    @Environment(WatchViewModel.self) private var vm

    var body: some View {
        if let p = vm.payload {
            TabView {
                WatchMetricsPage(payload: p)
                WatchPoolsPage(pools: p.pools)
            }
            // watchOS 10+ uses vertical page scrolling by default;
            // no explicit tabViewStyle needed for watchOS 26.
        } else {
            // No payload yet — prompt user to open iPhone app
            VStack(spacing: 10) {
                Image(systemName: "server.rack")
                    .font(.title2)
                    .foregroundStyle(.blue)
                Text("Open TrueNAS Remote on iPhone")
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
            }
        }
    }
}

// MARK: - Page 1: Metrics (CPU ring + RAM ring + pool health + alerts + temp)

private struct WatchMetricsPage: View {
    let payload: WatchPayload

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Hostname header
                Text(payload.hostname)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                // CPU and RAM rings side by side
                HStack(spacing: 14) {
                    WatchRing(
                        value: payload.cpuPercent / 100,
                        label: "CPU",
                        color: payload.cpuPercent > 85 ? .red
                             : payload.cpuPercent > 60 ? .orange : .blue
                    )
                    WatchRing(
                        value: payload.memPercent / 100,
                        label: "RAM",
                        color: .purple
                    )
                }
                .padding(.vertical, 2)

                // Pool health chip
                HStack(spacing: 4) {
                    Image(systemName: payload.poolsOK
                          ? "externaldrive.fill.badge.checkmark"
                          : "externaldrive.fill.badge.exclamationmark")
                        .foregroundStyle(payload.poolsOK ? Color.green : Color.orange)
                        .font(.caption2)
                    Text(payload.poolsOK ? "Pools OK" : "Pool Issue")
                        .font(.caption2)
                        .foregroundStyle(payload.poolsOK ? Color.secondary : Color.orange)
                }

                // CPU temperature (shown when reporting data is available)
                if let t = payload.tempC, let shown = payload.temperature {
                    HStack(spacing: 3) {
                        Image(systemName: "thermometer.medium")
                            .font(.caption2)
                            .foregroundStyle(t > 80 ? Color.red : t > 60 ? Color.orange : Color.secondary)
                        Text(shown)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(t > 80 ? Color.red : t > 60 ? Color.orange : Color.secondary)
                    }
                }

                // Active alerts count
                if payload.alertCount > 0 {
                    Label(
                        "\(payload.alertCount) alert\(payload.alertCount == 1 ? "" : "s")",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Page 2: Pool list

private struct WatchPoolsPage: View {
    let pools: [WatchPool]

    var body: some View {
        if pools.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "externaldrive")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text("No Pools")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            List(pools, id: \.name) { pool in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: pool.statusOK
                              ? "checkmark.circle.fill"
                              : "exclamationmark.triangle.fill")
                            .foregroundStyle(pool.statusOK ? Color.green : Color.orange)
                            .font(.caption)
                        Text(pool.name)
                            .font(.caption.bold())
                            .lineLimit(1)
                    }
                    // Capacity bar — scaleEffect avoids GeometryReader on Watch
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.secondary.opacity(0.25))
                        RoundedRectangle(cornerRadius: 2)
                            .fill(pool.usedPercent > 90 ? Color.red
                                : pool.usedPercent > 75 ? Color.orange : Color.blue)
                            .scaleEffect(
                                x: CGFloat(max(0, min(1, pool.usedPercent / 100))),
                                anchor: .leading
                            )
                    }
                    .frame(height: 4)
                    Text(String(format: "%.0f%% used", pool.usedPercent))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
        }
    }
}

// MARK: - Circular progress ring (Watch-sized, 68×68 pt)

private struct WatchRing: View {
    let value: Double   // 0–1
    let label: String
    let color: Color

    var body: some View {
        let clamped = max(0, min(1, value))
        ZStack {
            Circle()
                .stroke(color.opacity(0.2), lineWidth: 7)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // 0.3 s matches the feel of iOS CircularProgressRing at 0.2 s —
                // slightly longer on Watch feels more deliberate on a small screen.
                .animation(.easeInOut(duration: 0.3), value: clamped)
            VStack(spacing: 1) {
                Text("\(Int(clamped * 100))%")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(color)
                Text(label)
                    .font(.system(size: 8))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 68, height: 68)
    }
}
