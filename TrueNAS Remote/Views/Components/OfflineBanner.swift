import SwiftUI

private struct OfflineBanner: View {
    private let monitor = ConnectionMonitor.shared

    var body: some View {
        if let reason = monitor.offlineReason {
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Offline").font(.subheadline.weight(.semibold))
                    Text(reason).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                if monitor.isRetrying {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Retry") { Task { await monitor.retry() } }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }
}

extension View {
    func offlineBanner() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { OfflineBanner() }
    }
}
