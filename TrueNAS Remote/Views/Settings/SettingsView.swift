import SwiftUI

struct SettingsView: View {
    @Environment(SettingsViewModel.self) private var viewModel
    @State private var showAddServer    = false
    @State private var serverToEdit: SettingsViewModel.ServerProfile? = nil

    var body: some View {
        let vm = viewModel
        Form {
            // ── Servers ───────────────────────────────────────────────
            Section {
                ForEach(vm.servers) { server in
                    Button {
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
                                    .font(.body)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { vm.deleteServer(id: server.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button { serverToEdit = server } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        Button { vm.switchToServer(server) } label: {
                            Label("Connect", systemImage: "bolt.fill")
                        }
                        Button { serverToEdit = server } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        Divider()
                        Button(role: .destructive) { vm.deleteServer(id: server.id) } label: {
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
                Text("Tap a server to switch to it. Changes to connection credentials apply to the currently active server.")
            }

            // ── Connection ────────────────────────────────────────────
            Section {
                @Bindable var bvm = vm
                TextField("Server URL",
                           text: $bvm.hostURL,
                           prompt: Text("https://192.168.1.100"))
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                SecureField("API Key", text: $bvm.apiKey)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                Button {
                    Task { await vm.testConnection() }
                } label: {
                    HStack {
                        Text("Test Connection")
                        Spacer()
                        statusView(vm.connectionStatus)
                    }
                }
            } header: {
                HStack {
                    Text("Connection")
                    Spacer()
                    if let name = vm.activeServer?.displayName {
                        Text(name)
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    }
                }
            } footer: {
                Text("Credentials are stored securely in the system Keychain. The app always connects via encrypted WebSocket (WSS).")
            }

            // ── API Key Setup ─────────────────────────────────────────
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("To generate a TrueNAS API key:")
                        .font(.subheadline).fontWeight(.medium)
                    Group {
                        Text("1. Open your TrueNAS web interface")
                        Text("2. Go to Credentials → API Keys")
                        Text("3. Tap Add and give the key a name")
                        Text("4. Copy the generated key and paste it in the API Key field above")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)

                if !vm.hostURL.isEmpty,
                   let apiKeysURL = URL(string: vm.hostURL.hasSuffix("/")
                       ? vm.hostURL + "ui/apikeys"
                       : vm.hostURL + "/ui/apikeys") {
                    Link(destination: apiKeysURL) {
                        Label("Open API Keys Page in Browser", systemImage: "key.fill")
                    }
                }
            } header: {
                Text("API Key Setup")
            }

            // ── Polling ───────────────────────────────────────────────
            Section {
                @Bindable var bvm = vm
                Picker("Auto-Refresh", selection: $bvm.refreshInterval) {
                    ForEach(SettingsViewModel.refreshOptions, id: \.seconds) { opt in
                        Text(opt.label).tag(opt.seconds)
                    }
                }
            } header: {
                Text("Polling")
            } footer: {
                Text("How often the app re-fetches data while a tab is visible. Choose \"Never\" to refresh manually only.")
            }

            // ── Appearance ────────────────────────────────────────────
            Section {
                @Bindable var bvm = vm

                VStack(alignment: .leading, spacing: 10) {
                    Text("Accent Color")
                        .font(.subheadline)
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5),
                        spacing: 10
                    ) {
                        ForEach(SettingsViewModel.AccentColorOption.allCases) { option in
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    bvm.accentColorOption = option
                                    vm.save()
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(option.color)
                                        .frame(width: 36, height: 36)
                                    if bvm.accentColorOption == option {
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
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

            // ── Customisation ─────────────────────────────────────────
            Section {
                @Bindable var bvm = vm
                Toggle("Haptic Feedback", isOn: $bvm.hapticsEnabled)
                Toggle("Compact Mode",    isOn: $bvm.compactMode)
            } header: {
                Text("Customisation")
            } footer: {
                Text("Haptic feedback provides tactile responses for actions like toggles. Compact mode reduces row padding throughout the app.")
            }

            // ── Dashboard Cards ───────────────────────────────────────
            Section {
                @Bindable var bvm = vm
                Toggle("Alert Banner",       isOn: $bvm.showAlertBanner)
                Toggle("Pool Health",        isOn: $bvm.showPoolHealthCard)
                Toggle("Network Sparkline",  isOn: $bvm.showNetworkCard)
                Toggle("Temperature",        isOn: $bvm.showTemperatureCard)
            } header: {
                Text("Dashboard Cards")
            } footer: {
                Text("Hide sections you don't need to keep the Dashboard focused.")
            }

            // ── About ─────────────────────────────────────────────────
            Section("About") {
                LabeledContent("App Version", value: "1.0.0")
                LabeledContent("Protocol",    value: "WebSocket API (JSON-RPC 2.0)")
                LabeledContent("Compatible",  value: "TrueNAS SCALE 25.x")
            }
        }
        .navigationTitle("Settings")
        .toolbarTitleDisplayMode(.inline)
        .listSectionSpacing(.compact)
        .onDisappear { viewModel.save() }
        .sheet(isPresented: $showAddServer) {
            ServerEditSheet(mode: .add) { profile in
                viewModel.addServer(profile)
                if viewModel.servers.count == 1 {
                    viewModel.switchToServer(profile)
                }
            }
        }
        .sheet(item: $serverToEdit) { server in
            ServerEditSheet(mode: .edit(server)) { updated in
                viewModel.updateServer(updated)
                serverToEdit = nil
            }
        }
    }

    @ViewBuilder
    private func statusView(_ status: SettingsViewModel.ConnectionStatus) -> some View {
        switch status {
        case .untested:
            EmptyView()
        case .testing:
            ProgressView().controlSize(.small)
        case .success:
            Label("Connected", systemImage: "checkmark.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.green)
        case .failure:
            Label("Failed", systemImage: "xmark.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.red)
        }
    }
}

// MARK: - Server Edit Sheet
struct ServerEditSheet: View {
    enum Mode {
        case add
        case edit(SettingsViewModel.ServerProfile)
    }

    let mode: Mode
    let onSave: (SettingsViewModel.ServerProfile) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name    = ""
    @State private var hostURL = ""
    @State private var apiKey  = ""
    @State private var id      = UUID()

    var isAdd: Bool { if case .add = mode { return true }; return false }

    init(mode: Mode, onSave: @escaping (SettingsViewModel.ServerProfile) -> Void) {
        self.mode   = mode
        self.onSave = onSave
        if case .edit(let profile) = mode {
            _name    = State(initialValue: profile.name)
            _hostURL = State(initialValue: profile.hostURL)
            _apiKey  = State(initialValue: profile.apiKey)
            _id      = State(initialValue: profile.id)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Display Name (optional)", text: $name)
                        .autocorrectionDisabled()
                    TextField("Server URL",
                              text: $hostURL,
                              prompt: Text("https://192.168.1.100"))
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("API Key", text: $apiKey)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Server Details")
                } footer: {
                    Text("The display name is optional. If left blank, the server URL will be used as the label.")
                }
            }
            .navigationTitle(isAdd ? "Add Server" : "Edit Server")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let profile = SettingsViewModel.ServerProfile(
                            id: id, name: name, hostURL: hostURL, apiKey: apiKey)
                        onSave(profile)
                        dismiss()
                    }
                    .disabled(hostURL.isEmpty)
                }
            }
        }
    }
}

#Preview {
    SettingsView()
        .environment(SettingsViewModel())
}
