import SwiftUI

struct SettingsView: View {
    @Environment(SettingsViewModel.self) private var vm
    @State private var showAddServer    = false
    @State private var notificationsRefused = false
    @State private var serverToEdit: SettingsViewModel.ServerProfile? = nil

    var body: some View {
        Form {
            serversSection
            pollingSection
            notificationsSection
            appearanceSection
            customisationSection
            dashboardCardsSection
            aboutSection
        }
        .navigationTitle("App Settings")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listSectionSpacing(.compact)
        // Only persist non-credential settings on dismiss; server credentials are
        // managed exclusively through ServerEditSheet and the server-management methods.
        .onDisappear { vm.save(configure: false) }
        .sheet(isPresented: $showAddServer) {
            ServerEditSheet(mode: .add) { profile in
                vm.addServer(profile)
                if vm.servers.count == 1 {
                    vm.switchToServer(profile)
                }
            }
            .connectionPrompts()
        }
        .sheet(item: $serverToEdit) { server in
            ServerEditSheet(mode: .edit(server)) { updated in
                vm.updateServer(updated)
                serverToEdit = nil
            }
            .connectionPrompts()
        }
    }

    // MARK: - Servers

    private var serversSection: some View {
        Section {
            ForEach(vm.servers) { server in
                // Two-zone row: left area switches the active server; ⓘ opens the edit sheet.
                HStack(spacing: 0) {
                    Button {
                        Haptics.selection()
                        vm.switchToServer(server)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "server.rack")
                                .foregroundStyle(server.id == vm.activeServerID ? Color.accentColor : .secondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.displayName)
                                    .foregroundStyle(.primary)
                                    .fontWeight(server.id == vm.activeServerID ? .semibold : .regular)
                                if !server.hostURL.isEmpty {
                                    Text(server.hostURL)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if server.id == vm.activeServerID {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider()
                        .frame(height: 28)
                        .padding(.horizontal, 10)

                    // ⓘ — opens the edit / credential sheet
                    Button {
                        serverToEdit = server
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 20))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 34, height: 44)
                    }
                    .buttonStyle(.plain)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        vm.deleteServer(id: server.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button { serverToEdit = server } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    .tint(.blue)
                }
                .contextMenu {
                    if server.id != vm.activeServerID {
                        Button {
                            Haptics.selection()
                            vm.switchToServer(server)
                        } label: {
                            Label("Connect", systemImage: "bolt.fill")
                        }
                        Divider()
                    }
                    Button { serverToEdit = server } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    Divider()
                    Button(role: .destructive) {
                        vm.deleteServer(id: server.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
            Button {
                showAddServer = true
            } label: {
                Label("Add Server", systemImage: "plus.circle.fill")
                    .foregroundStyle(Color.accentColor)
            }
        } header: {
            Text("Servers")
        } footer: {
            if vm.servers.isEmpty {
                Text("Tap Add Server to configure your TrueNAS connection.")
            } else {
                Text("Tap a server to connect. Tap ⓘ or swipe left to edit credentials or delete.")
            }
        }
    }

    // MARK: - Polling

    private var pollingSection: some View {
        Section {
            @Bindable var bvm = vm
            Picker("Auto-Refresh", selection: $bvm.refreshInterval) {
                ForEach(SettingsViewModel.refreshOptions, id: \.seconds) { opt in
                    Text(opt.label).tag(opt.seconds)
                }
            }
        } header: {
            Text("Refresh")
        } footer: {
            Text("How often the page you are on updates itself. With \"Never\", pull down to refresh.")
        }
    }

    // MARK: - Notifications

    private var notificationsSection: some View {
        Section {
            Toggle("New Alerts", isOn: Binding(get: { vm.alertNotifications }, set: { on in
                vm.alertNotifications = on
                notificationsRefused = false
                guard on else { return }
                Task {
                    guard await AlertNotifier.requestPermission() == false else { return }
                    vm.alertNotifications = false
                    notificationsRefused = true
                }
            }))
        } header: {
            Text("Notifications")
        } footer: {
            if notificationsRefused {
                Text("Notifications are turned off for this app. Allow them in the iPhone\u{2019}s Settings app first.").foregroundStyle(.red)
            } else {
                Text("The app checks the active server when iOS lets it, so a notification can come hours late. It must be able to reach the server from where you are, and cannot check a server that asks for a sign-in code. For urgent alerts, also set up email or another alert service on the server.")
            }
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Section {
            @Bindable var bvm = vm
            VStack(alignment: .leading, spacing: 10) {
                Text("Accent Color").font(.subheadline)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5),
                    spacing: 10
                ) {
                    ForEach(SettingsViewModel.AccentColorOption.allCases) { option in
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                bvm.accentColorOption = option
                                vm.save(configure: false)   // persist colour; no need to reconnect
                            }
                        } label: {
                            ZStack {
                                Circle().fill(option.color).frame(width: 36, height: 36)
                                if bvm.accentColorOption == option {
                                    Image(systemName: "checkmark")
                                        .font(.caption.bold()).foregroundStyle(.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 4)

            Picker("Temperature", selection: Bindable(vm).temperatureUnit) {
                ForEach(SettingsViewModel.TemperatureUnit.allCases) { unit in
                    Text(unit.label).tag(unit)
                }
            }
        } header: {
            Text("Appearance")
        } footer: {
            Text("Accent color applies app-wide immediately. Temperature unit is used wherever temperatures are shown.")
        }
    }

    // MARK: - Customisation

    private var customisationSection: some View {
        Section {
            @Bindable var bvm = vm
            Toggle("Haptic Feedback", isOn: $bvm.hapticsEnabled)
            Toggle("Compact Mode",    isOn: $bvm.compactMode)
        } header: {
            Text("Customization")
        } footer: {
            Text("Haptic feedback provides tactile responses for actions like toggles. Compact mode reduces row padding throughout the app.")
        }
    }

    // MARK: - Dashboard Cards

    private var dashboardCardsSection: some View {
        Section {
            NavigationLink { DashboardCardsEditor() } label: {
                Label("Dashboard Cards", systemImage: "rectangle.grid.1x2")
            }
        } footer: {
            Text("Choose which cards the Dashboard shows, and their order.")
        }
    }

    // MARK: - About

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "—") (\(info?["CFBundleVersion"] as? String ?? "—"))"
    }()

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("App Version", value: Self.version)
            LabeledContent("Compatible", value: "TrueNAS 25.10 and later")
        }
    }
}

// MARK: - Server Edit / Add Sheet

struct ServerEditSheet: View {
    enum Mode {
        case add
        case edit(SettingsViewModel.ServerProfile)
    }

    let mode: Mode
    let onSave: (SettingsViewModel.ServerProfile) -> Void

    @Environment(SettingsViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss

    @State private var profile    = SettingsViewModel.ServerProfile()
    @State private var testStatus: SettingsViewModel.ConnectionStatus = .untested
    @State private var isTesting  = false

    var isAdd: Bool { if case .add = mode { return true }; return false }

    init(mode: Mode, onSave: @escaping (SettingsViewModel.ServerProfile) -> Void) {
        self.mode   = mode
        self.onSave = onSave
        if case .edit(let profile) = mode {
            _profile = State(initialValue: profile)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                // ── Server Details ──────────────────────────────────────
                Section {
                    TextField("Display Name (optional)", text: $profile.name)
                        .autocorrectionDisabled()
                    TextField("Server URL",
                              text: $profile.hostURL,
                              prompt: Text("https://192.168.1.100"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                } header: {
                    Text("Server Details")
                } footer: {
                    Text("Display name is optional — the URL is used as the label if left blank.")
                }

                Section {
                    SignInFields(profile: $profile)
                } header: {
                    Text("Sign In")
                } footer: {
                    Text(profile.usesPassword
                         ? "The password is kept in this device's Keychain. If the account uses two-factor authentication, the app asks for a code when it signs in."
                         : "The API key is kept in this device's Keychain.")
                }

                // ── Test Connection ─────────────────────────────────────
                Section {
                    Button {
                        guard !isTesting else { return }
                        isTesting = true
                        testStatus = .testing
                        Task {
                            testStatus = await vm.testServerConnection(profile)
                            isTesting = false
                        }
                    } label: {
                        HStack {
                            Text("Test Connection")
                            Spacer()
                            testStatusView
                        }
                    }
                    .disabled(!profile.canConnect || isTesting)
                } header: {
                    Text("Connection")
                } footer: {
                    if case .failure(let msg) = testStatus {
                        Text(msg).foregroundStyle(.red)
                    }
                }

                // ── Set as Active ───────────────────────────────────────
                if case .edit = mode, profile.id != vm.activeServerID {
                    Section {
                        Button {
                            vm.updateServer(profile)
                            vm.switchToServer(profile)
                            dismiss()
                        } label: {
                            Label("Connect to This Server", systemImage: "bolt.fill")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .tint(Color.accentColor)
                        .disabled(profile.hostURL.trimmingCharacters(in: .whitespaces).isEmpty)
                    } footer: {
                        Text("Saves changes and switches the app to use this server.")
                    }
                }

                // ── API Key Setup ───────────────────────────────────────
                if !profile.usesPassword { Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("To generate a TrueNAS API key:")
                            .font(.subheadline).fontWeight(.medium)
                        Group {
                            Text("1. Open your TrueNAS web interface")
                            Text("2. Go to Credentials → API Keys")
                            Text("3. Tap Add and give the key a name")
                            Text("4. Copy the generated key and paste it in the API Key field above")
                        }
                        .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)

                    if !profile.hostURL.isEmpty,
                       let url = URL(string: profile.hostURL.hasSuffix("/")
                           ? profile.hostURL + "ui/apikeys"
                           : profile.hostURL + "/ui/apikeys") {
                        Link(destination: url) {
                            Label("Open API Keys Page in Browser", systemImage: "key.fill")
                        }
                    }
                } header: {
                    Text("API Key Setup")
                } }
            }
            .onChange(of: profile) { _, _ in testStatus = .untested }
            .navigationTitle(isAdd ? "Add Server" : "Edit Server")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(profile)
                        dismiss()
                    }
                    .disabled(profile.hostURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    @ViewBuilder private var testStatusView: some View {
        switch testStatus {
        case .untested:
            EmptyView()
        case .testing:
            ProgressView().controlSize(.small)
        case .success:
            InlineLabel("Connected", systemImage: "checkmark.circle.fill")
                .font(.caption.bold()).foregroundStyle(.green)
        case .failure:
            InlineLabel("Failed", systemImage: "xmark.circle.fill")
                .font(.caption.bold()).foregroundStyle(.red)
        }
    }
}

/// Chooses between an API key and a password, with the fields for either.
struct SignInFields: View {
    @Binding var profile: SettingsViewModel.ServerProfile

    var body: some View {
        Picker("Sign in with", selection: $profile.usesPassword) {
            Text("API Key").tag(false)
            Text("Password").tag(true)
        }
        .pickerStyle(.segmented)
        if profile.usesPassword {
            TextField("Username", text: $profile.username)
                .textContentType(.username)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            SecureField("Password", text: $profile.password)
                .textContentType(.password)
        } else {
            SecureField("API Key", text: $profile.apiKey)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        }
    }
}

#Preview {
    NavigationStack {
        SettingsView()
            .environment(SettingsViewModel())
    }
}
