import SwiftUI

/// The inputs for a list of questions. Goes as deep as the app's schema does.
struct AppQuestionFields: View {
    let questions: [AppQuestion]
    @Binding var answers: Draft
    /// False for a new app, whose settings that cannot be changed later are still open.
    let isEditing: Bool
    /// The title already shown above, so that a group of the same name does not repeat it.
    var heading = ""

    var body: some View {
        ForEach(questions.filter { $0.applies(to: answers.values) }, id: \.variable) { AppQuestionField(question: $0, answers: $answers, isEditing: isEditing, heading: heading) }
    }
}

private struct AppQuestionField: View {
    let question: AppQuestion
    @Binding var answers: Draft
    let isEditing: Bool
    let heading: String

    var body: some View {
        if question.schema.type == "dict" {
            if let attrs = question.schema.attrs, !attrs.isEmpty, attrs.contains(where: { $0.schema.hidden != true }) {
                if question.title != heading { Text(question.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4) }
                AppQuestionFields(questions: attrs, answers: $answers.object(question.variable), isEditing: isEditing)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                input.disabled(isEditing && question.schema.immutable == true)
                if let note = question.description, !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
        }
        if question.schema.type == "list" { AppListItems(question: question, answers: $answers, isEditing: isEditing) }
    }

    @ViewBuilder private var input: some View {
        let schema = question.schema
        let key = question.variable
        let prompt = schema.required == true ? "Required" : "None"
        if let choices = schema.enum, !choices.isEmpty {
            let options = choices.map { (value: $0.value, title: $0.description.flatMap { $0.isEmpty ? nil : $0 } ?? $0.value.string ?? $0.value.int.map(String.init) ?? "None") }
            let picker = Picker(question.title, selection: Binding(get: { answers[key] }, set: { answers[key] = $0 })) {
                if !options.contains(where: { $0.value == answers[key] }) { Text("Choose").tag(answers[key]) }
                ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
            }
            // Time zones, for example, need a page of their own.
            if options.count > 15 { picker.pickerStyle(.navigationLink) } else { picker }
        } else {
            switch schema.type {
            case "boolean":  Toggle(question.title, isOn: $answers.bool(key))
            case "int":      NumberSetting(title: question.title, key: key, draft: $answers, errors: FormErrors(), prompt: prompt)
            case "hostpath": VStack(alignment: .leading) { Text(question.title); FolderField(title: "/mnt/pool/folder", path: $answers.text(key)) }
            case "text":
                TextField(question.title, text: $answers.text(key), axis: .vertical).lineLimit(2...10).font(.callout.monospaced())
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
            case "list":     Text(question.title)
            default:
                if schema.private == true { LabeledContent(question.title) { SecureField(prompt, text: $answers.text(key)).notSavedByiOS().multilineTextAlignment(.trailing) } }
                else { TextSetting(title: question.title, key: key, draft: $answers, errors: FormErrors(), prompt: prompt) }
            }
        }
    }
}

/// One row per item of a list, and a page to edit each.
private struct AppListItems: View {
    let question: AppQuestion
    @Binding var answers: Draft
    let isEditing: Bool

    var body: some View {
        if let item = question.schema.items?.first {
            let list = answers[question.variable].array ?? []
            ForEach(Array(list.enumerated()), id: \.offset) { index, value in
                NavigationLink {
                    Form { AppQuestionFields(questions: [Self.renamed(item)], answers: binding(index), isEditing: false, heading: item.title) }
                        .tightTop().navigationTitle(item.title).toolbarTitleDisplayMode(.inline)
                } label: {
                    HStack {
                        Text(Self.summary(value, item)).lineLimit(2)
                        if !item.problems(with: value).isEmpty { Spacer(); Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).accessibilityLabel("Not finished") }
                    }
                }
                .swipeActions {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        var list = answers[question.variable].array ?? []
                        guard list.indices.contains(index) else { return }
                        list.remove(at: index)
                        answers[question.variable] = .array(list)
                    }
                }
            }
            Button("Add \(item.title)", systemImage: "plus") {
                answers[question.variable] = .array(list + [item.initial ?? (item.schema.type == "int" ? .null : .string(""))])
            }
        }
    }

    private static func renamed(_ item: AppQuestion) -> AppQuestion { var item = item; item.variable = "item"; return item }

    private func binding(_ index: Int) -> Binding<Draft> {
        Binding(get: {
            let list = answers[question.variable].array ?? []
            return Draft(["item": list.indices.contains(index) ? list[index] : .null])
        }, set: { new in
            var list = answers[question.variable].array ?? []
            guard list.indices.contains(index) else { return }
            list[index] = new["item"]
            answers[question.variable] = .array(list)
        })
    }

    /// The first few texts and numbers in it.
    private static func summary(_ value: JSONValue, _ item: AppQuestion) -> String {
        func texts(_ value: JSONValue, _ question: AppQuestion) -> [String] {
            if let inner = value.object {
                return (question.schema.attrs ?? []).filter { $0.applies(to: inner) && $0.schema.private != true && $0.schema.type != "boolean" }
                    .flatMap { q in inner[q.variable].map { texts($0, q) } ?? [] }
            }
            return [value.string ?? value.int.map(String.init) ?? ""].filter { !$0.isEmpty }
        }
        let found = texts(value, item).prefix(3).joined(separator: ", ")
        return found.isEmpty ? "New \(item.title)" : found
    }
}

/// Installs an app from the catalog, or changes one that is installed.
struct AppConfigForm: View {
    enum Subject { case install(CatalogApp), edit(InstalledApp) }
    let subject: Subject
    var done: () async -> Void = {}
    @State private var name = ""
    @State private var version = ""
    @State private var versions: CatalogVersions?
    @State private var schema: AppSchema?
    @State private var answers = Draft()
    @State private var original = Draft()
    @State private var problem: String?

    private var isEditing: Bool { if case .edit = subject { true } else { false } }
    private var questions: [AppQuestion] { schema?.questions ?? [] }
    private var changes: [String: JSONValue] {
        let new = AppQuestion.payload(answers.values, for: questions)
        guard isEditing else { return new }
        // The server replaces whole top-level settings, so these are sent complete.
        let old = AppQuestion.payload(original.values, for: questions)
        return new.filter { old[$0.key] != $0.value }
    }

    var body: some View {
        let missing = AppQuestion.problems(in: answers.values, for: questions)
        ServerForm(title: isEditing ? "App Settings" : "Install", submitLabel: isEditing ? "Save" : "Install", shownFields: [],
                   canSubmit: schema != nil && missing.isEmpty && (isEditing ? !changes.isEmpty : Self.isValidName(name)), isLong: true) {
            try await submit()
        } fields: { _ in
            if case .install(let app) = subject {
                Section {
                    LabeledContent("Name") {
                        TextField(app.name, text: $name).multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("appName")
                    }
                    if let versions {
                        Picker("Version", selection: $version) { ForEach(versions.sorted, id: \.name) { Text($0.details.humanVersion ?? $0.name).tag($0.name) } }
                    }
                } footer: { if !Self.isValidName(name) { Text("Use lowercase letters, digits and dashes.") } }
            }
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
            else if schema == nil { Section { ProgressView() } }
            ForEach(groups, id: \.name) { group in
                Section {
                    AppQuestionFields(questions: group.questions, answers: $answers, isEditing: isEditing, heading: group.name)
                } header: { Text(group.name) } footer: { if let note = group.note, !note.isEmpty { Text(note) } }
            }
            if !missing.isEmpty { Section { Text("Still needed: \(missing.joined(separator: ", "))").font(.callout).foregroundStyle(.orange) } }
        }
        .task { await load() }
        .onChange(of: version) { old, new in if !old.isEmpty { use(new) } }
    }

    private var groups: [(name: String, note: String?, questions: [AppQuestion])] {
        let shown = questions.filter { $0.applies(to: answers.values) }
        var names = (schema?.groups ?? []).map(\.name)
        for question in shown where !names.contains(question.group ?? "Settings") { names.append(question.group ?? "Settings") }
        return names.compactMap { name in
            let own = shown.filter { ($0.group ?? "Settings") == name }
            return own.isEmpty ? nil : (name, schema?.groups?.first { $0.name == name }?.description, own)
        }
    }

    static func isValidName(_ name: String) -> Bool { name.range(of: "^[a-z]([-a-z0-9]{0,38}[a-z0-9])?$", options: .regularExpression) != nil }

    /// Keeps the answers already given that the version still asks for.
    private func use(_ version: String) {
        schema = versions?.versions[version]?.schema
        answers = Draft(AppQuestion.complete(answers.values, for: questions))
    }

    private func load() async {
        guard schema == nil else { return }
        let network = TrueNASNetworkManager.shared
        do {
            switch subject {
            case .install(let app):
                name = app.name
                let params = try JSONSerialization.data(withJSONObject: [app.name, ["train": app.train]] as [Any])
                let found = try await network.call(method: "catalog.get_app_details", params: params, as: CatalogVersions.self)
                versions = found
                guard let newest = found.sorted.first(where: { $0.details.supported != false && $0.details.healthy != false }) ?? found.sorted.first, newest.details.schema != nil
                else { problem = "The catalog has no version of this app that can be installed."; return }
                version = newest.name
                use(newest.name)
            case .edit(let app):
                nonisolated struct Entry: Decodable, Sendable { nonisolated struct Details: Decodable, Sendable { let schema: AppSchema }; let versionDetails: Details? }
                let params = try JSONSerialization.data(withJSONObject: [[["id", "=", app.id]], ["get": true, "extra": ["include_app_schema": true]] as [String: Any]] as [Any])
                let entry = try await network.call(method: "app.query", params: params, as: Entry.self)
                let config = try await network.call(method: "app.config", params: JSONSerialization.data(withJSONObject: [app.id]), as: Draft.self)
                guard let found = entry.versionDetails?.schema else { problem = "The server did not say which settings this app has."; return }
                schema = found
                answers = Draft(AppQuestion.complete(config.values, for: found.questions))
                original = answers
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func submit() async throws {
        let values = Draft(changes).any
        switch subject {
        case .install(let app):
            let data = try JSONSerialization.data(withJSONObject: [["app_name": name, "catalog_app": app.name, "train": app.train, "version": version, "values": values] as [String: Any]])
            try await JobCenter.shared.launch("app.create", data, title: "Install \(app.title)", then: done)
        case .edit(let app):
            try await JobCenter.shared.launch("app.update", JSONSerialization.data(withJSONObject: [app.id, ["values": values]] as [Any]), title: "Update \(app.name)", then: done)
        }
    }
}

/// An app described by a Docker Compose file.
struct CustomAppForm: View {
    let app: InstalledApp?
    let done: () async -> Void
    @State private var name = ""
    @State private var text = ""
    @State private var original = ""
    @State private var problem: String?

    var body: some View {
        ServerForm(title: app == nil ? "Custom App" : "Edit \(app?.name ?? "")", submitLabel: app == nil ? "Install" : "Save", shownFields: [],
                   canSubmit: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text != original && (app != nil || AppConfigForm.isValidName(name)), isLong: true) {
            if let app {
                try await JobCenter.shared.launch("app.update", JSONSerialization.data(withJSONObject: [app.id, ["custom_compose_config_string": text]] as [Any]), title: "Update \(app.name)", then: done)
            } else {
                try await JobCenter.shared.launch("app.create", JSONSerialization.data(withJSONObject: [["custom_app": true, "app_name": name, "custom_compose_config_string": text] as [String: Any]]), title: "Install \(name)", then: done)
            }
        } fields: { _ in
            if app == nil {
                Section {
                    TextField("Name", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("appName")
                } footer: { Text("Use lowercase letters, digits and dashes.") }
            }
            Section {
                if let problem { Text(problem).foregroundStyle(.red) }
                TextEditor(text: $text)
                    .font(.caption.monospaced()).frame(minHeight: 320).autocorrectionDisabled().textInputAutocapitalization(.never)
                    // Curly quotes would break the file.
                    .keyboardType(.asciiCapable).accessibilityIdentifier("compose")
            } header: { Text("Docker Compose (YAML)") } footer: { if app != nil { Text("Comments are not kept. Saving starts the containers again.") } }
        }
        .task {
            guard let app, original.isEmpty else { return }
            do {
                let config = try await TrueNASNetworkManager.shared.call(method: "app.config", params: JSONSerialization.data(withJSONObject: [app.id]), as: Draft.self)
                original = YAML.text(.object(config.values))
                text = original
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Shows what changes, then upgrades.
struct AppUpgradeForm: View {
    let app: InstalledApp
    let done: () async -> Void
    @State private var summary: Summary?
    @State private var version = "latest"
    @State private var snapshots = false
    @State private var problem: String?

    nonisolated struct Summary: Decodable, Sendable {
        nonisolated struct Version: Decodable, Sendable { let version: String; let humanVersion: String }
        let upgradeVersion: String
        let upgradeHumanVersion: String
        let changelog: String?
        let availableVersionsForUpgrade: [Version]?
    }

    var body: some View {
        ServerForm(title: "Upgrade \(app.name)", submitLabel: "Upgrade", shownFields: [], canSubmit: summary != nil, isLong: true) {
            let options: [String: Any] = ["app_version": version, "snapshot_hostpaths": snapshots]
            try await JobCenter.shared.launch("app.upgrade", JSONSerialization.data(withJSONObject: [app.id, options] as [Any]), title: "Upgrade \(app.name)", then: done)
        } fields: { _ in
            Section {
                LabeledContent("Installed", value: app.version)
                if let versions = summary?.availableVersionsForUpgrade, versions.count > 1 {
                    Picker("Upgrade to", selection: $version) {
                        Text("Newest").tag("latest")
                        ForEach(versions, id: \.version) { Text($0.humanVersion).tag($0.version) }
                    }
                }
                if let summary { LabeledContent("New version", value: summary.upgradeHumanVersion) }
                else if problem == nil { ProgressView() }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            Section {
                Toggle("Snapshot its folders first", isOn: $snapshots)
            } footer: { Text("Takes a snapshot of the datasets that the app\u{2019}s folders are on.") }
            if let changes = summary?.changelog, !changes.isEmpty {
                Section("What\u{2019}s New") {
                    Text((try? AttributedString(markdown: changes, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(changes)).font(.callout).textSelection(.enabled)
                }
            }
        }
        .task(id: version) {
            summary = nil
            problem = nil
            do {
                summary = try await TrueNASNetworkManager.shared.call(method: "app.upgrade_summary", params: JSONSerialization.data(withJSONObject: [app.id, ["app_version": version]] as [Any]), as: Summary.self)
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

struct AppRollbackForm: View {
    let app: InstalledApp
    let done: () async -> Void
    @State private var versions: [String]?
    @State private var version = ""
    @State private var restoresData = false
    @State private var problem: String?

    var body: some View {
        ServerForm(title: "Roll Back \(app.name)", submitLabel: "Roll Back", shownFields: [], canSubmit: !version.isEmpty) {
            let options: [String: Any] = ["app_version": version, "rollback_snapshot": restoresData]
            try await JobCenter.shared.launch("app.rollback", JSONSerialization.data(withJSONObject: [app.id, options] as [Any]), title: "Roll back \(app.name)", then: done)
        } fields: { _ in
            Section {
                LabeledContent("Installed", value: app.version)
                if let problem { Text(problem).foregroundStyle(.red) }
                else if let versions {
                    if versions.isEmpty { Text("No earlier version is kept.").foregroundStyle(.secondary) } else { NamePicker(title: "Go back to", names: versions, name: $version) }
                } else { ProgressView() }
            }
            Section {
                Toggle("Restore its data too", isOn: $restoresData)
            } footer: {
                if restoresData { Text("Everything the app stored in its own volumes since that version is lost.").foregroundStyle(.orange) }
                else { Text("Only the app changes. It may not be able to read data that a newer version wrote.") }
            }
        }
        .task {
            do {
                versions = try await TrueNASNetworkManager.shared.call(method: "app.rollback_versions", params: JSONSerialization.data(withJSONObject: [app.id]), as: [String].self)
                    .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
                version = versions?.first ?? ""
            } catch { problem = error.localizedDescription }
        }
    }
}

struct AppDeleteForm: View {
    let app: InstalledApp
    let done: () async -> Void
    @State private var name = ""
    @State private var removesImages = true
    @State private var removesData = false
    @State private var isForced = false

    var body: some View {
        ServerForm(title: "Delete \(app.name)", submitLabel: "Delete", shownFields: [], canSubmit: !removesData || name == app.name, isLong: true) {
            var options: [String: Any] = ["remove_images": removesImages, "remove_ix_volumes": removesData]
            if app.isCustom { options["force_remove_custom_app"] = isForced }
            try await JobCenter.shared.launch("app.delete", JSONSerialization.data(withJSONObject: [app.id, options] as [Any]), title: "Delete \(app.name)", then: done)
        } fields: { _ in
            Section {
                Toggle("Delete its images", isOn: $removesImages)
                if app.isCustom { Toggle("Delete even if its file is broken", isOn: $isForced) }
            } footer: { Text("The app and its settings are deleted. Folders of yours that it used are not touched.") }
            Section {
                Toggle("Delete its data", isOn: $removesData)
                if removesData { TextField("Type \(app.name) to confirm", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never) }
            } footer: {
                if removesData { Text("Everything the app stored in volumes TrueNAS made for it is destroyed. This cannot be undone.").foregroundStyle(.red) }
                else { Text("Volumes that TrueNAS made for the app stay, so that you can install it again with its data.") }
            }
        }
    }
}
