import SwiftUI

/// Something that cannot be undone, or that interrupts people, awaiting a yes.
struct PendingAction: Identifiable {
    let id = UUID()
    let title: String
    /// What the action applies to. When `requiresName` it must be typed to continue.
    let target: String
    var requiresName = false
    /// What will happen, one line each.
    let effects: [String]
    let button: String
    let perform: () -> Void

    func isConfirmed(by typed: String) -> Bool {
        !requiresName || typed.trimmingCharacters(in: .whitespaces) == target
    }
}

private struct ConfirmationSheet: View {
    let action: PendingAction
    let confirmed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Affects") {
                    Text(action.target).font(.body.monospaced()).textSelection(.enabled)
                }
                Section("What happens") {
                    ForEach(action.effects, id: \.self) { Text($0) }
                }
                if action.requiresName {
                    Section {
                        TextField(action.target, text: $typed)
                            .font(.body.monospaced())
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .accessibilityIdentifier("confirmName")
                    } header: {
                        Text("Type the name to continue")
                    } footer: {
                        Text("This cannot be undone.")
                    }
                }
                Section {
                    Button(action.button, role: .destructive) {
                        confirmed()
                        dismiss()
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(!action.isConfirmed(by: typed))
                }
            }
            .navigationTitle(action.title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        // Every consequence must be in view, with the button that accepts them.
        .presentationDetents(action.requiresName || action.effects.count > 2 ? [.large] : [.medium, .large])
    }
}

private struct Confirmation: ViewModifier {
    @Binding var action: PendingAction?
    @State private var confirmed: PendingAction?

    func body(content: Content) -> some View {
        // Runs once the sheet is gone: an error alert raised while it closes is never shown.
        content.sheet(item: $action) {
            confirmed?.perform()
            confirmed = nil
        } content: { action in
            ConfirmationSheet(action: action) { confirmed = action }
        }
    }
}

extension View {
    func confirmation(_ action: Binding<PendingAction?>) -> some View {
        modifier(Confirmation(action: action))
    }
}

/// A list row for something that cannot be undone. A plain destructive button in a list
/// keeps a blue icon beside its red title.
struct DestructiveRow: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    init(_ title: String, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(role: .destructive, action: action) {
            Label { Text(title) } icon: { Image(systemName: systemImage).foregroundStyle(DestructiveIcon()) }
        }
    }
}

/// Red, except on a disabled row.
private struct DestructiveIcon: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        environment.isEnabled ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary)
    }
}
