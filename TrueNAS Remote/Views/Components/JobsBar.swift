import SwiftUI

/// Progress of running jobs, shown above the tab bar on every screen.
private struct JobsBar: View {
    @State private var abortError: String?
    private let center = JobCenter.shared

    var body: some View {
        VStack(spacing: 8) {
            ForEach(center.jobs) { job in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(job.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Spacer()
                            if let percent = job.percent {
                                Text("\(Int(percent))%").font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(value: job.percent.map { min(max($0, 0), 100) }, total: 100)
                            .progressViewStyle(.linear)
                        if let detail = job.detail, !detail.isEmpty {
                            Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if job.abortable {
                        Button("Abort", systemImage: "xmark.circle.fill", role: .destructive) {
                            Task {
                                do { try await center.abort(job) }
                                catch { abortError = error.localizedDescription }
                            }
                        }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityIdentifier("job")
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, center.jobs.isEmpty ? 0 : 6)
        .alert("Could Not Abort", isPresented: .constant(abortError != nil)) {
            Button("OK") { abortError = nil }
        } message: { Text(abortError ?? "") }
    }
}

extension View {
    func jobsBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { JobsBar() }
    }
}
