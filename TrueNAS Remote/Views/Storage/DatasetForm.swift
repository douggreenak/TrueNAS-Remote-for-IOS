import SwiftUI

/// The values of a dataset or zvol that can be edited. "INHERIT" takes the parent's.
struct DatasetDraft {
    var name = ""
    var isVolume = false
    var shareType = "GENERIC"
    var comments = ""
    var compression = "INHERIT"
    var sync = "INHERIT"
    var deduplication = "INHERIT"
    var readonly = "INHERIT"
    var atime = "INHERIT"
    var exec = "INHERIT"
    var snapdir = "INHERIT"
    var checksum = "INHERIT"
    var recordsize = "INHERIT"
    var quota: Int64?
    var refquota: Int64?
    var reservation: Int64?
    var refreservation: Int64?
    var volsize: Int64?
    var sparse = true
    /// Only used when creating. `nil` does what the dataset above does.
    var secret: DatasetSecret?

    init() {}

    init(_ dataset: Dataset) {
        func setting(_ key: String) -> String {
            guard let option = dataset.options[key], option.isLocal, let value = option.value else { return "INHERIT" }
            return value.uppercased()
        }
        func size(_ key: String) -> Int64? { dataset.options[key]?.number.flatMap { $0 > 0 ? $0 : nil } }
        name = dataset.id
        isVolume = dataset.type == .volume
        comments = dataset.comments
        compression = setting("compression")
        sync = setting("sync")
        deduplication = setting("deduplication")
        readonly = setting("readonly")
        atime = setting("atime")
        exec = setting("exec")
        snapdir = setting("snapdir")
        checksum = setting("checksum")
        recordsize = setting("recordsize")
        quota = size("quota")
        refquota = size("refquota")
        reservation = size("reservation")
        refreservation = size("refreservation")
        volsize = size("volsize")
    }

    /// What `pool.dataset.create` takes.
    func creation(parent: String) -> [String: Any] {
        var data = changes(from: DatasetDraft())
        data["name"] = "\(parent)/\(name.trimmingCharacters(in: .whitespaces))"
        data["type"] = isVolume ? "VOLUME" : "FILESYSTEM"
        if let secret {
            data["inherit_encryption"] = false
            data["encryption"] = true
            data["encryption_options"] = secret.parameters
        }
        if isVolume { data["sparse"] = sparse } else { data["share_type"] = shareType }
        return data
    }

    /// What `pool.dataset.update` takes: only the values that differ from `old`.
    func changes(from old: DatasetDraft) -> [String: Any] {
        var data: [String: Any] = [:]
        func set(_ key: String, _ path: KeyPath<DatasetDraft, String>) {
            if self[keyPath: path] != old[keyPath: path] { data[key] = self[keyPath: path] }
        }
        // Zero removes a limit.
        func set(_ key: String, _ path: KeyPath<DatasetDraft, Int64?>) {
            if self[keyPath: path] != old[keyPath: path] { data[key] = self[keyPath: path] ?? 0 }
        }
        set("comments", \.comments)
        set("compression", \.compression)
        set("sync", \.sync)
        set("deduplication", \.deduplication)
        set("readonly", \.readonly)
        set("checksum", \.checksum)
        set("reservation", \.reservation)
        set("refreservation", \.refreservation)
        if isVolume {
            set("volsize", \.volsize)
        } else {
            set("atime", \.atime)
            set("exec", \.exec)
            set("snapdir", \.snapdir)
            set("recordsize", \.recordsize)
            set("quota", \.quota)
            set("refquota", \.refquota)
        }
        return data
    }
}

/// Creates a dataset or zvol inside `parent`, or edits an existing one.
struct DatasetForm: View {
    enum Mode { case create(parent: Dataset), edit(Dataset) }

    private enum Encryption { case inherited, generated, passphrase }

    let mode: Mode
    let vm: StorageViewModel
    @State private var draft: DatasetDraft
    @State private var showsAdvanced = false
    @State private var encryption = Encryption.inherited
    @State private var passphrase = ""
    @State private var repeated = ""
    private let original: DatasetDraft

    init(mode: Mode, vm: StorageViewModel) {
        self.mode = mode
        self.vm = vm
        let draft = switch mode {
        case .create: DatasetDraft()
        case .edit(let dataset): DatasetDraft(dataset)
        }
        original = draft
        _draft = State(initialValue: draft)
    }

    private var isCreating: Bool { if case .create = mode { true } else { false } }

    private var shownFields: Set<String> {
        var fields: Set = ["name", "comments", "compression", "sync", "deduplication", "readonly", "checksum",
                           "reservation", "refreservation"]
        fields.formUnion(draft.isVolume ? ["volsize", "sparse"]
                         : ["share_type", "atime", "exec", "snapdir", "recordsize", "quota", "refquota"])
        return fields
    }

    private var canSubmit: Bool {
        isCreating ? !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && (!draft.isVolume || (draft.volsize ?? 0) > 0)
                        && (encryption != .passphrase || passphrase.count >= 8 && passphrase == repeated)
                   : !draft.changes(from: original).isEmpty
    }

    var body: some View {
        ServerForm(title: isCreating ? "New Dataset" : "Edit \(draft.isVolume ? "Zvol" : "Dataset")",
                   submitLabel: isCreating ? "Create" : "Save",
                   shownFields: shownFields, canSubmit: canSubmit, isLong: true) {
            switch mode {
            case .create(let parent):
                var new = draft
                new.secret = switch encryption {
                case .inherited:  nil
                case .generated:  .generated
                case .passphrase: .passphrase(passphrase)
                }
                try await vm.createDataset(new.creation(parent: parent.id))
            case .edit(let dataset):  try await vm.updateDataset(dataset.id, draft.changes(from: original))
            }
        } fields: { errors in
            basics(errors)
            space(errors)
            if case .create(let parent) = mode { encryptionChoice(parent) }
            Section {
                Toggle("Advanced options", isOn: $showsAdvanced.animation())
                // A problem with a hidden field must not stay hidden.
                if showsAdvanced || !errors.fields.isEmpty { advanced(errors) }
            } footer: {
                if showsAdvanced { Text("Deduplication needs a lot of memory and cannot be undone for data already written.") }
            }
        }
    }

    @ViewBuilder private func basics(_ errors: FormErrors) -> some View {
        Section {
            switch mode {
            case .create(let parent):
                LabeledContent("Inside", value: parent.id)
                ValidatedField(key: "name", errors: errors) {
                    TextField("Name", text: $draft.name)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("datasetName")
                }
                Picker("Type", selection: $draft.isVolume) {
                    Text("Filesystem").tag(false)
                    Text("Zvol").tag(true)
                }
                if !draft.isVolume {
                    ValidatedField(key: "share_type", errors: errors) {
                        Picker("Used for", selection: $draft.shareType) {
                            Text("General").tag("GENERIC")
                            Text("SMB").tag("SMB")
                            Text("NFS").tag("NFS")
                            Text("SMB and NFS").tag("MULTIPROTOCOL")
                            Text("Apps").tag("APPS")
                        }
                    }
                }
            case .edit(let dataset):
                LabeledContent("Path", value: dataset.id)
            }
            ValidatedField(key: "comments", errors: errors) { TextField("Comments", text: $draft.comments) }
        }
    }

    private func encryptionChoice(_ parent: Dataset) -> some View {
        Section {
            Picker("Encryption", selection: $encryption) {
                Text(parent.encryption.isEncrypted ? "Same as \(parent.name)" : "None").tag(Encryption.inherited)
                Text("Key kept by the server").tag(Encryption.generated)
                Text("Passphrase").tag(Encryption.passphrase)
            }
            if encryption == .passphrase {
                SecureField("Passphrase", text: $passphrase).textContentType(.newPassword)
                SecureField("Repeat it", text: $repeated).textContentType(.newPassword)
            }
        } footer: {
            switch encryption {
            case .inherited:  Text("This cannot be turned on later.")
            case .generated:  Text("Save a copy of the key once the dataset exists, from its Encryption page.")
            case .passphrase: Text("At least 8 characters. Nobody can recover a lost passphrase, and the dataset stays locked after a restart until you enter it.")
            }
        }
    }

    @ViewBuilder private func space(_ errors: FormErrors) -> some View {
        if draft.isVolume {
            Section {
                ValidatedField(key: "volsize", errors: errors) { SizeField("Size", bytes: $draft.volsize) }
                if isCreating {
                    ValidatedField(key: "sparse", errors: errors) { Toggle("Allocate as needed", isOn: $draft.sparse) }
                }
            } footer: { Text(isCreating ? "" : "A zvol can grow but not shrink.") }
        } else {
            Section {
                ValidatedField(key: "quota", errors: errors) { SizeField("Quota", bytes: $draft.quota) }
                ValidatedField(key: "refquota", errors: errors) { SizeField("Quota for own data", bytes: $draft.refquota) }
            } header: { Text("Limits") } footer: { Text("Own data leaves out snapshots and datasets inside it. Leave empty for no limit. The smallest quota is 1 GiB.") }
        }
    }

    @ViewBuilder private func advanced(_ errors: FormErrors) -> some View {
        choice("Compression", "compression", $draft.compression, ["OFF", "LZ4", "ZSTD", "ZSTD-FAST", "GZIP", "ZLE"], errors)
        choice("Sync writes", "sync", $draft.sync, ["STANDARD", "ALWAYS", "DISABLED"], errors)
        choice("Read-only", "readonly", $draft.readonly, ["ON", "OFF"], errors)
        if !draft.isVolume {
            choice("Record access time", "atime", $draft.atime, ["ON", "OFF"], errors)
            choice("Allow running files", "exec", $draft.exec, ["ON", "OFF"], errors)
            choice("Snapshot folder", "snapdir", $draft.snapdir, ["VISIBLE", "HIDDEN", "DISABLED"], errors)
            choice("Record size", "recordsize", $draft.recordsize,
                   ["4K", "8K", "16K", "32K", "64K", "128K", "256K", "512K", "1M", "2M", "4M", "8M", "16M"], errors)
        }
        choice("Deduplication", "deduplication", $draft.deduplication, ["ON", "VERIFY", "OFF"], errors)
        choice("Checksum", "checksum", $draft.checksum, ["ON", "FLETCHER4", "SHA256", "SHA512", "BLAKE3"], errors)
        ValidatedField(key: "reservation", errors: errors) { SizeField("Reserved", bytes: $draft.reservation) }
        ValidatedField(key: "refreservation", errors: errors) {
            SizeField("Reserved for own data", bytes: $draft.refreservation)
        }
    }

    private func choice(_ title: String, _ key: String, _ value: Binding<String>, _ values: [String],
                        _ errors: FormErrors) -> some View {
        ValidatedField(key: key, errors: errors) {
            Picker(title, selection: value) {
                Text("Inherit").tag("INHERIT")
                // A value set elsewhere may not be one of the common ones.
                ForEach(values.contains(value.wrappedValue) || value.wrappedValue == "INHERIT"
                        ? values : [value.wrappedValue] + values, id: \.self) {
                    Text($0.count > 3 ? $0.capitalized : $0 == "OFF" ? "Off" : $0 == "ON" ? "On" : $0).tag($0)
                }
            }
        }
    }
}
