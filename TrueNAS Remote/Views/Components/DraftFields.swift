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
        .sheet(isPresented: $isBrowsing) { FolderPicker(path: $path) }
    }
}

private struct FolderPicker: View {
    @Binding var path: String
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
                if let problem { Text(problem).foregroundStyle(.red) }
                else if folders == nil { ProgressView() }
                else if folders?.isEmpty == true { Text("No folders inside").foregroundStyle(.secondary) }
            }
            .navigationTitle((here as NSString).lastPathComponent)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    // "/mnt" itself is not on a pool.
                    Button("Choose") { path = here; dismiss() }.disabled(here == "/mnt")
                }
            }
            .task(id: here) {
                folders = nil
                problem = nil
                do { folders = try await TrueNASNetworkManager.shared.fetchFolders(in: here) }
                catch is CancellationError {}
                catch { problem = error.localizedDescription }
            }
        }
        .onAppear { if path.hasPrefix("/mnt/") { here = path } }
    }
}

extension TrueNASNetworkManager {
    func fetchFolders(in path: String) async throws -> [String] {
        struct Entry: Decodable { let name: String }
        let params = try JSONSerialization.data(withJSONObject: [path, [["type", "=", "DIRECTORY"]], ["order_by": ["name"]]] as [Any])
        return try await call(method: "filesystem.listdir", params: params, as: [Entry].self).map(\.name)
    }
}
