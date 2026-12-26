import SwiftUI

/// Figures the server sends while someone watches.
nonisolated struct AppStats: Decodable, Sendable {
    nonisolated struct Network: Decodable, Sendable { let rxBytes: Double; let txBytes: Double }
    let appName: String
    let cpuUsage: Double
    let memory: Double
    let networks: [Network]
}

struct AppStatsSection: View {
    let appID: String
    @State private var stats: AppStats?

    var body: some View {
        Section("Use") {
            LabeledContent("CPU", value: stats.map { "\(Int($0.cpuUsage.rounded()))%" } ?? "\u{2013}")
            LabeledContent("Memory", value: stats.map { Int64($0.memory).formatted(.byteCount(style: .memory)) } ?? "\u{2013}")
            LabeledContent("Network", value: stats.map { stats in
                func rate(_ bytes: Double) -> String { Int64(bytes).formatted(.byteCount(style: .decimal)) + "/s" }
                return "\u{2193} \(rate(stats.networks.reduce(0) { $0 + $1.rxBytes }))  \u{2191} \(rate(stats.networks.reduce(0) { $0 + $1.txBytes }))"
            } ?? "\u{2013}")
        }
        .monospacedDigit()
        .task(id: ServerEvents.shared.connections) {
            await ServerEvents.shared.follow("app.stats", #"{"interval": 3}"#) { body in
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                nonisolated struct Event: Decodable { let fields: [AppStats] }
                if let event = try? decoder.decode(Event.self, from: body) { stats = event.fields.first { $0.appName == appID } }
            }
        }
    }
}

/// The newest lines a container wrote, and new ones as they come.
struct AppLogView: View {
    let appID: String
    let container: AppContainer
    @State private var lines: [String] = []
    @State private var search = ""

    var body: some View {
        let shown = search.isEmpty ? lines : lines.filter { $0.localizedCaseInsensitiveContains(search) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { Text($0.element).font(.caption2.monospaced()).textSelection(.enabled) }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .overlay { if shown.isEmpty { ContentUnavailableView(search.isEmpty ? "No Log Yet" : "No Matches", systemImage: "text.alignleft") } }
        .safeAreaInset(edge: .top, spacing: 0) { ListSearchBar(text: $search, prompt: "Search log").background(.bar) }
        .navigationTitle(container.serviceName)
        .toolbarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { ShareLink(item: lines.joined(separator: "\n")) } }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if container.state == "running" { NavigationLink { ShellView(target: .app(name: appID, container: container.id)) } label: { Label("Shell", systemImage: "apple.terminal") } }
            }
        }
        .task(id: ServerEvents.shared.connections) {
            lines = []
            let arguments = try? JSONSerialization.data(withJSONObject: ["app_name": appID, "container_id": container.id, "tail_lines": 500] as [String: Any])
            await ServerEvents.shared.follow("app.container_log_follow", arguments.flatMap { String(data: $0, encoding: .utf8) } ?? "{}") { body in
                nonisolated struct Event: Decodable { nonisolated struct Line: Decodable { let data: String }; let fields: Line }
                guard let event = try? JSONDecoder().decode(Event.self, from: body) else { return }
                lines += event.fields.data.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                if lines.count > 5000 { lines.removeFirst(lines.count - 5000) }
            }
        }
    }
}

// MARK: - Images

nonisolated struct AppImage: Decodable, Identifiable, Sendable {
    let id: String
    let repoTags: [String]?
    let size: Int64
    let dangling: Bool?
    let updateAvailable: Bool?
    var name: String { repoTags?.first ?? "Untagged" }
}

struct AppImagesView: View {
    @State private var images: [AppImage] = []
    @State private var failures = LoadFailures()
    @State private var pending: PendingAction?
    @State private var problem: String?
    @State private var isPulling = false

    var body: some View {
        ItemList(items: images, failures: failures, section: "images",
                 empty: EmptyText("No Images", icon: "square.stack.3d.down.right", detail: "Apps download images when they are installed."),
                 searchText: { [$0.name] + ($0.repoTags ?? []) }, sorts: [.text("Name") { $0.name }, .largest("Size") { $0.size }], refresh: load) { image in
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(image.name).font(.callout.weight(.medium)).lineLimit(2)
                    if image.updateAvailable == true { Text("Newer one available").font(.caption).foregroundStyle(.blue) }
                    if image.dangling == true { Text("Left over").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(image.size.formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary)
            }
            .swipeActions {
                Button("Delete", systemImage: "trash", role: .destructive) { confirm([image], target: image.name) }.requires("app.image.delete")
            }
        }
        .navigationTitle("Images")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Image Options", systemImage: "ellipsis") {
                    Button("Download Image", systemImage: "square.and.arrow.down") { isPulling = true }.requires("app.image.pull")
                    let leftover = images.filter { $0.dangling == true }
                    Button("Delete Left Over Images", systemImage: "trash", role: .destructive) { confirm(leftover, target: "\(leftover.count) images") }
                        .requires("app.image.delete").disabled(leftover.isEmpty)
                }
            }
        }
        .confirmation($pending)
        .sheet(isPresented: $isPulling) { ImagePullForm(done: load) }
        .errorAlert($problem)
        .task { await load() }
    }

    private func load() async {
        if let value = failures.value("images", await attempt { try await TrueNASNetworkManager.shared.call(method: "app.image.query", as: [AppImage].self) }) { images = value }
    }

    private func confirm(_ chosen: [AppImage], target: String) {
        pending = PendingAction(title: "Delete Image\(chosen.count == 1 ? "" : "s")", target: target,
                                effects: ["Frees up to \(chosen.reduce(0) { $0 + $1.size }.formatted(.byteCount(style: .file))).", "An image that an app is using is kept."], button: "Delete") {
            Task {
                var problems: [String] = []
                for image in chosen {
                    do { try await TrueNASNetworkManager.shared.send("app.image.delete", [image.id]) } catch { problems.append("\(image.name): \(error.localizedDescription)") }
                }
                if problems.isEmpty { Notices.shared.show("Deleted") } else { problem = problems.joined(separator: "\n") }
                await load()
            }
        }
    }
}

private struct ImagePullForm: View {
    let done: () async -> Void
    @State private var image = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        ServerForm(title: "Download Image", submitLabel: "Download", shownFields: [], canSubmit: !image.isEmpty && username.isEmpty == password.isEmpty) {
            var options: [String: Any] = ["image": image]
            if !username.isEmpty { options["auth_config"] = ["username": username, "password": password] }
            try await TrueNASNetworkManager.shared.runJob("app.image.pull", JSONSerialization.data(withJSONObject: [options]), title: "Download \(image)")
            Notices.shared.show("Image downloaded")
            await done()
        } fields: { _ in
            Section { TextField("nginx:latest", text: $image).font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never) }
            Section {
                TextField("Username", text: $username).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecretField("Password", text: $password)
            } header: { Text("Sign In") } footer: { Text("Only for private images.") }
        }
    }
}

// MARK: - Registries and settings

extension ObjectType {
    static let appRegistry = ObjectType(
        service: "app.registry", name: "Registry", plural: "Registries", icon: "tray.full",
        explanation: "Accounts for downloading images, such as Docker Hub.", shownFields: ["name", "username", "password", "uri"],
        blank: Draft(["name": .string(""), "description": .null, "username": .string(""), "password": .string(""), "uri": .string("https://index.docker.io/v1/")]),
        title: { $0.text("name") }, detail: { $0.text("uri") },
        isValid: { registry in ["name", "username", "password", "uri"].allSatisfy { !registry.text($0).isEmpty } },
        deletionEffects: { _ in ["Apps can no longer download private images from it."] })
}

struct AppRegistryFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            TextSetting(title: "Address", key: "uri", draft: $draft, errors: errors, prompt: "Required")
            TextSetting(title: "Username", key: "username", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "password", errors: errors) { SecretField("Password or token", text: $draft.text("password")) }
            TextSetting(title: "Description", key: "description", draft: $draft, errors: errors, emptyAsNull: true)
        }
    }
}

struct AppSettingsForm: View {
    let done: () async -> Void
    @State private var draft = Draft()
    @State private var original: Draft?
    @State private var pools: [String] = []
    @State private var status: Draft?
    @State private var migrates = false
    @State private var problem: String?

    private var oldPool: String? { original?["pool"].string }

    var body: some View {
        ServerForm(title: "Apps Settings", submitLabel: "Save", shownFields: ["pool"], canSubmit: original.map { !draft.changes(from: $0).isEmpty } ?? false, isLong: true) {
            guard let original else { return }
            var changes = draft.changes(from: original)
            if changes.has("pool"), oldPool != nil, draft["pool"].string != nil { changes["migrate_applications"] = .bool(migrates) }
            try await JobCenter.shared.launch("docker.update", JSONSerialization.data(withJSONObject: [changes.any]), title: "Change apps settings", then: done)
        } fields: { errors in
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
            if original != nil {
                Section {
                    if let status { LabeledContent("Status", value: status.text("status").replacingOccurrences(of: "_", with: " ").capitalized) }
                    ValidatedField(key: "pool", errors: errors) {
                        Picker("Pool", selection: $draft.text("pool", emptyAsNull: true)) {
                            Text("None").tag("")
                            ForEach(pools, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    if let oldPool, let new = draft["pool"].string, new != oldPool { Toggle("Move apps from \(oldPool)", isOn: $migrates) }
                } footer: {
                    if let oldPool, draft["pool"].string != oldPool {
                        Text(draft["pool"].string == nil ? "All apps stop. They stay on \(oldPool), and return when you choose it again."
                             : migrates ? "Apps stop while they are copied." : "Apps on \(oldPool) stop and stay there.").foregroundStyle(.orange)
                    } else { Text("Where apps and their data are kept.") }
                }
                Section {
                    Toggle("Check for newer images", isOn: $draft.bool("enable_image_updates"))
                    if original?.has("nvidia") == true { Toggle("NVIDIA drivers", isOn: $draft.bool("nvidia")) }
                }
            } else if problem == nil { Section { ProgressView() } }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            do {
                draft = try await network.fetchDraft("docker.config")
                original = draft
                status = await optional("the status") { try await network.fetchDraft("docker.status") }
                pools = ((await optional("the pools") { try await network.fetchPools() }) ?? []).map(\.name)
            } catch { problem = error.localizedDescription }
        }
    }
}
