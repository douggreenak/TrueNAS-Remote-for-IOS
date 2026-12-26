import SwiftUI

/// What the server said about the values in a form.
struct FormErrors: Equatable {
    var fields: [FieldError] = []
    /// Problems that belong to no field the form shows.
    var general: [String] = []

    init() {}

    init(_ error: any Error, shownFields: Set<String>) {
        guard case NetworkError.invalid(let all) = error else {
            general = [error.localizedDescription]
            return
        }
        fields = all.filter { shownFields.contains($0.field) }
        general = all.filter { !shownFields.contains($0.field) }.map { "\($0.field): \($0.message)" }
    }

    func messages(for field: String) -> [String] {
        fields.filter { $0.field == field }.map(\.message)
    }
}

/// One input, with any complaint about it underneath.
struct ValidatedField<Content: View>: View {
    let key: String
    let errors: FormErrors
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            content
            FieldErrorTexts(key: key, errors: errors)
        }
    }
}

/// The complaints about one input. On its own for inputs of several rows, which a
/// `ValidatedField` would squeeze into one.
struct FieldErrorTexts: View {
    let key: String
    let errors: FormErrors

    var body: some View {
        ForEach(errors.messages(for: key), id: \.self) { message in
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .accessibilityIdentifier("error.\(key)")
        }
    }
}

/// A sheet for creating or editing something on the server. It stays open until the
/// server accepts the values.
struct ServerForm<Fields: View>: View {
    let title: String
    let submitLabel: String
    /// Names of the server's attributes that have a `ValidatedField`.
    let shownFields: Set<String>
    var canSubmit = true
    /// Opens at full height, for forms with more than a few fields.
    var isLong = false
    let submit: () async throws -> Void
    @ViewBuilder let fields: (FormErrors) -> Fields

    @Environment(\.dismiss) private var dismiss
    @State private var errors = FormErrors()
    @State private var isSubmitting = false
    @State private var isClosing = false

    var body: some View {
        NavigationStack {
            Form {
                fields(errors)
                if !errors.general.isEmpty {
                    Section {
                        ForEach(errors.general, id: \.self) { Text($0).foregroundStyle(.red) }
                    }
                }
            }
            .tightTop()
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { Task { await close() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSubmitting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(submitLabel) { Task { await send() } }.disabled(!canSubmit)
                    }
                }
            }
            .interactiveDismissDisabled(isSubmitting)
            .loadFailures(FormLoads.shared.failures)
        }
        .onDisappear { FormLoads.shared.clear() }
        .environment(\.formIsClosing, isClosing)
        .presentationDetents(isLong ? [.large] : [.medium, .large])
    }

    private func close() async {
        isClosing = true
        try? await Task.sleep(for: .milliseconds(50))   // for `SecretField` to empty itself
        dismiss()
    }

    private func send() async {
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await submit()
            await close()
        } catch {
            errors = FormErrors(error, shownFields: shownFields)
        }
    }
}

/// For a password that belongs to another system.
///
/// iOS offers to save what a password field holds when the field goes away, as the password for
/// this app and in a sheet that covers the page. So the field empties itself just before its form
/// closes. The value the form sends is not affected.
struct SecretField: View {
    let prompt: String
    @Binding var text: String
    @Environment(\.formIsClosing) private var isClosing

    init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }

    var body: some View {
        SecureField(prompt, text: isClosing ? .constant("") : $text).textContentType(.oneTimeCode)
    }
}

extension EnvironmentValues {
    @Entry var formIsClosing = false
}

/// A menu that is a row of a list. A plain `Menu` answers only to taps on its words.
struct RowMenu<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    init(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        Menu { content } label: {
            Label(title, systemImage: systemImage).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
    }
}
