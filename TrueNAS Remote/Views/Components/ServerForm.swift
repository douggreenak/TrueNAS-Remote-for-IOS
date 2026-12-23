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
                    Button("Cancel") { dismiss() }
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
        }
        .presentationDetents(isLong ? [.large] : [.medium, .large])
    }

    private func send() async {
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await submit()
            dismiss()
        } catch {
            errors = FormErrors(error, shownFields: shownFields)
        }
    }
}

extension View {
    /// For a password that belongs to another system. Without this, iOS offers to save it as the
    /// password for this app, in a sheet that covers the page.
    func notSavedByiOS() -> some View { textContentType(.oneTimeCode) }
}
