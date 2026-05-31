import SwiftUI

// MARK: - Environment Key for Compact Mode (#20)

private struct CompactModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isCompactMode: Bool {
        get { self[CompactModeKey.self] }
        set { self[CompactModeKey.self] = newValue }
    }
}

// MARK: - Convenience modifier

extension View {
    /// Applies reduced list row insets when compact mode is active.
    func compactListRow(_ compact: Bool) -> some View {
        self.listRowInsets(compact
            ? EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)
            : EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        )
    }
}
