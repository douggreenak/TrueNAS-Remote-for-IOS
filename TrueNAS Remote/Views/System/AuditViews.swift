import SwiftUI

/// What to look for in the audit log. The server does the filtering, so all of the log is searched.
struct AuditFilter: Equatable {
    var service = "MIDDLEWARE"
    var user = ""
    var event = ""
    var failuresOnly = false
    /// How many days back, or nil for everything.
    var days: Int?

    static let pageSize = 100

    func query(offset: Int = 0, now: Date = Date()) -> [String: Any] {
        var filters: [[Any]] = []
        if !user.isEmpty { filters.append(["username", "^", user]) }
        if !event.isEmpty { filters.append(["event", "=", event]) }
        if failuresOnly { filters.append(["success", "=", false]) }
        if let days { filters.append(["message_timestamp", ">=", Int(now.timeIntervalSince1970) - days * 86_400]) }
        return ["services": [service], "query-filters": filters, "query-options": ["limit": Self.pageSize, "offset": offset, "order_by": ["-message_timestamp"]] as [String: Any]]
    }

    func export(as format: String) -> [String: Any] {
        var query = query()
        query["query-options"] = ["order_by": ["-message_timestamp"]]
        query["export_format"] = format
        return query
    }
}

struct AuditLogView: View {
    @State private var filter = AuditFilter()
    @State private var user = ""
    @State private var entries: [Draft] = []
    @State private var hasMore = false
    @State private var isLoadingMore = false
    @State private var failures = LoadFailures()
    @State private var isConfiguring = false
    @State private var isExporting = false
    @State private var problem: String?
    @State private var file: URL?

    private var services: [(String, String)] {
        [("MIDDLEWARE", "Settings and Sign-ins"), ("SMB", "SMB"), ("SUDO", "Sudo"), ("SYSTEM", "System")] + (AccountAccess.shared.isAtLeast(27) ? [("S3", "S3")] : [])
    }

    var body: some View {
        VStack(spacing: 0) {
            ListSearchBar(text: $user, prompt: "User name starts with")
            HStack {
                Picker("Log", selection: $filter.service) { ForEach(services, id: \.0) { Text($0.1).tag($0.0) } }
                Spacer()
                Menu {
                    Picker("Time", selection: $filter.days) {
                        Text("Any Time").tag(Int?.none); Text("Last Day").tag(Int?(1)); Text("Last 7 Days").tag(Int?(7)); Text("Last 30 Days").tag(Int?(30))
                    }
                    Picker("Event", selection: $filter.event) {
                        Text("Any Event").tag("")
                        ForEach(events, id: \.self) { Text(Self.words($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    Toggle("Failures Only", isOn: $filter.failuresOnly)
                } label: {
                    let isFiltered = filter.days != nil || !filter.event.isEmpty || filter.failuresOnly
                    Label("Filter", systemImage: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
            .font(.subheadline).padding(.horizontal).padding(.vertical, 6)
            Divider()
            ListState(isEmpty: entries.isEmpty, failures: failures, sections: ["the audit log"],
                      empty: EmptyText("No Events", icon: "doc.text.magnifyingglass", detail: "Nothing in the audit log matches."), refresh: load) {
                List {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        NavigationLink { AuditEntryView(entry: entry) } label: { AuditRow(entry: entry) }
                    }
                    if hasMore {
                        Button { Task { await loadMore() } } label: { HStack { Text("Show Older"); if isLoadingMore { Spacer(); ProgressView().controlSize(.small) } } }.disabled(isLoadingMore)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Audit Log Actions", systemImage: "ellipsis") {
                    ForEach(["CSV", "JSON", "YAML"], id: \.self) { format in Button("Save as \(format)", systemImage: "square.and.arrow.down") { export(format) } }
                        .disabled(isExporting)
                    Divider()
                    Button("Settings", systemImage: "gearshape") { isConfiguring = true }.requires("audit.update")
                }
            }
        }
        .sheet(isPresented: $isConfiguring) { AuditSettingsForm() }
        .savesFile($file)
        .errorAlert($problem)
        .task(id: filter) { await load() }
        .task(id: user) {
            // Waits for a pause in typing.
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { filter.user = user.trimmingCharacters(in: .whitespaces) }
        }
    }

    private var events: [String] { (Set(entries.map { $0.text("event") }).union(filter.event.isEmpty ? [] : [filter.event])).sorted() }
    static func words(_ event: String) -> String { event.replacing("_", with: " ").capitalized }

    private func fetch(offset: Int) async throws -> [Draft] {
        try await TrueNASNetworkManager.shared.call(method: "audit.query", params: JSONSerialization.data(withJSONObject: [filter.query(offset: offset)]), as: [Draft].self)
    }

    private func load() async {
        let asked = filter
        let result = await attempt { try await fetch(offset: 0) }
        guard asked == filter, !Task.isCancelled else { return }
        if let value = failures.value("the audit log", result) { entries = value; hasMore = value.count == AuditFilter.pageSize }
        else { entries = []; hasMore = false }
    }

    private func loadMore() async {
        isLoadingMore = true
        defer { isLoadingMore = false }
        let asked = filter
        do {
            let older = try await fetch(offset: entries.count)
            guard asked == filter else { return }
            // Events recorded since the first page push the rest down, so some come twice.
            let known = Set(entries.map { $0.text("audit_id") })
            entries += older.filter { $0.text("audit_id").isEmpty || !known.contains($0.text("audit_id")) }
            hasMore = older.count == AuditFilter.pageSize
        } catch { problem = error.localizedDescription }
    }

    private func export(_ format: String) {
        isExporting = true
        let query = filter.export(as: format)
        Task {
            defer { isExporting = false }
            do {
                let network = TrueNASNetworkManager.shared
                let id = try await network.call(method: "audit.export", params: JSONSerialization.data(withJSONObject: [query]), as: Int.self)
                try await JobCenter.shared.follow(id, title: "Export audit log")
                let jobs = try await network.call(method: "core.get_jobs", params: JSONSerialization.data(withJSONObject: [[["id", "=", id]]] as [Any]), as: [Draft].self)
                guard let name = jobs.first?["result"].string.map({ ($0 as NSString).lastPathComponent }), !name.isEmpty else { throw NetworkError.connectionFailed("The server gave no file") }
                file = try await network.downloadFile("audit.download_report", [["report_name": name]], filename: name)
            } catch { problem = error.localizedDescription }
        }
    }
}

private extension Draft {
    var auditDate: Date? { self["timestamp"].object?["$date"].flatMap { $0.int.map(Double.init) }.map { Date(timeIntervalSince1970: $0 / 1000) } }
}

private struct AuditRow: View {
    let entry: Draft
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.bool("success") ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(entry.bool("success") ? .green : .red)
                .accessibilityLabel(entry.bool("success") ? "Succeeded" : "Failed")
            VStack(alignment: .leading, spacing: 2) {
                Text(AuditLogView.words(entry.text("event"))).font(.subheadline.weight(.medium))
                Text("\(entry.text("username")) from \(entry.text("address"))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let date = entry.auditDate { Text(date, format: .relative(presentation: .numeric, unitsStyle: .narrow)).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

private struct AuditEntryView: View {
    let entry: Draft
    var body: some View {
        List {
            Section {
                LabeledContent("Result") { Text(entry.bool("success") ? "Succeeded" : "Failed").foregroundStyle(entry.bool("success") ? .green : .red) }
                if let date = entry.auditDate { LabeledContent("Time", value: date.formatted(date: .abbreviated, time: .standard)) }
                LabeledContent("User", value: entry.text("username"))
                LabeledContent("Address", value: entry.text("address"))
                LabeledContent("Log", value: entry.text("service"))
            }
            details("Event", "event_data")
            details("Service", "service_data")
        }
        .tightTop()
        .navigationTitle(AuditLogView.words(entry.text("event")))
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
    }

    @ViewBuilder private func details(_ title: String, _ key: String) -> some View {
        if let values = entry[key].object, !values.isEmpty {
            Section(title) { Text(Self.pretty(entry[key])).font(.caption.monospaced()).textSelection(.enabled) }
        }
    }

    private static func pretty(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

private struct AuditSettingsForm: View {
    var body: some View {
        ConfigForm(title: "Audit Settings", service: "audit", shownFields: ["retention", "reservation", "quota", "quota_fill_warning", "quota_fill_critical"]) { $draft, errors in
            Section {
                NumberSetting(title: "Keep for days", key: "retention", draft: $draft, errors: errors, prompt: "7")
            } footer: { Text("From 1 to 30. For longer, send the system log to another server.") }
            Section {
                NumberSetting(title: "Reserved (GiB)", key: "reservation", draft: $draft, errors: errors, prompt: "0")
                NumberSetting(title: "At most (GiB)", key: "quota", draft: $draft, errors: errors, prompt: "0")
                NumberSetting(title: "Warn when full to (%)", key: "quota_fill_warning", draft: $draft, errors: errors, prompt: "75")
                NumberSetting(title: "Critical when full to (%)", key: "quota_fill_critical", draft: $draft, errors: errors, prompt: "95")
            } header: { Text("Space") } footer: {
                if let used = draft["space"].object?["used"]?.int { Text("0 means no limit. The log uses \(used.formatted(.byteCount(style: .binary))) now.") } else { Text("0 means no limit.") }
            }
        }
    }
}
