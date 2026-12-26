import SwiftUI

/// A list of short texts, such as addresses, one row each.
struct StringListSection: View {
    let title: String
    let prompt: String
    var footer = ""
    @Binding var items: [String]
    @State private var new = ""

    var body: some View {
        Section {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in Text(item).font(.body.monospaced()) }
                .onDelete { items.remove(atOffsets: $0) }
            HStack {
                TextField(prompt, text: $new)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(add)
                Button("Add", systemImage: "plus.circle.fill", action: add)
                    .labelStyle(.iconOnly)
                    .disabled(trimmed.isEmpty || items.contains(trimmed))
                    .accessibilityLabel("Add to \(title)")
            }
        } header: { Text(title) } footer: { if !footer.isEmpty { Text(footer) } }
    }

    private var trimmed: String { new.trimmingCharacters(in: .whitespaces) }
    private func add() {
        guard !trimmed.isEmpty, !items.contains(trimmed) else { return }
        items.append(trimmed)
        new = ""
    }
}

/// A path that can be typed or picked from the server's folders.
struct FolderField: View {
    let title: String
    @Binding var path: String
    /// Lets a file be chosen rather than a folder.
    var showsFiles = false
    @State private var isBrowsing = false

    var body: some View {
        HStack {
            TextField(title, text: $path)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("folder")
            Button("Browse", systemImage: "folder") { isBrowsing = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .sheet(isPresented: $isBrowsing) { FolderPicker(path: $path, showsFiles: showsFiles) }
    }
}

private struct FolderPicker: View {
    @Binding var path: String
    let showsFiles: Bool
    @State private var files: [String] = []
    @Environment(\.dismiss) private var dismiss
    @State private var here = "/mnt"
    @State private var folders: [String]?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if here != "/mnt" {
                    Button { here = (here as NSString).deletingLastPathComponent } label: { Label("Up", systemImage: "arrow.up") }
                }
                ForEach(folders ?? [], id: \.self) { name in
                    Button { here += "/" + name } label: {
                        HStack {
                            Label { Text(name).foregroundStyle(Color.primary) } icon: { Image(systemName: "folder") }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.secondary)
                        }
                    }
                }
                ForEach(files, id: \.self) { name in
                    Button { path = here + "/" + name; dismiss() } label: { Label { Text(name).foregroundStyle(Color.primary) } icon: { Image(systemName: "doc") } }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                else if folders == nil { ProgressView() }
                else if folders?.isEmpty == true, files.isEmpty { Text(showsFiles ? "Nothing inside" : "No folders inside").foregroundStyle(.secondary) }
            }
            .tightTop()
            .navigationTitle((here as NSString).lastPathComponent)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    // "/mnt" itself is not on a pool.
                    Button("Choose") { path = here; dismiss() }.disabled(here == "/mnt" || showsFiles)
                }
            }
            .task(id: here) {
                folders = nil
                problem = nil
                files = []
                do {
                    folders = try await TrueNASNetworkManager.shared.fetchFolders(in: here)
                    if showsFiles { files = try await TrueNASNetworkManager.shared.fetchFolders(in: here, type: "FILE") }
                }
                catch is CancellationError {}
                catch { problem = error.localizedDescription }
            }
        }
        .onAppear { if path.hasPrefix("/mnt/") { here = showsFiles ? (path as NSString).deletingLastPathComponent : path } }
    }
}

extension TrueNASNetworkManager {
    func fetchFolders(in path: String, type: String = "DIRECTORY") async throws -> [String] {
        struct Entry: Decodable { let name: String }
        let params = try JSONSerialization.data(withJSONObject: [path, [["type", "=", type]], ["order_by": ["name"]]] as [Any])
        return try await call(method: "filesystem.listdir", params: params, as: [Entry].self).map(\.name)
    }
}

/// The settings of a service: loads them, and sends back only what changed.
struct ConfigForm<Fields: View>: View {
    let title: String
    /// Such as "smb", for `smb.config` and `smb.update`.
    let service: String
    let shownFields: Set<String>
    /// Last changes to what is sent.
    var prepare: (Draft) -> Draft = { $0 }
    @ViewBuilder let fields: (Binding<Draft>, FormErrors) -> Fields
    @State private var draft = Draft()
    @State private var original: Draft?
    @State private var problem: String?

    var body: some View {
        ServerForm(title: title, submitLabel: "Save", shownFields: shownFields,
                   canSubmit: original.map { !draft.changes(from: $0).isEmpty } ?? false, isLong: true) {
            guard let original else { return }
            try await TrueNASNetworkManager.shared.updateConfig("\(service).update", prepare(draft.changes(from: original)))
            Notices.shared.show("Settings saved")
        } fields: { errors in
            if let problem {
                Section { Text(problem).foregroundStyle(.red) }
            } else if original == nil {
                Section { ProgressView() }
            } else {
                fields($draft, errors)
            }
        }
        .task {
            do {
                draft = try await TrueNASNetworkManager.shared.fetchDraft("\(service).config")
                original = draft
            } catch { problem = error.localizedDescription }
        }
    }
}

/// A title with a text field after it. `LabeledContent` cuts a long title off instead of wrapping it.
private struct TitledInput<Field: View>: View {
    let title: String
    let field: Field

    init(_ title: String, @ViewBuilder field: () -> Field) {
        self.title = title
        self.field = field()
    }

    var body: some View {
        HStack {
            // The field carries the title for VoiceOver.
            Text(title).fixedSize(horizontal: false, vertical: true).layoutPriority(1).accessibilityHidden(true)
            field.multilineTextAlignment(.trailing).frame(minWidth: 80, maxWidth: .infinity).accessibilityLabel(title)
        }
    }
}

/// A titled text setting with the value at the trailing edge.
struct TextSetting: View {
    let title: String
    let key: String
    @Binding var draft: Draft
    let errors: FormErrors
    var prompt = "None"
    /// For settings that must be null rather than "".
    var emptyAsNull = false

    var body: some View {
        ValidatedField(key: key, errors: errors) {
            TitledInput(title) {
                TextField(prompt, text: $draft.text(key, emptyAsNull: emptyAsNull))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
            }
        }
    }
}

/// A titled whole number. Empty means null.
struct NumberSetting: View {
    let title: String
    let key: String
    @Binding var draft: Draft
    let errors: FormErrors
    var prompt = "Automatic"

    var body: some View {
        ValidatedField(key: key, errors: errors) {
            TitledInput(title) {
                TextField(prompt, value: $draft.number(key), format: .number.grouping(.never)).keyboardType(.numberPad)
            }
        }
    }
}

/// A date after which something stops working, or never.
struct ExpirySetting: View {
    let key: String
    @Binding var draft: Draft

    var body: some View {
        Toggle("Expires", isOn: Binding(get: { date != nil }, set: { set($0 ? Calendar.current.date(byAdding: .year, value: 1, to: Date()) : nil) }))
        if let date {
            DatePicker("On", selection: Binding(get: { date }, set: { set($0) }), in: min(date, Date())...)
        }
    }

    /// The server writes dates as {"$date": milliseconds}.
    private var date: Date? { draft[key].object?["$date"]?.int.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
    private func set(_ new: Date?) {
        draft[key] = new.map { .object(["$date": .int(Int64($0.timeIntervalSince1970) * 1000)]) } ?? .null
    }
}

/// Switches for choosing several of a fixed set of values.
struct ChoiceToggles: View {
    let choices: [(value: String, title: String)]
    @Binding var chosen: [String]

    var body: some View {
        ForEach(choices, id: \.value) { choice in
            Toggle(choice.title, isOn: Binding(get: { chosen.contains(choice.value) }, set: { on in
                // Keeps the order of `choices`, and any value it does not know.
                let others = chosen.filter { value in !choices.contains { $0.value == value } }
                chosen = choices.map(\.value).filter { $0 == choice.value ? on : chosen.contains($0) } + others
            }))
        }
    }
}

/// The addresses a service answers on, from `<service>.bindip_choices`.
struct BindAddressSection: View {
    let service: String
    @Binding var draft: Draft
    @State private var addresses: [String] = []

    var body: some View {
        // An address that is chosen but gone stays visible, so that it can be removed.
        let all = addresses + draft.strings("bindip").filter { !addresses.contains($0) }
        Section {
            if all.isEmpty { Text("No addresses to choose from").foregroundStyle(.secondary) }
            ChoiceToggles(choices: all.map { ($0, $0) }, chosen: $draft.strings("bindip"))
        } header: { Text("Addresses") } footer: { Text("It answers on every address when none is chosen.") }
        .task { addresses = (await optional("the addresses") { try await TrueNASNetworkManager.shared.fetchDraft("\(service).bindip_choices") })?.values.keys.sorted() ?? [] }
    }
}
