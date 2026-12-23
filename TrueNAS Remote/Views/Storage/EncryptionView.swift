import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// How a dataset is encrypted, with everything that can be done about it.
struct EncryptionView: View {
    let id: String
    @Environment(StorageViewModel.self) private var vm
    @State private var pending: PendingAction?
    @State private var form: SecretForm.Mode?
    @State private var exported: ExportedKey?

    private struct ExportedKey: Identifiable { let id = UUID(); let text: String }

    var body: some View {
        List {
            if let dataset = vm.dataset(id: id) {
                status(dataset)
                if dataset.encryption.isEncrypted { actions(dataset) }
            } else {
                ContentUnavailableView("Dataset Not Found", systemImage: "folder.badge.questionmark")
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle("Encryption")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("pool.dataset.unlock")
        .refreshable { await vm.refreshDatasets(force: true) }
        .confirmation($pending)
        .sheet(item: $form) { mode in
            if let dataset = vm.dataset(id: id) { SecretForm(mode: mode, dataset: dataset, vm: vm) }
        }
        .sheet(item: $exported) { KeySheet(dataset: id, key: $0.text) }
        .errorAlert(Bindable(vm).errorMessage)
    }

    private func status(_ dataset: Dataset) -> some View {
        Section {
            LabeledContent("Dataset", value: dataset.id)
            LabeledContent("Status") {
                InlineLabel(dataset.encryption.isEncrypted ? (dataset.encryption.isLocked ? "Locked" : "Unlocked") : "Not encrypted",
                      systemImage: dataset.encryption.icon)
                    .foregroundStyle(dataset.encryption.color)
            }
            if dataset.encryption.isEncrypted {
                LabeledContent("Opened with", value: dataset.usesPassphrase ? "Passphrase" : "Key")
                if let root = dataset.encryptionRoot, root != dataset.id {
                    LabeledContent("Uses the key of", value: root)
                }
            }
        } footer: {
            if !dataset.encryption.isEncrypted {
                Text("Encryption can only be chosen when a dataset is created.")
            } else if !dataset.isEncryptionRoot {
                Text("It is locked and unlocked together with \(dataset.encryptionRoot ?? "the dataset above it").")
            } else if !dataset.usesPassphrase {
                Text("The server stores the key and unlocks this dataset when it starts. Only datasets with a passphrase can be locked.")
            }
        }
    }

    @ViewBuilder private func actions(_ dataset: Dataset) -> some View {
        Section {
            if dataset.encryption.isLocked {
                if dataset.isEncryptionRoot {
                    Button("Unlock", systemImage: "lock.open") { form = .unlock }.requires("pool.dataset.unlock")
                }
            } else {
                if dataset.isEncryptionRoot && dataset.usesPassphrase {
                    Button("Lock", systemImage: "lock", role: .destructive) { Task { await prepareLock(dataset) } }
                        .requires("pool.dataset.lock")
                }
                Button(dataset.isEncryptionRoot ? "Change Key or Passphrase" : "Give It Its Own Key",
                       systemImage: "key") { form = .change }
                    .requires("pool.dataset.change_key")
                if dataset.isEncryptionRoot && !dataset.usesPassphrase {
                    Button("Show Key", systemImage: "square.and.arrow.up") { Task { await export(dataset) } }
                        .requires("pool.dataset.export_key")
                }
                if dataset.isEncryptionRoot, let parent = vm.dataset(id: parentID), parent.encryption.isEncrypted {
                    Button("Use the Key of \(parent.encryptionRoot ?? parent.id)", systemImage: "arrow.up.circle") {
                        pending = inherit(dataset, from: parent)
                    }
                    .requires("pool.dataset.inherit_parent_encryption_properties")
                }
            }
        }
        .disabled(vm.isActing)
    }

    private var parentID: String { id.split(separator: "/").dropLast().joined(separator: "/") }

    private func prepareLock(_ dataset: Dataset) async {
        let effects = await vm.lockEffects(of: dataset)
        pending = PendingAction(title: "Lock Dataset", target: dataset.id, effects: effects, button: "Lock") {
            Task { await vm.lock(dataset) }
        }
    }

    private func inherit(_ dataset: Dataset, from parent: Dataset) -> PendingAction {
        PendingAction(title: "Use Another Key", target: dataset.id,
                      effects: ["Its own \(dataset.usesPassphrase ? "passphrase" : "key") stops working.",
                                "From then on it opens with \(parent.encryptionRoot ?? parent.id)."],
                      button: "Use That Key") { Task { await vm.inheritEncryption(dataset) } }
    }

    private func export(_ dataset: Dataset) async {
        vm.isActing = true
        defer { vm.isActing = false }
        do { exported = ExportedKey(text: try await vm.exportKey(of: dataset)) }
        catch { vm.errorMessage = error.localizedDescription }
    }
}

/// Asks for a passphrase or key, to unlock with or to change to.
private struct SecretForm: View {
    enum Mode: String, Identifiable { case unlock, change; var id: String { rawValue } }
    enum Kind { case passphrase, generated, key }

    let mode: Mode
    let dataset: Dataset
    let vm: StorageViewModel
    @State private var kind = Kind.passphrase
    @State private var secret = ""
    @State private var repeated = ""
    @State private var recursive = true
    @State private var force = false

    private var usesPassphrase: Bool { mode == .unlock ? dataset.usesPassphrase : kind == .passphrase }
    private var key: String { secret.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSubmit: Bool {
        if mode == .unlock { return usesPassphrase ? !secret.isEmpty : key.isEmpty || DatasetSecret.isKey(key) }
        return switch kind {
        case .passphrase: secret.count >= 8 && secret == repeated
        case .generated:  true
        case .key:        DatasetSecret.isKey(key)
        }
    }

    var body: some View {
        ServerForm(title: mode == .unlock ? "Unlock Dataset" : "Change Encryption",
                   submitLabel: mode == .unlock ? "Unlock" : "Change", shownFields: [], canSubmit: canSubmit, isLong: true) {
            switch mode {
            case .unlock:
                try await vm.unlock(dataset, with: usesPassphrase ? .passphrase(secret) : key.isEmpty ? nil : .key(key),
                                    recursive: recursive, force: force)
            case .change:
                try await vm.changeKey(of: dataset, to: kind == .passphrase ? .passphrase(secret) : kind == .key ? .key(key) : .generated)
            }
        } fields: { _ in
            Section { LabeledContent("Dataset", value: dataset.id) }
            if mode == .unlock { unlockFields } else { changeFields }
        }
    }

    @ViewBuilder private var unlockFields: some View {
        Section {
            SecureField(usesPassphrase ? "Passphrase" : "Key", text: $secret)
                .textContentType(.password)
                .accessibilityIdentifier("secret")
        } footer: {
            if !usesPassphrase { Text("64 hexadecimal digits. Leave it empty to use the key stored on the server.") }
        }
        Section {
            Toggle("Also unlock datasets inside it", isOn: $recursive)
            Toggle("Move files that are in the way", isOn: $force)
        } footer: {
            Text("If files were written to this dataset\u{2019}s folder while it was locked, unlocking fails unless they are moved. They are kept in a renamed folder beside it.")
        }
    }

    @ViewBuilder private var changeFields: some View {
        Section {
            Picker("Open with", selection: $kind) {
                Text("Passphrase").tag(Kind.passphrase)
                Text("New key made by the server").tag(Kind.generated)
                Text("My own key").tag(Kind.key)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: { Text("Open with") }
        if kind != .generated {
            Section {
                SecureField(kind == .passphrase ? "New passphrase" : "New key", text: $secret)
                    .textContentType(kind == .passphrase ? .newPassword : .password)
                    .accessibilityIdentifier("secret")
                if kind == .passphrase {
                    SecureField("Repeat it", text: $repeated)
                        .textContentType(.newPassword)
                        .accessibilityIdentifier("secretAgain")
                }
            } footer: {
                if kind == .key { Text("64 hexadecimal digits.") }
                else if !repeated.isEmpty && secret != repeated { Text("The two are different.").foregroundStyle(.red) }
                else { Text("At least 8 characters.") }
            }
        }
        Section {
            Label(kind == .passphrase
                  ? "Nobody can recover a lost passphrase. Without it, the data is gone. The dataset stays locked after a restart until you enter it."
                  : "The server stores the key. Save a copy with Show Key: without it, the disks cannot be read in another system.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .symbolRenderingMode(.multicolor)
        }
    }
}

private struct KeySheet: View {
    let dataset: String
    let key: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(key).font(.body.monospaced()).textSelection(.enabled).privacySensitive()
                        .accessibilityIdentifier("exportedKey")
                    Button("Copy", systemImage: "doc.on.doc") {
                        // Stays on this device and is forgotten after two minutes.
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: key]],
                                                      options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)])
                        Haptics.success()
                    }
                } header: { Text(dataset) } footer: {
                    Text("Anyone with this key can read the dataset. Keep it in a password manager. A copied key is cleared after two minutes.")
                }
            }
            .navigationTitle("Encryption Key")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
