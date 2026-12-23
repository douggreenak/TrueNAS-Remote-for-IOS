import SwiftUI

private struct LoadFailureList: View {
    let items: [LoadFailures.Item]

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items.prefix(3)) { item in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Could not load \(item.section)").font(.caption.weight(.semibold))
                            Text(item.message).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                if items.count > 3 {
                    Text("and \(items.count - 3) more").font(.caption2).foregroundStyle(.secondary)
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

/// Only the page on screen shows the alert, so pages that share a message can each have one.
private struct ErrorAlert: ViewModifier {
    @Binding var message: String?
    @State private var isOnScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear { isOnScreen = true }
            .onDisappear { isOnScreen = false }
            .alert("Error", isPresented: Binding(get: { isOnScreen && message != nil },
                                                 set: { if !$0 && isOnScreen { message = nil } })) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
    }
}

extension View {
    /// Needed on every page that starts an action, not just the first of a section.
    func errorAlert(_ message: Binding<String?>) -> some View {
        modifier(ErrorAlert(message: message))
    }

    /// Says what could not be loaded. Lists named in `shownInPlace` say so themselves
    /// until they have loaded once, so they are only repeated here after that.
    func loadFailures(_ failures: LoadFailures, shownInPlace: Set<String> = []) -> some View {
        let items = failures.items.filter {
            !shownInPlace.contains($0.section) || failures.loaded.contains($0.section)
        }
        return safeAreaInset(edge: .bottom, spacing: 0) { LoadFailureList(items: items) }
    }

    func notices() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { NoticeBar() }
    }
}
