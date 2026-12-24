import SwiftUI

/// A kind of thing the server keeps a list of, with `query`, `create`, `update` and `delete`.
struct ObjectType {
    /// Such as "iscsi.portal".
    let service: String
    let name: String
    let plural: String
    let icon: String
    var explanation = ""
    /// Attributes whose problems the form shows beside the field.
    var shownFields: Set<String> = []
    /// What a new one starts with.
    let blank: Draft
    let title: (Draft) -> String
    var detail: (Draft) -> String = { _ in "" }
    var isValid: (Draft) -> Bool = { _ in true }
    /// Last changes to what is sent.
    var prepare: (Draft) -> Draft = { $0 }
    /// Turns what the server reports into what it takes.
    var normalize: (Draft) -> Draft = { $0 }
    var deletionEffects: (Draft) -> [String] = { _ in [] }
    /// What to show once after saving, taken from the server's answer.
    var secrets: (Draft) -> IssuedSecrets? = { _ in nil }
    /// Why these changes to an object must not be made, or with nil, why it must not be deleted.
    var refusal: (Draft, Draft?) -> String? = { _, _ in nil }
    /// Something more that can be done with one, besides editing and deleting.
    var action: ObjectAction?
    /// Whether changes run as jobs, which have to be waited for.
    var isJob = false
    /// For methods that want the whole object again to change part of it.
    var sendsEverything = false
}

/// A job that takes the number of an object.
struct ObjectAction {
    let title: String
    let icon: String
    let method: String
}

private struct Refused: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

/// Creates or edits one object.
struct ObjectForm<Fields: View>: View {
    let type: ObjectType
    let object: Draft?
    var saved: () async -> Void = {}
    var issued: (IssuedSecrets) -> Void = { _ in }
    @ViewBuilder let fields: (Binding<Draft>, FormErrors) -> Fields
    @State private var draft: Draft

    init(type: ObjectType, object: Draft?, saved: @escaping () async -> Void = {}, issued: @escaping (IssuedSecrets) -> Void = { _ in },
         @ViewBuilder fields: @escaping (Binding<Draft>, FormErrors) -> Fields) {
        self.type = type
        self.object = object
        self.saved = saved
        self.issued = issued
        self.fields = fields
        _draft = State(initialValue: object ?? type.blank)
    }

    private var changes: Draft { object.map { draft.changes(from: $0) } ?? draft }

    var body: some View {
        ServerForm(title: object == nil ? "New \(type.name)" : "Edit \(type.name)", submitLabel: object == nil ? "Create" : "Save",
                   shownFields: type.shownFields, canSubmit: !changes.isEmpty && type.isValid(draft), isLong: true) {
            if let object, let reason = type.refusal(object, changes) { throw Refused(reason: reason) }
            let network = TrueNASNetworkManager.shared
            var changes = type.sendsEverything ? draft : changes
            if type.sendsEverything { changes.values["id"] = nil }
            let method = "\(type.service).\(object == nil ? "create" : "update")"
            if type.isJob {
                let sent = type.prepare(changes).any
                try await network.sendFollowing(method, object?["id"].int.map { [$0, sent] } ?? [sent], title: "Save \(type.name.lowercased())")
            } else {
                let answer = try await network.submit(method, id: object?["id"].int, type.prepare(changes))
                if let secrets = type.secrets(answer) { issued(secrets) }
            }
            Notices.shared.show(object == nil ? "\(type.name) created" : "Changes saved")
            await saved()
        } fields: { fields($draft, $0) }
    }
}

/// Lists every object of a type. Tapping one edits it, swiping deletes it.
struct ObjectPage<Fields: View>: View {
    let type: ObjectType
    /// Called after any change, so that pages underneath stay current.
    var changed: () async -> Void = {}
    /// For a list inside a tab, whose page has its own title and add button.
    var isAdding: Binding<Bool>?
    @ViewBuilder let fields: (Binding<Draft>, FormErrors) -> Fields
    @State private var objects: [Draft] = []
    @State private var failures = LoadFailures()
    @State private var editing: Edited?
    @State private var pending: PendingAction?
    @State private var problem: String?
    /// Waits for the form to close, as only one sheet can be open.
    @State private var waiting: IssuedSecrets?
    @State private var issued: IssuedSecrets?

    private struct Edited: Identifiable {
        let object: Draft?
        var id: Int64 { object?["id"].int ?? -1 }
    }

    var body: some View {
        ListState(isEmpty: objects.isEmpty, failures: failures, sections: [type.plural],
                  empty: EmptyText("No \(type.plural)", icon: type.icon, detail: type.explanation), refresh: load) {
            List {
                Section {
                    ForEach(objects, id: \.["id"].int) { object in
                        Button { editing = Edited(object: object) } label: { row(object) }
                            .requires("\(type.service).update")
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { confirmDeletion(of: object) }
                                    .requires("\(type.service).delete")
                            }
                            .swipeActions(edge: .leading) {
                                if let action = type.action { Button(action.title, systemImage: action.icon) { run(action, on: object) }.tint(.green).requires(action.method) }
                            }
                            .contextMenu {
                                if let action = type.action { Button(action.title, systemImage: action.icon) { run(action, on: object) }.requires(action.method) }
                                Button("Delete", systemImage: "trash", role: .destructive) { confirmDeletion(of: object) }
                                    .requires("\(type.service).delete")
                            }
                    }
                } footer: { if !type.explanation.isEmpty { Text(type.explanation) } }
            }
        }
        .tightTop()
        .modifier(PageTitle(type: type, isEmbedded: isAdding != nil) { editing = Edited(object: nil) })
        .confirmation($pending)
        .sheet(item: $editing, onDismiss: { issued = waiting; waiting = nil; isAdding?.wrappedValue = false }) { edited in
            ObjectForm(type: type, object: edited.object, saved: reload, issued: { waiting = $0 }, fields: fields)
        }
        .onChange(of: isAdding?.wrappedValue) { _, adding in if adding == true { editing = Edited(object: nil) } }
        .background { Color.clear.sheet(item: $issued) { IssuedSecretsView(secrets: $0) } }
        .errorAlert($problem)
        .task { await load() }
    }

    private func row(_ object: Draft) -> some View {
        HStack(spacing: 12) {
            Image(systemName: type.icon).foregroundStyle(.tint).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(type.title(object)).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                let detail = type.detail(object)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Color.secondary) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func load() async {
        let result = await attempt { try await TrueNASNetworkManager.shared.call(method: "\(type.service).query", as: [Draft].self) }
        if let value = failures.value(type.plural, result) { objects = value.map(type.normalize) }
    }

    private func reload() async {
        await load()
        await changed()
    }

    private func run(_ action: ObjectAction, on object: Draft) {
        guard let id = object["id"].int else { return }
        Task {
            do { try await JobCenter.shared.launch(action.method, JSONSerialization.data(withJSONObject: [id]), title: "\(action.title): \(type.title(object))", then: load) }
            catch { problem = error.localizedDescription }
        }
    }

    private func confirmDeletion(of object: Draft) {
        guard let id = object["id"].int else { return }
        if let reason = type.refusal(object, nil) { problem = reason; return }
        pending = PendingAction(title: "Delete \(type.name)", target: type.title(object), effects: type.deletionEffects(object), button: "Delete") {
            Task {
                do {
                    let network = TrueNASNetworkManager.shared
                    if type.isJob { try await network.sendFollowing("\(type.service).delete", [id], title: "Delete \(type.name.lowercased())") }
                    else { try await network.remove("\(type.service).delete", id: Int(id)) }
                    Notices.shared.show("\(type.name) deleted")
                } catch { problem = error.localizedDescription }
                await reload()
            }
        }
    }
}

private struct PageTitle: ViewModifier {
    let type: ObjectType
    let isEmbedded: Bool
    let add: () -> Void

    func body(content: Content) -> some View {
        if isEmbedded { content } else {
            content
                .navigationTitle(type.plural)
                .toolbarTitleDisplayMode(.inline)
                .activityButton()
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Add \(type.name)", systemImage: "plus", action: add).requires("\(type.service).create")
                    }
                }
                .accessNotice("\(type.service).create")
        }
    }
}

/// Picks another object by its number.
struct ReferencePicker: View {
    let title: String
    let key: String
    @Binding var draft: Draft
    let options: [(id: Int64, title: String)]
    /// What null means. Without it one must be chosen.
    var none: String?

    var body: some View {
        Picker(title, selection: Binding(get: { draft[key].int }, set: { draft[key] = $0.map(JSONValue.int) ?? .null })) {
            if let none { Text(none).tag(Int64?.none) }
            else if draft[key].int == nil { Text("Choose").tag(Int64?.none) }
            ForEach(options, id: \.id) { Text($0.title).tag(Optional($0.id)) }
        }
    }
}
