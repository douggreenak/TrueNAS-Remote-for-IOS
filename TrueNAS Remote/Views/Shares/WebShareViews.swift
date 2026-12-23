import SwiftUI

extension ObjectType {
    static let webShare = ObjectType(
        service: "sharing.webshare", name: "WebShare", plural: "WebShares", icon: "globe",
        explanation: "Folders people can open in a web browser.", shownFields: ["name", "path", "is_home_base"],
        blank: Draft(["name": .string(""), "path": .string(""), "enabled": .bool(true), "is_home_base": .bool(false)]),
        title: { $0.text("name") },
        detail: { share in
            [share.text("path"), share.bool("locked") ? "locked" : share.bool("enabled") ? "" : "disabled", share.bool("is_home_base") ? "home folders" : ""]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        },
        isValid: { !$0.text("name").isEmpty && $0.text("path").hasPrefix("/mnt/") },
        deletionEffects: { _ in ["People can no longer open it in a browser. The files stay."] })
}

struct WebShareFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "path", errors: errors) { FolderField(title: "/mnt/pool/folder", path: $draft.text("path")) }
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        }
        Section {
            ValidatedField(key: "is_home_base", errors: errors) { Toggle("Holds home folders", isOn: $draft.bool("is_home_base")) }
        } footer: { Text("Each person gets a folder of their own inside. Only one WebShare can do this.") }
    }
}

struct WebShareServiceForm: View {
    var body: some View {
        ConfigForm(title: "WebShare Settings", service: "webshare", shownFields: ["search", "passkey"]) { $draft, errors in
            Section {
                ValidatedField(key: "search", errors: errors) { Toggle("Search inside shares", isOn: $draft.bool("search")) }
                ValidatedField(key: "passkey", errors: errors) {
                    Picker("Passkeys", selection: $draft.text("passkey")) {
                        Text("Off").tag("DISABLED"); Text("Allowed").tag("ENABLED"); Text("Required").tag("REQUIRED")
                    }
                }
            }
            StringListSection(title: "Directory Groups", prompt: "Group", footer: "Groups from your directory service whose members may sign in.",
                              items: $draft.strings("groups"))
            Section {
                Toggle("Let AI assistants connect (MCP)", isOn: $draft.bool("mcp_enabled"))
                if draft.bool("mcp_enabled") { Toggle("Let them change files", isOn: $draft.bool("mcp_allow_write")) }
            }
            if draft.bool("mcp_enabled") {
                StringListSection(title: "Groups Allowed to Use Assistants", prompt: "Group", footer: "At least one is needed.",
                                  items: $draft.strings("mcp_allowed_groups"))
            }
            BindAddressSection(service: "webshare", draft: $draft)
        }
    }
}

/// Finds files by name in the server's search index.
struct FileSearchView: View {
    @State private var folder = "/mnt"
    @State private var name = ""
    @State private var found: [Draft]?
    @State private var problem: String?
    @State private var isSearching = false

    var body: some View {
        List {
            Section {
                TextField("Part of a file name", text: $name)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search).onSubmit(search)
                    .accessibilityIdentifier("fileName")
                FolderField(title: "/mnt", path: $folder)
                Button("Search", systemImage: "magnifyingglass", action: search).disabled(isSearching || name.trimmingCharacters(in: .whitespaces).isEmpty)
            } footer: { Text("Covers WebShares with search on, and SMB shares with Spotlight.") }
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
            if isSearching { Section { ProgressView() } }
            else if let found {
                Section(found.count == 100 ? "First 100 Matches" : "\(found.count) Found") {
                    ForEach(found, id: \.["path"].string) { file in
                        VStack(alignment: .leading, spacing: 3) {
                            Label { Text(file.text("name")) } icon: { Image(systemName: file.text("type") == "DIRECTORY" ? "folder" : "doc") }
                            Text(file.text("path")).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            if let size = file["size"].int, file.text("type") != "DIRECTORY" {
                                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .binary)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle("Find Files")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
    }

    private func search() {
        let text = name.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        isSearching = true
        problem = nil
        Task {
            defer { isSearching = false }
            do { found = try await TrueNASNetworkManager.shared.findFiles(named: text, in: folder) }
            catch { found = nil; problem = error.localizedDescription }
        }
    }
}

extension TrueNASNetworkManager {
    func findFiles(named name: String, in folder: String) async throws -> [Draft] {
        // The server does not search all of /mnt at once, so ask for each pool.
        let folder = folder.count > 1 && folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        let folders = folder.isEmpty || folder == "/mnt" ? try await fetchPools().map { "/mnt/\($0.name)" } : [folder]
        var found: [Draft] = []
        for folder in folders {
            let query: [String: Any] = ["path": folder, "recursive": true, "query-filters": [["name", "rin", name]], "query-options": ["limit": 100]]
            found += try await call(method: "truesearch.query", params: JSONSerialization.data(withJSONObject: [query]), as: [Draft].self)
        }
        var seen = Set<String>()
        return Array(found.filter { seen.insert($0.text("path")).inserted }.prefix(100))
    }
}
