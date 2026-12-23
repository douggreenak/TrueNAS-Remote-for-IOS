import SwiftUI

/// Something the server tells only once, such as a new key.
struct IssuedSecrets: Identifiable {
    let id = UUID()
    let title: String
    let items: [(label: String, value: String)]
}

/// Shows new secrets. It does not close by swiping, because they cannot be shown again.
struct IssuedSecretsView: View {
    let secrets: IssuedSecrets
    @Environment(\.dismiss) private var dismiss
    @State private var copied: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Copy this now. It cannot be shown again.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                ForEach(secrets.items, id: \.label) { item in
                    Section(item.label) {
                        Text(item.value).font(.callout.monospaced()).textSelection(.enabled).privacySensitive()
                            .accessibilityIdentifier("issuedSecret")
                        Button(copied == item.label ? "Copied" : "Copy", systemImage: copied == item.label ? "checkmark" : "doc.on.doc") {
                            // Other devices and later apps should not get at it.
                            UIPasteboard.general.setItems([["public.utf8-plain-text": item.value]],
                                                          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                            copied = item.label
                        }
                    }
                }
            }
            .tightTop()
            .navigationTitle(secrets.title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .interactiveDismissDisabled()
    }
}
