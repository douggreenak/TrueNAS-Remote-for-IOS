import SwiftUI

/// Chooses which cards the dashboard shows, and in what order.
struct DashboardCardsEditor: View {
    @Environment(SettingsViewModel.self) private var settings

    var body: some View {
        List {
            Section {
                ForEach(settings.dashboardCards) { card in
                    Toggle(isOn: Binding(
                        get: { !settings.hiddenCards.contains(card) },
                        set: { shown in
                            if shown { settings.hiddenCards.remove(card) } else { settings.hiddenCards.insert(card) }
                        })) {
                        Label(card.title, systemImage: card.icon)
                    }
                }
                .onMove { settings.dashboardCards.move(fromOffsets: $0, toOffset: $1) }
            } footer: {
                Text("Drag to reorder. The health summary always comes first.")
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Dashboard Cards")
        .toolbarTitleDisplayMode(.inline)
    }
}
