import SwiftUI

struct AppCatalogView: View {
    let done: () async -> Void
    @State private var apps: [CatalogApp] = []
    @State private var failures = LoadFailures()
    @State private var category = ""
    @State private var isCustom = false

    var body: some View {
        let categories = Set(apps.flatMap { $0.categories ?? [] }).sorted()
        ItemList(items: category.isEmpty ? apps : apps.filter { $0.categories?.contains(category) == true }, failures: failures, section: "the app catalog",
                 empty: EmptyText("No Apps to Install", icon: "square.grid.2x2", detail: "The catalog may still be downloading."),
                 searchText: { [$0.title, $0.name, $0.description ?? ""] + ($0.tags ?? []) },
                 sorts: [.init(name: "Popular") { ($0.popularityRank ?? .max, $0.title) < ($1.popularityRank ?? .max, $1.title) }, .text("Name") { $0.title }],
                 refresh: load) { app in
            NavigationLink { CatalogAppView(app: app, done: done) } label: {
                HStack(spacing: 12) {
                    CatalogIcon(url: app.iconUrl).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(app.title).font(.body.weight(.medium))
                            if app.installed == true { Text("Installed").font(.caption2).foregroundStyle(.green) }
                        }
                        Text(app.description ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
        }
        .navigationTitle("Install Apps")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Catalog Options", systemImage: "ellipsis") {
                    Button("Custom App", systemImage: "doc.text") { isCustom = true }.requires("app.create")
                    Button("Refresh Catalog", systemImage: "arrow.clockwise") { Task { await sync() } }.requires("catalog.sync")
                    Picker("Category", selection: $category) {
                        Text("All Categories").tag("")
                        ForEach(categories, id: \.self) { Text($0.replacingOccurrences(of: "-", with: " ").capitalized).tag($0) }
                    }
                }
            }
        }
        .sheet(isPresented: $isCustom) { CustomAppForm(app: nil, done: done) }
        .task { if apps.isEmpty { await load() } }
    }

    private func load() async {
        if let value = failures.value("the app catalog", await attempt { try await TrueNASNetworkManager.shared.call(method: "app.available", as: [CatalogApp].self) }) { apps = value }
    }

    private func sync() async {
        let result = await attempt { try await TrueNASNetworkManager.shared.runJob("catalog.sync", Data("[]".utf8), title: "Refresh app catalog") }
        if case .failure(let error) = result { Notices.shared.show(error.localizedDescription) }
        await load()
    }
}

struct CatalogIcon: View {
    let url: String?
    var body: some View {
        let fallback = Image(systemName: "app.dashed").resizable().scaledToFit().padding(6).foregroundStyle(.secondary)
        if let url = url.flatMap(URL.init) {
            CachedAsyncImage(url: url, placeholder: { fallback }).scaledToFit().clipShape(RoundedRectangle(cornerRadius: 9))
        } else { fallback }
    }
}

private struct CatalogAppView: View {
    let app: CatalogApp
    let done: () async -> Void
    @State private var isInstalling = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    CatalogIcon(url: app.iconUrl).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.title).font(.title2.bold())
                        if let version = app.latestAppVersion { Text("Version \(version)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Text(app.description ?? "")
            }
            Section {
                Button("Install", systemImage: "square.and.arrow.down") { isInstalling = true }.requires("app.create")
            } footer: { if app.installed == true { Text("Already installed. You can install it again under another name.") } }
            Section {
                LabeledContent("Train", value: app.train.capitalized)
                if let categories = app.categories, !categories.isEmpty { LabeledContent("Categories", value: categories.map(\.capitalized).joined(separator: ", ")) }
                if let home = app.home.flatMap(URL.init) { Link(destination: home) { Label("Website", systemImage: "safari") } }
            } footer: { if app.train == "community" { Text("Community apps are not made or checked by TrueNAS.") } }
        }
        .tightTop()
        .navigationTitle(app.title)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .sheet(isPresented: $isInstalling) { AppConfigForm(subject: .install(app), done: done) }
    }
}
