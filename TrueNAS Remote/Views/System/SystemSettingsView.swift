import SwiftUI
import UniformTypeIdentifiers

/// Every setting of the server that belongs to no other section.
struct SystemSettingsView: View {
    @State private var sheet: Sheet?
    @State private var restartReasons: [String] = []
    @State private var failures = LoadFailures()
    @State private var pending: PendingAction?
    @State private var problem: String?
    @State private var debugFile: URL?
    @State private var isPreparingDebug = false

    private enum Sheet: String, Identifiable {
        case trueCommand, email, web, place, console, syslog, kernel, sed, gpu, dataset, kmip, restart, shutDown
        var id: String { rawValue }
    }

    var body: some View {
        List {
            if !restartReasons.isEmpty {
                Section {
                    ForEach(restartReasons, id: \.self) { Label($0, systemImage: "arrow.clockwise").foregroundStyle(.orange) }
                } header: { Text("Needs a Restart") }
            }
            Section("General") {
                row("Web Interface", "globe", .web, "system.general.update")
                row("Region and Usage Reports", "clock", .place, "system.general.update")
                NavigationLink { ObjectPage(type: .ntpServer) { NTPFields(draft: $0, errors: $1) } } label: { Label("Time Servers", systemImage: "clock.arrow.2.circlepath") }
                NavigationLink { ConfigurationFileView() } label: { Label("Configuration File", systemImage: "doc.badge.gearshape") }
            }
            Section("Notifications") {
                row("Email", "envelope", .email, "mail.update")
                NavigationLink { ObjectPage(type: .alertService) { AlertServiceFields(draft: $0, errors: $1) } } label: { Label("Alert Services", systemImage: "bell.badge") }
                NavigationLink { AlertRulesView() } label: { Label("Alert Rules", systemImage: "slider.horizontal.2.square") }
            }
            Section("Automation") {
                NavigationLink { ObjectPage(type: .cronJob) { CronFields(draft: $0, errors: $1) } } label: { Label("Cron Jobs", systemImage: "calendar.badge.clock") }
                NavigationLink { ObjectPage(type: .initScript) { InitScriptFields(draft: $0, errors: $1) } } label: { Label("Startup and Shutdown Scripts", systemImage: "scroll") }
                NavigationLink { ObjectPage(type: .tunable) { TunableFields(draft: $0, errors: $1) } } label: { Label("Tunables", systemImage: "slider.horizontal.3") }
            }
            Section("Advanced") {
                row("Console and Messages", "terminal", .console, "system.advanced.update")
                row("System Log", "text.alignleft", .syslog, "system.advanced.update")
                row("Kernel", "cpu", .kernel, "system.advanced.update")
                row("System Dataset", "cylinder", .dataset, "systemdataset.update")
                row("Self-Encrypting Disks", "lock.rectangle.stack", .sed, "system.advanced.update")
                row("Key Server (KMIP)", "key.horizontal", .kmip, "kmip.update")
                row("Isolated GPUs", "square.stack.3d.up", .gpu, "system.advanced.update_gpu_pci_ids")
            }
            Section("TrueNAS Services") {
                NavigationLink { TrueNASConnectView() } label: { Label("TrueNAS Connect", systemImage: "link.icloud") }
                row("TrueCommand", "command", .trueCommand, "truecommand.update")
                NavigationLink { LicenseView() } label: { Label("License", systemImage: "checkmark.seal") }
                NavigationLink { SupportView() } label: { Label("Support", systemImage: "questionmark.bubble") }
            }
            Section("Server") {
                Button { prepareDebug() } label: {
                    HStack {
                        Label("Save Debug File", systemImage: "ladybug")
                        if isPreparingDebug { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isPreparingDebug)
                row("Restart", "arrow.clockwise", .restart, "system.reboot")
                row("Shut Down", "power", .shutDown, "system.shutdown")
            }
        }
        .listStyle(.insetGrouped)
        .sheet(item: $sheet, onDismiss: { Task { await load() } }) { sheet in
            switch sheet {
            case .trueCommand: TrueCommandForm()
            case .email:    EmailForm()
            case .web:      WebInterfaceForm()
            case .place:    PlaceForm()
            case .console:  ConsoleForm()
            case .syslog:   SyslogForm()
            case .kernel:   KernelForm()
            case .sed:      SEDPasswordForm()
            case .gpu:      GPUForm()
            case .dataset:  SystemDatasetForm()
            case .kmip:     KMIPForm()
            case .restart:  PowerForm(action: .restart)
            case .shutDown: PowerForm(action: .shutDown)
            }
        }
        .savesFile($debugFile)
        .loadFailures(failures)
        .errorAlert($problem)
        .task { await load() }
        .refreshable { await load() }
    }

    private func row(_ title: String, _ icon: String, _ target: Sheet, _ method: String) -> some View {
        Button { sheet = target } label: { Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: icon) } }.requires(method)
    }

    private func load() async {
        let info = failures.extra("whether a restart is needed", await attempt { try await TrueNASNetworkManager.shared.fetchDraft("system.reboot.info") })
        restartReasons = info?["reboot_required_reasons"].array?.compactMap { $0.object?["reason"]?.string } ?? []
    }

    private func prepareDebug() {
        isPreparingDebug = true
        Task {
            do { debugFile = try await TrueNASNetworkManager.shared.downloadFile("system.debug", [], filename: "debug-\(Self.today).tgz") }
            catch { problem = error.localizedDescription }
            isPreparingDebug = false
        }
    }

    static var today: String { Date.now.formatted(.iso8601.year().month().day()) }
}

// MARK: - Files

private struct FileSaver: ViewModifier {
    @Binding var file: URL?
    func body(content: Content) -> some View {
        content.fileMover(isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } }), file: file, onCompletion: { result in
            if case .success = result { Notices.shared.show("File saved") }
        }, onCancellation: { if let file { try? FileManager.default.removeItem(at: file) } })
    }
}

extension View {
    /// Asks where to put a downloaded file. It is deleted if the answer is nowhere.
    func savesFile(_ file: Binding<URL?>) -> some View { modifier(FileSaver(file: file)) }
}

struct ConfigurationFileView: View {
    @State private var includesSecrets = true
    @State private var isSaving = false
    @State private var saved: URL?
    @State private var isChoosing = false
    @State private var pending: PendingAction?
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                Toggle("Include the password seed", isOn: $includesSecrets)
                Button { save() } label: { HStack { Label("Save to Files", systemImage: "square.and.arrow.down"); if isSaving { Spacer(); ProgressView().controlSize(.small) } } }
                    .disabled(isSaving).requires("config.save")
            } header: { Text("Backup") } footer: {
                Text(includesSecrets ? "Needed to restore on another disk or server. Anyone with this file can read the passwords stored in it." : "Without the seed, stored passwords cannot be restored on another boot disk.")
            }
            Section {
                Button("Restore from File", systemImage: "square.and.arrow.up") { isChoosing = true }.requires("config.upload")
                DestructiveRow("Reset to Defaults", systemImage: "arrow.counterclockwise") {
                    pending = PendingAction(title: "Reset Configuration", target: "reset", requiresName: true,
                                            effects: ["Every setting goes back to what it was when TrueNAS was installed: accounts, shares, network and tasks.",
                                                      "Pools and their data stay, but have to be imported again.", "The server restarts. Its address may change, and this app can no longer sign in."], button: "Reset") {
                        run { try await TrueNASNetworkManager.shared.runJob("config.reset", Data(#"[{"reboot": true}]"#.utf8), title: "Reset configuration") }
                    }
                }
                .requires("config.reset")
            } header: { Text("Replace") } footer: { Text("The server restarts after either of these.") }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Configuration File")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .confirmation($pending)
        .savesFile($saved)
        .background {
            Color.clear.fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { result in
                do {
                    let url = try result.get()
                    let isScoped = url.startAccessingSecurityScopedResource()
                    defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 10_485_760 else { problem = "This file is too large to be a configuration."; return }
                    confirmRestoring(try Data(contentsOf: url), name: url.lastPathComponent)
                } catch { problem = error.localizedDescription }
            }
        }
        .errorAlert($problem)
    }

    private func save() {
        isSaving = true
        Task {
            let name = "truenas-\(SystemSettingsView.today).\(includesSecrets ? "tar" : "db")"
            do { saved = try await TrueNASNetworkManager.shared.downloadFile("config.save", [["secretseed": includesSecrets]], filename: name) }
            catch { problem = error.localizedDescription }
            isSaving = false
        }
    }

    private func confirmRestoring(_ data: Data, name: String) {
        pending = PendingAction(title: "Restore Configuration", target: name,
                                effects: ["Every setting is replaced by the one in the file.", "The server restarts. If the file has other accounts or keys, this app may not be able to sign in."], button: "Restore") {
            run {
                let job = try await TrueNASNetworkManager.shared.upload("config.upload", file: data, filename: name)
                try await JobCenter.shared.follow(job, title: "Restore configuration")
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work(); Notices.shared.show("The server is restarting") } catch { problem = error.localizedDescription }
        }
    }
}

// MARK: - General

extension TrueNASNetworkManager {
    /// Choices the server gives as an object from value to title.
    @MainActor func fetchChoices(_ method: String) async -> [(value: String, title: String)] {
        // "system.general.timezone_choices" becomes "the timezone choices".
        let name = "the " + (method.split(separator: ".").last ?? "").replacing("_", with: " ")
        guard let found = await optional(name, { try await fetchDraft(method) }) else { return [] }
        return found.values.map { ($0.key, $0.value.string ?? $0.key) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }
}

struct WebInterfaceForm: View {
    @State private var draft = Draft()
    @State private var original: Draft?
    @State private var certificates: [(id: Int64, title: String)] = []
    @State private var v4: [(value: String, title: String)] = []
    @State private var v6: [(value: String, title: String)] = []
    @State private var problem: String?
    private static let connection: Set = ["ui_port", "ui_httpsport", "ui_address", "ui_v6address", "ui_certificate", "ui_httpsprotocols", "ui_allowlist", "ui_httpsredirect"]

    private var changes: Draft { original.map { draft.changes(from: $0) } ?? Draft() }
    private var isRisky: Bool { !Self.connection.isDisjoint(with: changes.values.keys) }

    var body: some View {
        ServerForm(title: "Web Interface", submitLabel: "Save", shownFields: ["ui_port", "ui_httpsport", "ui_certificate", "ui_allowlist"], canSubmit: !changes.isEmpty, isLong: true) {
            var sent = changes
            guard isRisky else {
                try await TrueNASNetworkManager.shared.updateConfig("system.general.update", sent)
                Notices.shared.show("Settings saved")
                return
            }
            sent["rollback_timeout"] = .int(60)
            sent["ui_restart_delay"] = .int(3)
            try await TrueNASNetworkManager.shared.updateConfig("system.general.update", sent)
            Task { await Self.keepIfReachable() }
        } fields: { errors in
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
            else if original == nil { Section { ProgressView() } }
            else {
                Section {
                    ReferencePicker(title: "Certificate", key: "ui_certificate", draft: $draft, options: certificates)
                    NumberSetting(title: "HTTPS port", key: "ui_httpsport", draft: $draft, errors: errors, prompt: "443")
                    NumberSetting(title: "HTTP port", key: "ui_port", draft: $draft, errors: errors, prompt: "80")
                    Toggle("Send HTTP visitors to HTTPS", isOn: $draft.bool("ui_httpsredirect"))
                }
                Section("TLS Versions") { ChoiceToggles(choices: ["TLSv1", "TLSv1.1", "TLSv1.2", "TLSv1.3"].map { ($0, $0) }, chosen: $draft.strings("ui_httpsprotocols")) }
                Section("Listen on") {
                    ChoiceToggles(choices: v4, chosen: $draft.strings("ui_address"))
                    ChoiceToggles(choices: v6, chosen: $draft.strings("ui_v6address"))
                }
                StringListSection(title: "Allowed Networks", prompt: "192.0.2.0/24", footer: draft.strings("ui_allowlist").isEmpty ? "Everyone may connect." : "Nobody else may connect. Leave out your own network, and this app is locked out.", items: $draft.strings("ui_allowlist"))
                Section { Toggle("Show console messages", isOn: $draft.bool("ui_consolemsg")) }
                if isRisky {
                    Section { Text("This app uses the same address. The server undoes the change after a minute unless the app can still reach it. If you change the port, change it in App Settings right after saving.").font(.callout).foregroundStyle(.orange) }
                }
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            do {
                var loaded = try await network.fetchDraft("system.general.config")
                // 25.10 sends the whole certificate, but takes its number.
                if let certificate = loaded["ui_certificate"].object { loaded["ui_certificate"] = certificate["id"] ?? .null }
                draft = loaded
                original = loaded
            } catch { problem = error.localizedDescription }
            certificates = await network.fetchChoices("system.general.ui_certificate_choices").compactMap { choice in Int64(choice.value).map { ($0, choice.title) } }
            v4 = await network.fetchChoices("system.general.ui_address_choices")
            v6 = await network.fetchChoices("system.general.ui_v6address_choices")
        }
    }

    /// Reaching the server after its web server restarted proves the change works.
    private static func keepIfReachable() async {
        let network = TrueNASNetworkManager.shared
        let deadline = ContinuousClock.now + .seconds(55)
        try? await Task.sleep(for: .seconds(DemoServer.isEnabled ? 1 : 8))
        while ContinuousClock.now < deadline {
            do {
                try await network.send("system.general.checkin", [])
                Notices.shared.show("The new settings work and are kept")
                return
            } catch { try? await Task.sleep(for: .seconds(3)) }
        }
        Notices.shared.show("The app could not reach the server, which now undoes the change")
    }
}

struct PlaceForm: View {
    @State private var zones: [String] = []
    @State private var keyboards: [(value: String, title: String)] = []
    var body: some View {
        ConfigForm(title: "Region and Usage", service: "system.general", shownFields: ["timezone", "kbdmap"]) { $draft, _ in
            Section {
                NamePicker(title: "Time zone", names: zones, name: $draft.text("timezone")).pickerStyle(.navigationLink)
                Picker("Console keyboard", selection: $draft.text("kbdmap")) {
                    if !keyboards.contains(where: { $0.value == draft.text("kbdmap") }) { Text(draft.text("kbdmap")).tag(draft.text("kbdmap")) }
                    ForEach(keyboards, id: \.value) { Text($0.title).tag($0.value) }
                }
                .pickerStyle(.navigationLink)
            } footer: { Text("Scheduled tasks follow the time zone.") }
            Section { Toggle("Send usage statistics to TrueNAS", isOn: $draft.bool("usage_collection")) }
        }
        .task {
            zones = await TrueNASNetworkManager.shared.fetchChoices("system.general.timezone_choices").map(\.value)
            keyboards = await TrueNASNetworkManager.shared.fetchChoices("system.general.kbdmap_choices")
        }
    }
}

extension ObjectType {
    static let ntpServer = ObjectType(
        service: "system.ntpserver", name: "Time Server", plural: "Time Servers", icon: "clock.arrow.2.circlepath",
        explanation: "Where the server gets the time. Directory services and two-factor codes need it to be right.", shownFields: ["address", "minpoll", "maxpoll"],
        blank: Draft(["address": .string(""), "iburst": .bool(true), "burst": .bool(false), "prefer": .bool(false), "minpoll": .int(6), "maxpoll": .int(10), "force": .bool(false)]),
        title: { $0.text("address") }, detail: { $0.bool("prefer") ? "Preferred" : "" }, isValid: { !$0.text("address").isEmpty },
        deletionEffects: { _ in ["The server no longer asks it for the time."] })
}

struct NTPFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            TextSetting(title: "Address", key: "address", draft: $draft, errors: errors, prompt: "pool.ntp.org")
            Toggle("Preferred", isOn: $draft.bool("prefer"))
        }
        Section {
            Toggle("Several requests at first (iburst)", isOn: $draft.bool("iburst"))
            Toggle("Several requests each time (burst)", isOn: $draft.bool("burst"))
            NumberSetting(title: "Shortest wait", key: "minpoll", draft: $draft, errors: errors)
            NumberSetting(title: "Longest wait", key: "maxpoll", draft: $draft, errors: errors)
        } footer: { Text("Waits are powers of two, in seconds: 6 is 64 seconds.") }
        Section { Toggle("Save even if it does not answer", isOn: $draft.bool("force")) }
    }
}
