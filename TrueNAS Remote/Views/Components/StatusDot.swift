import SwiftUI

// MARK: - Page loading overlay
/// Drops an opaque full-screen spinner over any view while isLoading is true.
/// Use `.pageLoading(vm.isLoading && vm.data.isEmpty)` so pull-to-refresh
/// (when data already exists) doesn't cover existing content.
struct PageLoadingModifier: ViewModifier {
    let isLoading: Bool
    func body(content: Content) -> some View {
        content.overlay {
            if isLoading {
                ZStack {
                    Rectangle().fill(.background).ignoresSafeArea()
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.large)
                        .tint(.secondary)
                }
                .transition(.opacity.animation(.easeInOut(duration: 0.2)))
            }
        }
    }
}

extension View {
    func pageLoading(_ isLoading: Bool) -> some View {
        modifier(PageLoadingModifier(isLoading: isLoading))
    }
}

// MARK: - Status dot
struct StatusDot: View {
    let color: Color
    var size: CGFloat = 10
    var glow: Bool = true

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: glow ? color.opacity(0.6) : .clear, radius: 3)
    }
}

struct HealthBadge: View {
    let status: PoolStatus
    var body: some View {
        InlineLabel(status.label, systemImage: status.icon)
            .font(.caption.bold())
            .foregroundStyle(status.color)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(status.color.opacity(0.14), in: Capsule())
    }
}

struct RunStatusBadge: View {
    let status: TaskRunStatus
    var body: some View {
        if status != .unknown {
            InlineLabel(status.label, systemImage: status.icon)
                .font(.caption.bold())
                .foregroundStyle(status.color)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(status.color.opacity(0.12), in: Capsule())
        }
    }
}

struct MetricCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.callout.weight(.semibold))
            content
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct CapacityBar: View {
    let fraction: Double
    var height: CGFloat = 10

    private var color: Color {
        if fraction >= 0.90 { return .red }
        if fraction >= 0.75 { return .orange }
        return .blue
    }

    var body: some View {
        // scaleEffect is a GPU affine transform — no GeometryReader needed,
        // no extra layout pass, no measurement of the parent on every scroll frame.
        // The fill Rectangle is scaled from the leading edge by `fraction`,
        // then the whole stack is clipped to a Capsule shape.
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(Color.secondary.opacity(0.2))
            Rectangle()
                .fill(color)
                .scaleEffect(x: CGFloat(max(0, min(1, fraction))), anchor: .leading)
                .animation(.easeInOut(duration: 0.5), value: fraction)
        }
        .frame(height: height)
        .clipShape(Capsule())
    }
}
