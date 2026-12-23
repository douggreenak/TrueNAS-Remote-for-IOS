import SwiftUI

/// What a list has to show, worked out from its data and how loading it went.
enum ListPhase: Equatable {
    case loading
    case failed(section: String, message: String)
    case empty
    case content

    /// `sections` are the names the view model loads this list's parts under.
    init(isEmpty: Bool, failures: LoadFailures, sections: [String]) {
        if !isEmpty {
            self = .content
        } else if let item = failures.items.first(where: { sections.contains($0.section) }) {
            self = .failed(section: item.section, message: item.message)
        } else if failures.loaded.isSuperset(of: sections) {
            self = .empty
        } else {
            self = .loading
        }
    }
}

/// What to say when the server really has nothing to list.
struct EmptyText {
    let title: String
    let icon: String
    let detail: String

    init(_ title: String, icon: String, detail: String) {
        self.title = title
        self.icon = icon
        self.detail = detail
    }
}

/// Shows `content` once there is some, and otherwise says whether the list is loading,
/// could not be loaded, or is empty. All of them can be pulled to refresh.
struct ListState<Content: View>: View {
    let isEmpty: Bool
    let failures: LoadFailures
    let sections: [String]
    let empty: EmptyText
    let refresh: () async -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        let phase = ListPhase(isEmpty: isEmpty, failures: failures, sections: sections)
        if phase == .content {
            content()
                .listStyle(.insetGrouped)
                .refreshable { await refresh() }
        } else {
            List {}
                .listStyle(.insetGrouped)
                .overlay { placeholder(phase) }
                .refreshable { await refresh() }
        }
    }

    @ViewBuilder
    private func placeholder(_ phase: ListPhase) -> some View {
        switch phase {
        case .loading:
            ProgressView().controlSize(.large)
        case .failed(let section, let message):
            ContentUnavailableView {
                Label("Could not load \(section)", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await refresh() } }
                    .buttonStyle(.bordered)
            }
        case .empty:
            ContentUnavailableView(empty.title, systemImage: empty.icon, description: Text(empty.detail))
        case .content:
            EmptyView()
        }
    }
}

/// One way to order a list.
struct SortOption<Item> {
    let name: String
    let precedes: (Item, Item) -> Bool

    /// Alphabetical, with numbers in numeric order ("disk2" before "disk10").
    static func text(_ name: String, _ value: @escaping (Item) -> String) -> Self {
        Self(name: name) { value($0).localizedStandardCompare(value($1)) == .orderedAscending }
    }

    static func largest<Value: Comparable>(_ name: String, _ value: @escaping (Item) -> Value) -> Self {
        Self(name: name) { value($0) > value($1) }
    }

    /// Most recent first; items without a date go last.
    static func newest(_ name: String, _ value: @escaping (Item) -> Date?) -> Self {
        largest(name) { value($0) ?? .distantPast }
    }
}

/// A flat list with search and sorting. The first sort option is the default.
struct ItemList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let failures: LoadFailures
    let section: String
    let empty: EmptyText
    let searchText: (Item) -> [String]
    let sorts: [SortOption<Item>]
    let refresh: () async -> Void
    @ViewBuilder let row: (Item) -> Row

    @Environment(\.isCompactMode) private var isCompactMode
    @State private var query = ""
    @State private var sort = 0

    var body: some View {
        ListState(isEmpty: items.isEmpty, failures: failures, sections: [section],
                  empty: empty, refresh: refresh) {
            let shown = Self.arrange(items, query: query, searchText: searchText, sort: sorts[sort])
            List(shown) { item in
                row(item).compactListRow(isCompactMode)
            }
            .tightTop()
            .overlay {
                if shown.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                // Nothing to search or sort in a list of one.
                if items.count > 1 {
                    ListSearchBar(text: $query, prompt: "Search \(section)",
                                  sort: $sort, sortNames: sorts.map(\.name))
                }
            }
        }
        // The bar goes away with a single item left, so its filter must too.
        .onChange(of: items.count) { _, count in if count < 2 { query = "" } }
    }

    static func arrange(_ items: [Item], query: String, searchText: (Item) -> [String],
                        sort: SortOption<Item>) -> [Item] {
        items.filter { matches(query, in: searchText($0)) }.sorted(by: sort.precedes)
    }
}

/// Whether any of `texts` contains what was typed; everything matches an empty search.
func matches(_ query: String, in texts: [String]) -> Bool {
    let query = query.trimmingCharacters(in: .whitespaces)
    return query.isEmpty || texts.contains { $0.localizedCaseInsensitiveContains(query) }
}

/// The search field above a list, with a sort menu when there is a choice of order.
struct ListSearchBar: View {
    @Binding var text: String
    let prompt: String
    var sort: Binding<Int> = .constant(0)
    var sortNames: [String] = []

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary).font(.subheadline)
                    .accessibilityHidden(true)
                TextField(prompt, text: $text)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

            if sortNames.count > 1 {
                Menu {
                    Picker("Sort by", selection: sort) {
                        ForEach(sortNames.indices, id: \.self) { Text(sortNames[$0]).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Sort")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }
}
