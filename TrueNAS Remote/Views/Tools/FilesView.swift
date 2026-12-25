import SwiftUI
import UniformTypeIdentifiers

nonisolated struct ServerFile: Decodable, Identifiable, Hashable, Sendable {
    let name: String
    let type: String
    let size: Int64?
    let mode: Int?
    let uid: Int?
    let gid: Int?
    let acl: Bool?
    var id: String { name }
    var isFolder: Bool { type == "DIRECTORY" }

    /// "rwxr-x---"
    var permissions: String? {
        mode.map { mode in (0..<9).map { mode >> (8 - $0) & 1 == 1 ? ["r", "w", "x"][$0 % 3] : "-" }.joined() }
    }
}

/// The files on the server's pools.
struct FilesView: View {
    var path = "/mnt"
    @State private var files: [ServerFile] = []
    @State private var failures = LoadFailures()
    @State private var search = ""
    @State private var showsHidden = false
    @State private var isChoosing = false
    @State private var isNaming = false
    @State private var newName = ""
    @State private var transfer: String?
    @State private var saved: URL?
    @State private var details: ServerFile?
    @State private var pending: PendingAction?
    @State private var problem: String?

    private var isRoot: Bool { path == "/mnt" }
    private var shown: [ServerFile] {
        files.filter { (showsHidden || !$0.name.hasPrefix(".")) && (search.isEmpty || $0.name.localizedStandardContains(search)) }
            .sorted { $0.isFolder != $1.isFolder ? $0.isFolder : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ListState(isEmpty: files.isEmpty, failures: failures, sections: ["files"],
                  empty: EmptyText(isRoot ? "No Pools" : "Empty Folder", icon: "folder", detail: isRoot ? "Files are kept on pools." : "Nothing is in this folder."), refresh: load) {
            list
        }
        .safeAreaInset(edge: .top, spacing: 0) { ListSearchBar(text: $search, prompt: "Search this folder") }
        .navigationTitle(isRoot ? "Files" : (path as NSString).lastPathComponent)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("filesystem.get")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                actions
            }
        }
        .sheet(item: $details) { file in
            FileDetails(file: file, path: path + "/" + file.name) { download(file) }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url): confirmUpload(url)
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .background { Color.clear.savesFile($saved) }
        .alert("New Folder", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createFolder() }.disabled(!Self.isName(newName))
        }
        .confirmation($pending)
        .errorAlert($problem)
        .task { await load() }
    }

    private var list: some View {
        List {
            if let transfer { HStack { ProgressView().controlSize(.small); Text(transfer).foregroundStyle(.secondary) } }
            ForEach(shown) { file in
                if file.isFolder {
                    NavigationLink { FilesView(path: path + "/" + file.name) } label: { row(file) }
                } else {
                    Button { details = file } label: { row(file) }
                        .contextMenu { Button("Save to Files", systemImage: "square.and.arrow.down") { download(file) }.requires("filesystem.get") }
                }
            }
            if shown.isEmpty { Text("Nothing to show here").foregroundStyle(.secondary) }
        }
        .tightTop()
    }

    private var actions: some View {
        Menu("Folder Actions", systemImage: "ellipsis") {
            // "/mnt" itself is not on a pool.
            if !isRoot {
                Button("Upload File", systemImage: "square.and.arrow.up") { isChoosing = true }.requires("filesystem.put").disabled(transfer != nil)
                Button("New Folder", systemImage: "folder.badge.plus") { newName = ""; isNaming = true }.requires("filesystem.mkdir")
            }
            Button("Copy Path", systemImage: "doc.on.doc") { UIPasteboard.general.string = path; Notices.shared.show("Path copied") }
            Toggle("Show Hidden Files", isOn: $showsHidden)
        }
    }

    static func isName(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && !name.contains("/") && name != "." && name != ".." && name.utf8.count <= 255
    }

    private func row(_ file: ServerFile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: file.isFolder ? "folder.fill" : file.type == "SYMLINK" ? "arrow.up.forward.square" : "doc").foregroundStyle(file.isFolder ? Color.accentColor : Color.secondary).frame(width: 24)
            Text(file.name).foregroundStyle(Color.primary).lineLimit(2)
            Spacer(minLength: 8)
            if !file.isFolder, let size = file.size { Text(size, format: .byteCount(style: .binary)).font(.caption).foregroundStyle(Color.secondary) }
        }
    }

    private func load() async {
        let result = await attempt { try await TrueNASNetworkManager.shared.call(method: "filesystem.listdir", params: JSONSerialization.data(withJSONObject: [path]), as: [ServerFile].self) }
        if let value = failures.value("files", result) { files = value }
    }

    private func createFolder() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        Task {
            do { try await TrueNASNetworkManager.shared.send("filesystem.mkdir", [["path": path + "/" + name]]) } catch { problem = error.localizedDescription }
            await load()
        }
    }

    private func download(_ file: ServerFile) {
        guard transfer == nil else { return }
        transfer = "Downloading \(file.name)"
        Task {
            do { saved = try await TrueNASNetworkManager.shared.downloadFile("filesystem.get", [path + "/" + file.name], filename: file.name) } catch { problem = error.localizedDescription }
            transfer = nil
        }
    }

    private func confirmUpload(_ url: URL) {
        let name = url.lastPathComponent
        guard let old = files.first(where: { $0.name == name }) else { upload(url); return }
        if old.isFolder { problem = "A folder is already called \(name)."; return }
        pending = PendingAction(title: "Replace File", target: name, effects: ["The file on the server is overwritten and cannot be recovered, except from a snapshot."], button: "Replace") { upload(url) }
    }

    private func upload(_ url: URL) {
        let name = url.lastPathComponent, target = path + "/" + name
        transfer = "Uploading \(name)"
        Task {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() }; transfer = nil }
            do {
                let id = try await TrueNASNetworkManager.shared.uploadFile("filesystem.put", [target], file: url)
                try await JobCenter.shared.follow(id, title: "Upload \(name)")
                Notices.shared.show("\(name) uploaded")
            } catch { problem = error.localizedDescription }
            await load()
        }
    }
}

private struct FileDetails: View {
    let file: ServerFile
    let path: String
    let download: () -> Void
    @State private var stat: Draft?
    @State private var failures = LoadFailures()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let size = file.size { LabeledContent("Size") { Text(size, format: .byteCount(style: .binary)) } }
                    if let stat {
                        if let time = stat["mtime"].double ?? stat["mtime"].int.map(Double.init) { LabeledContent("Changed", value: Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .shortened)) }
                        LabeledContent("Owner", value: "\(stat["user"].string ?? stat.text("uid")), \(stat["group"].string ?? stat.text("gid"))")
                    }
                    if let permissions = file.permissions { LabeledContent("Permissions") { Text(permissions + (file.acl == true ? "+" : "")).monospaced() } }
                }
                Section("Path") { Text(path).font(.callout.monospaced()).textSelection(.enabled) }
                Section { Button("Save to Files", systemImage: "square.and.arrow.down") { dismiss(); download() }.requires("filesystem.get") }
            }
            .tightTop()
            .navigationTitle(file.name)
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .loadFailures(failures)
        }
        .presentationDetents([.medium, .large])
        .task {
            stat = failures.extra("its owner and date", await attempt {
                try await TrueNASNetworkManager.shared.call(method: "filesystem.stat", params: JSONSerialization.data(withJSONObject: [path]), as: Draft.self)
            })
        }
    }
}
