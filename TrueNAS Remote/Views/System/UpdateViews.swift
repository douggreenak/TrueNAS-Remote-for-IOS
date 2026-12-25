import SwiftUI

/// Installing a new version of TrueNAS, and the restart that puts it to use.
struct UpdatePage: View {
    @Environment(DashboardViewModel.self) private var dashboard
    @State private var versions: [Version] = []
    @State private var settings: Draft?
    @State private var profiles: [String: Draft] = [:]
    @State private var installing: Version?
    @State private var isRestarting = false
    @State private var isInstalled = false
    @State private var failures = LoadFailures()
    @State private var problem: String?

    struct Version: Identifiable {
        let train: String
        let details: Draft
        var name: String { details.text("version") }
        var id: String { train + name }
        var notes: String { details.text("release_notes") }
        var notesPage: URL? { URL(string: details.text("release_notes_url")).flatMap { $0.scheme == "https" ? $0 : nil } }
    }

    var body: some View {
        List {
            Section("Current Installation") {
                LabeledContent("Version", value: dashboard.systemInfo.version)
                if let settings, let profile = profiles[settings.text("profile")] { LabeledContent("Updates for", value: profile.text("name")) }
            }
            if isInstalled {
                Section {
                    row("checkmark.circle.fill", .green, "Installed", "The new version is used after a restart.")
                    Button("Restart Now", systemImage: "arrow.clockwise") { isRestarting = true }.requires("system.reboot")
                }
            }
            Section("Available") {
                switch dashboard.update {
                case .unknown: HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Checking for updates…").foregroundStyle(.secondary) }
                case .current: row("checkmark.circle.fill", .green, "Up to date", "No updates available")
                case .available(let version): row("arrow.up.circle.fill", .blue, "Update Available", version)
                case .failed(let reason):
                    row("exclamationmark.triangle.fill", .orange, "Could not check for updates", reason)
                    Button("Try Again") { Task { await load(force: true) } }
                }
                ForEach(versions) { version in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(version.name).font(.body.weight(.medium))
                        if !version.notes.isEmpty { Text(Self.styled(version.notes)).font(.callout).foregroundStyle(.secondary).lineLimit(8) }
                    }
                    if let page = version.notesPage { Link(destination: page) { Label("Release Notes", systemImage: "doc.text") } }
                    Button("Install \(version.name)", systemImage: "arrow.down.circle") { installing = version }.requires("update.run")
                }
            }
            if let settings {
                Section {
                    Toggle("Check every day", isOn: Binding(get: { settings.bool("autocheck") }, set: { save("autocheck", .bool($0)) })).requires("update.update")
                    if !profiles.isEmpty {
                        Picker("Kind of updates", selection: Binding(get: { settings.text("profile") }, set: { save("profile", .string($0)) })) {
                            ForEach(profiles.keys.sorted(), id: \.self) { key in
                                if profiles[key]?.bool("available") == true || key == settings.text("profile") { Text(profiles[key]?.text("name") ?? key).tag(key) }
                            }
                        }
                        .requires("update.update")
                    }
                } footer: { if let profile = profiles[settings.text("profile")] { Text(profile.text("description")) } }
            }
        }
        .listStyle(.insetGrouped)
        .sheet(item: $installing) { version in InstallForm(version: version) { isInstalled = true } }
        .background { Color.clear.sheet(isPresented: $isRestarting) { PowerForm(action: .restart, reason: "System update") } }
        .errorAlert($problem)
        .loadFailures(failures)
        .task { await load(force: false) }
        .refreshable { await load(force: true) }
    }

    static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private func load(force: Bool) async {
        await dashboard.checkForUpdate(force: force)
        let network = TrueNASNetworkManager.shared
        settings = failures.extra("the update settings", await attempt { try await network.fetchDraft("update.config") })
        profiles = failures.extra("the kinds of updates", await attempt { try await network.call(method: "update.profile_choices", as: [String: Draft].self) }) ?? [:]
        let found = failures.extra("the available versions", await attempt { try await network.call(method: "update.available_versions", as: [Draft].self) }) ?? []
        versions = found.compactMap { entry in entry["version"].object.map { Version(train: entry.text("train"), details: Draft($0)) } }
    }

    private func save(_ key: String, _ value: JSONValue) {
        Task {
            do {
                try await TrueNASNetworkManager.shared.updateConfig("update.update", Draft([key: value]))
                await load(force: key == "profile")
            } catch { problem = error.localizedDescription }
        }
    }

    private func row(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).font(.title2)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline); Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 4)
    }
}

private struct InstallForm: View {
    let version: UpdatePage.Version
    let installed: () -> Void
    @State private var restarts = false
    @State private var hasBackup = false

    var body: some View {
        ServerForm(title: "Install \(version.name)", submitLabel: "Install", shownFields: [], canSubmit: hasBackup, isLong: true) {
            let options: [String: Any] = ["train": version.train, "version": version.name, "reboot": restarts]
            let restarts = restarts, installed = installed
            try await JobCenter.shared.launch("update.run", JSONSerialization.data(withJSONObject: [options]), title: "Install \(version.name)", succeeded: { if !restarts { installed() } })
        } fields: { _ in
            Section {
                Text("The server downloads the new version and installs it beside the current one. You can go back by activating the current one under Boot Environments.")
            }
            Section {
                Toggle("Restart when done", isOn: $restarts)
            } footer: { Text(restarts ? "Shares, apps and virtual machines stop during the restart." : "The new version is used after the next restart.") }
            Section {
                Toggle("I have a backup of the configuration", isOn: $hasBackup)
            } footer: { Text("Save one under System, Settings, Configuration File.") }
            if !version.notes.isEmpty { Section("What Is New") { Text(UpdatePage.styled(version.notes)).font(.callout) } }
        }
    }
}

// MARK: - Restart and shut down

struct PowerForm: View {
    enum Action: String, Identifiable { case restart, shutDown; var id: String { rawValue } }
    let action: Action
    @State var reason = ""

    var body: some View {
        let isRestart = action == .restart
        ServerForm(title: isRestart ? "Restart Server" : "Shut Down Server", submitLabel: isRestart ? "Restart" : "Shut Down", shownFields: [],
                   canSubmit: !reason.trimmingCharacters(in: .whitespaces).isEmpty) {
            try await TrueNASNetworkManager.shared.send(isRestart ? "system.reboot" : "system.shutdown", [reason.trimmingCharacters(in: .whitespaces)])
            Notices.shared.show(isRestart ? "The server is restarting" : "The server is shutting down")
        } fields: { _ in
            Section {
                TextField("Reason", text: $reason)
            } footer: { Text("Kept in the server’s audit log.") }
            Section {
                Label("Shares, apps, containers and virtual machines stop.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                if !isRestart { Label("This app cannot turn the server on again.", systemImage: "power").foregroundStyle(.orange) }
            }
        }
    }
}
