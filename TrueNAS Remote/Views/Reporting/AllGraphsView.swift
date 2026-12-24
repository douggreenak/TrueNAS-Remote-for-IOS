import SwiftUI

/// A graph the server can draw, for itself or for one of several disks, interfaces and so on.
nonisolated struct GraphInfo: Decodable, Identifiable, Sendable {
    let name: String
    let title: String
    let verticalLabel: String
    let identifiers: [String]?
    var id: String { name }

    /// The server writes "Disk I/O ({identifier})".
    var shortTitle: String {
        title.replacing("({identifier})", with: "").replacing("{identifier}", with: "").replacing("  ", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -:"))
    }
    /// "sda | Type: HDD | Model: …" is too long for a menu.
    static func short(_ identifier: String) -> String { identifier.components(separatedBy: " | ").first ?? identifier }
}

struct AllGraphsView: View {
    @State private var graphs: [GraphInfo] = []
    @State private var failures = LoadFailures()

    var body: some View {
        ListState(isEmpty: graphs.isEmpty, failures: failures, sections: ["graphs"], empty: EmptyText("No Graphs", icon: "chart.xyaxis.line", detail: ""), refresh: load) {
            List {
                Section {
                    ForEach(graphs) { graph in
                        NavigationLink { GraphView(graph: graph) } label: {
                            LabeledContent(graph.shortTitle) { if let count = graph.identifiers?.count, count > 0 { Text(verbatim: "\(count)") } }
                        }
                    }
                }
                Section {
                    NavigationLink { ObjectPage(type: .reportingExporter) { ExporterFields(draft: $0, errors: $1) } } label: { Label("Exporters", systemImage: "arrow.up.right.square") }
                } footer: { Text("Send measurements to a Graphite server.") }
            }
        }
        .tightTop()
        .navigationTitle("All Graphs")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .task { await load() }
    }

    private func load() async {
        let result = await attempt { try await TrueNASNetworkManager.shared.call(method: "reporting.graphs", as: [GraphInfo].self) }
        if let value = failures.value("graphs", result) {
            // One that needs an identifier but has none, such as a UPS that is not there, stays empty.
            graphs = value.filter { $0.identifiers?.isEmpty != true }.sorted { $0.shortTitle.localizedStandardCompare($1.shortTitle) == .orderedAscending }
        }
    }
}

struct GraphView: View {
    let graph: GraphInfo
    @State private var identifier: String?
    @State private var range = ReportingViewModel.TimeRange.hour
    @State private var series: [ReportingSeries] = []
    @State private var isLoading = true
    @State private var problem: String?
    @Environment(\.temperatureUnit) private var temperatureUnit

    private var isTemperature: Bool { ["cputemp", "disktemp", "upstemperature"].contains(graph.name) }
    private var shown: [ReportingSeries] { isTemperature ? series.map { $0.converted(temperatureUnit.value) } : series }

    private struct Request: Equatable { let identifier: String?; let range: ReportingViewModel.TimeRange }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let identifiers = graph.identifiers, identifiers.count > 1 {
                    HStack {
                        Text("Showing")
                        Spacer()
                        Picker("Showing", selection: $identifier) { ForEach(identifiers, id: \.self) { Text(GraphInfo.short($0)).tag(Optional($0)) } }
                    }
                }
                ReportingChartCard(title: identifier.map(GraphInfo.short) ?? graph.shortTitle, icon: "chart.xyaxis.line", unit: isTemperature ? temperatureUnit.symbol : "", series: shown, timeRange: range)
                Text(isTemperature ? temperatureUnit.label : graph.verticalLabel).font(.caption).foregroundStyle(.secondary)
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red) }
                if !series.isEmpty {
                    Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
                        GridRow { Text("").gridColumnAlignment(.leading); Text("Lowest"); Text("Average"); Text("Highest") }.font(.caption).foregroundStyle(.secondary)
                        ForEach(shown) { line in
                            let values = line.points.map(\.value)
                            if let low = values.min(), let high = values.max() {
                                GridRow { Text(line.label); number(low); number(values.reduce(0, +) / Double(values.count)); number(high) }.font(.callout)
                            }
                        }
                    }
                    .padding().frame(maxWidth: .infinity)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding()
        }
        .pageLoading(isLoading && series.isEmpty)
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Range", selection: $range) { ForEach(ReportingViewModel.TimeRange.allCases, id: \.self) { Text($0.label).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 10).background(.bar)
        }
        .tightTop()
        .navigationTitle(graph.shortTitle)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .onAppear { if identifier == nil { identifier = graph.identifiers?.first } }
        .task(id: Request(identifier: identifier, range: range)) {
            guard identifier != nil || graph.identifiers == nil else { return }
            isLoading = true
            let result = await attempt { try await TrueNASNetworkManager.shared.fetchReporting(named: graph.name, identifier: identifier, unit: range.rawValue) }
            guard !Task.isCancelled else { return }
            isLoading = false
            switch result {
            case .success(let value): series = value; problem = nil
            case .failure(let error): series = []; problem = error.localizedDescription
            }
        }
    }

    private func number(_ value: Double) -> some View { Text(value, format: .number.precision(.significantDigits(1...4))).monospacedDigit() }
}

extension ObjectType {
    static let reportingExporter = ObjectType(
        service: "reporting.exporters", name: "Exporter", plural: "Exporters", icon: "arrow.up.right.square", explanation: "Sends measurements to a Graphite server.", shownFields: ["name"],
        blank: Draft(["name": .string(""), "enabled": .bool(true), "attributes": .object([
            "exporter_type": .string("GRAPHITE"), "destination_ip": .string(""), "destination_port": .int(2003), "prefix": .string("scale"), "namespace": .string(""),
            "update_every": .int(1), "buffer_on_failures": .int(10), "send_names_instead_of_ids": .bool(true), "matching_charts": .string("*")])]),
        title: { $0.text("name") },
        detail: { entry in "\(entry["attributes"].object?["destination_ip"]?.string ?? "")\(entry.bool("enabled") ? "" : ", off")" },
        isValid: { entry in
            let attributes = Draft(entry["attributes"].object ?? [:])
            return !entry.text("name").isEmpty && !attributes.text("destination_ip").isEmpty && !attributes.text("namespace").isEmpty && attributes["destination_port"].int != nil
        }, sendsEverything: true)
}

struct ExporterFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        let attributes = $draft.object("attributes")
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        }
        Section("Graphite Server") {
            TextSetting(title: "Address", key: "destination_ip", draft: attributes, errors: errors, prompt: "192.0.2.20")
            NumberSetting(title: "Port", key: "destination_port", draft: attributes, errors: errors, prompt: "2003")
            TextSetting(title: "Prefix", key: "prefix", draft: attributes, errors: errors)
            TextSetting(title: "Namespace", key: "namespace", draft: attributes, errors: errors, prompt: "Required")
        }
        Section {
            NumberSetting(title: "Send every (seconds)", key: "update_every", draft: attributes, errors: errors, prompt: "1")
            NumberSetting(title: "Tries to keep when it fails", key: "buffer_on_failures", draft: attributes, errors: errors, prompt: "10")
            Toggle("Send names rather than IDs", isOn: attributes.bool("send_names_instead_of_ids"))
            TextSetting(title: "Charts", key: "matching_charts", draft: attributes, errors: errors, prompt: "*")
        }
    }
}
