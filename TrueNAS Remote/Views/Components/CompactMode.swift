import SwiftUI

// MARK: - Environment Key for Compact Mode (#20)

private struct CompactModeKey: EnvironmentKey {
    static let defaultValue = false
}

private struct TemperatureUnitKey: EnvironmentKey {
    static let defaultValue = SettingsViewModel.TemperatureUnit.celsius
}

extension EnvironmentValues {
    var isCompactMode: Bool {
        get { self[CompactModeKey.self] }
        set { self[CompactModeKey.self] = newValue }
    }

    /// The unit chosen in App Settings. The server always reports Celsius.
    var temperatureUnit: SettingsViewModel.TemperatureUnit {
        get { self[TemperatureUnitKey.self] }
        set { self[TemperatureUnitKey.self] = newValue }
    }
}

// MARK: - Convenience modifier

extension View {
    func compactListRow(_ compact: Bool) -> some View {
        self.listRowInsets(compact
            ? EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
            : EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
        )
    }
}
