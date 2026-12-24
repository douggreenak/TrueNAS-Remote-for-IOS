import SwiftUI

/// What the widgets show. Kept apart from WidgetKit so that tests can draw it.
struct HealthWidgetView: View {
    enum Size { case small, medium, lockScreen }

    let snapshot: ServerSnapshot?
    let size: Size
    let now: Date

    var body: some View {
        if let snapshot {
            switch size {
            case .small:      small(snapshot)
            case .medium:     medium(snapshot)
            case .lockScreen: lockScreen(snapshot)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "server.rack").font(.title2).foregroundStyle(.secondary)
                Text("Open TrueNAS Remote to check your server").font(.caption).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func small(_ s: ServerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(s.server).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            Image(systemName: icon(s)).font(.title).foregroundStyle(color(s))
            Text(title(s)).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            age(s)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func medium(_ s: ServerSnapshot) -> some View {
        HStack(alignment: .top, spacing: 16) {
            small(s)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(s.pools.prefix(s.alerts.isEmpty ? 3 : 2), id: \.name) { pool in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(pool.name).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(pool.isHealthy ? "\(Int(pool.usedFraction * 100))%" : pool.status)
                                .foregroundStyle(pool.isHealthy || s.isStale(at: now) ? Color.secondary : .red)
                        }
                        .font(.caption)
                        Capsule().fill(.quaternary).frame(height: 5).overlay(alignment: .leading) {
                            GeometryReader { area in
                                Capsule().fill(s.isStale(at: now) ? .gray : pool.usedFraction >= 0.9 ? .orange : .blue)
                                    .frame(width: area.size.width * min(max(pool.usedFraction, 0), 1))
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if let alert = s.alerts.first {
                    // Hidden while the phone is locked, if its owner hides such details.
                    Label(alert, systemImage: "bell.fill").font(.caption2).lineLimit(2).foregroundStyle(.secondary).privacySensitive()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func lockScreen(_ s: ServerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(s.server, systemImage: icon(s)).font(.headline).lineLimit(1)
            Text(title(s)).font(.caption).lineLimit(1)
            age(s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func age(_ s: ServerSnapshot) -> some View {
        Text("\(s.date, style: .relative) ago").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
    }

    // An old "healthy" must not look like a current one.
    private func title(_ s: ServerSnapshot) -> String { s.isStale(at: now) ? "Not checked lately" : s.title }
    private func icon(_ s: ServerSnapshot) -> String {
        if s.isStale(at: now) { return "questionmark.circle.fill" }
        return switch s.level {
        case .healthy:  "checkmark.seal.fill"
        case .warning:  "exclamationmark.triangle.fill"
        case .critical: "xmark.octagon.fill"
        }
    }
    private func color(_ s: ServerSnapshot) -> Color {
        if s.isStale(at: now) { return .secondary }
        return switch s.level { case .healthy: .green; case .warning: .orange; case .critical: .red }
    }
}
