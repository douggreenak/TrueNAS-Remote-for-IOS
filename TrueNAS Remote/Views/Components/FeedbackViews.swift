import SwiftUI

private struct LoadFailureList: View {
    let failures: LoadFailures

    var body: some View {
        if !failures.items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(failures.items.prefix(3)) { item in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Could not load \(item.section)").font(.caption.weight(.semibold))
                            Text(item.message).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                if failures.items.count > 3 {
                    Text("and \(failures.items.count - 3) more").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }
}

private struct NoticeBar: View {
    var body: some View {
        if let message = Notices.shared.message {
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.subheadline)
                .symbolRenderingMode(.multicolor)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 6)
        }
    }
}

extension View {
    func loadFailures(_ failures: LoadFailures) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { LoadFailureList(failures: failures) }
    }

    func notices() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { NoticeBar() }
    }
}
