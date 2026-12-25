import SwiftUI

/// Interface changes wait on the server until they are tested. A test undoes itself unless someone
/// who can still reach the server keeps it.
@Observable
final class InterfaceChanges {
    enum Stage: Equatable { case none, waiting, testing(until: Date) }
    private(set) var stage = Stage.none
    private(set) var isBusy = false
    var problem: String?
    /// What the server would lose by the change, awaiting an answer.
    var losses: Losses?
    /// Whether an interface's own page is open, which then asks instead of the list underneath.
    var isPageOpen = false
    struct Losses: Identifiable { let id = UUID(); let fields: [String] }

    @ObservationIgnored private let network = TrueNASNetworkManager.shared

    func refresh() async {
        guard !isBusy else { return }
        // Only accounts that may change interfaces can ask, so a refusal means there is nothing to show.
        let empty = Data("[]".utf8)
        guard let pending = try? await network.call(method: "interface.has_pending_changes", params: empty, as: Bool.self) else { return }
        guard pending else { stage = .none; return }
        let left = try? await network.call(method: "interface.checkin_waiting", params: empty, as: Int?.self)
        if let left = left ?? nil {
            let until = Date().addingTimeInterval(Double(left))
            // Whole seconds arrive, so small differences are not news.
            if case .testing(let known) = stage, abs(known.timeIntervalSince(until)) < 3 { return }
            stage = .testing(until: until)
        } else { stage = .waiting }
    }

    /// Asks about lost settings first, if there are any.
    func test() async {
        await run {
            let fields = try await self.network.call(method: "interface.network_config_to_be_removed", params: Data("[]".utf8), as: [String].self)
            if fields.isEmpty { try await self.commit() } else { self.losses = Losses(fields: fields) }
        }
    }

    func commit() async throws {
        let seconds = 60
        let started = Date()
        do { try await network.send("interface.commit", [["rollback": true, "checkin_timeout": seconds]]) }
        catch let error as NetworkError {
            // The answer may be lost with the old address. The server's own countdown is what counts.
            switch error {
            case .rpcError, .invalid: throw error
            default: stage = .testing(until: started.addingTimeInterval(Double(seconds))); return
            }
        }
        stage = .testing(until: Date().addingTimeInterval(Double(seconds)))
    }

    func keep() async {
        await run {
            try await self.network.send("interface.checkin", [])
            self.stage = .none
            Notices.shared.show("Network changes kept")
        }
    }

    func undo() async {
        await run {
            try await self.network.send("interface.rollback", [])
            self.stage = .none
            Notices.shared.show("Network changes undone")
        }
    }

    private func run(_ work: @escaping () async throws -> Void) async {
        isBusy = true
        do { try await work() } catch { problem = error.localizedDescription }
        isBusy = false
        await refresh()
    }
}

struct InterfaceChangesBanner: View {
    let changes: InterfaceChanges

    var body: some View {
        if changes.stage != .none {
            VStack(alignment: .leading, spacing: 10) {
                switch changes.stage {
                case .testing(let until):
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = max(0, Int(until.timeIntervalSince(context.date).rounded(.up)))
                        Text(left > 0 ? "Testing network changes. They are undone in \(left) s." : "The server is undoing the changes.").font(.callout.weight(.medium)).monospacedDigit()
                    }
                    buttons("Keep Changes", "Undo Now") { await changes.keep() }
                default:
                    Text("Network changes are not in use yet.").font(.callout.weight(.medium))
                    buttons("Test Changes", "Discard") { await changes.test() }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.15))
        }
    }

    private func buttons(_ yes: String, _ no: String, _ action: @escaping () async -> Void) -> some View {
        WrappingRow(spacing: 12) {
            Button(yes) { Task { await action() } }.buttonStyle(.borderedProminent)
            Button(no) { Task { await changes.undo() } }.buttonStyle(.bordered)
            if changes.isBusy { ProgressView().controlSize(.small) }
        }
        .disabled(changes.isBusy)
    }
}

/// Settings learned over DHCP vanish with it. Without a gateway the server may be out of reach.
struct NetworkLossesForm: View {
    let losses: InterfaceChanges.Losses
    let changes: InterfaceChanges
    @State private var draft = Draft()
    @State private var accepts = false

    var body: some View {
        ServerForm(title: "Before Testing", submitLabel: "Test", shownFields: [], canSubmit: accepts || !draft.text("ipv4gateway").isEmpty, isLong: true) {
            if !accepts {
                try await TrueNASNetworkManager.shared.send("interface.save_network_config", [draft.values.filter { $0.value.string?.isEmpty == false }.mapValues(\.any)])
            }
            try await changes.commit()
        } fields: { errors in
            Section { Text("The server learned these settings from the network, and loses them with this change. Enter them here to keep them.") }
            if !accepts {
                Section {
                    TextSetting(title: "Gateway", key: "ipv4gateway", draft: $draft, errors: errors, prompt: "Required")
                    ForEach(losses.fields.filter { $0.hasPrefix("nameserver") }, id: \.self) { field in
                        TextSetting(title: "DNS server \(field.last.map(String.init) ?? "")", key: field, draft: $draft, errors: errors)
                    }
                }
            }
            Section {
                Toggle("Continue without them", isOn: $accepts)
            } footer: { if accepts { Text("You may not be able to reach the server from other networks. The change is still undone after a minute unless you keep it.").foregroundStyle(.orange) } }
        }
        .task {
            // Starts with what is in use now.
            guard let state = (await optional("the current settings") { try await TrueNASNetworkManager.shared.fetchDraft("network.configuration.config") })?["state"].object else { return }
            for field in losses.fields + ["ipv4gateway"] where !draft.has(field) { draft[field] = state[field] ?? .string("") }
        }
    }
}

struct InterfaceForm: View {
    /// Nil for a new one.
    let interface: Draft?
    let done: () async -> Void
    @State private var draft: Draft
    @State private var addresses: [String]
    @State private var candidates: [String] = []

    init(interface: Draft?, done: @escaping () async -> Void) {
        self.interface = interface
        self.done = done
        _draft = State(initialValue: interface ?? Self.blank)
        _addresses = State(initialValue: Self.addresses(of: interface ?? Self.blank))
    }

    static let blank = Draft([
        "type": .string("BRIDGE"), "name": .string(""), "description": .string(""), "ipv4_dhcp": .bool(false), "ipv6_auto": .bool(false), "mtu": .null,
        "bridge_members": .array([]), "stp": .bool(true), "enable_learning": .bool(true),
        "lag_protocol": .string("LACP"), "lag_ports": .array([]), "xmit_hash_policy": .string("LAYER2+3"), "lacpdu_rate": .string("SLOW"),
        "vlan_parent_interface": .string(""), "vlan_tag": .null, "vlan_pcp": .null])

    static func addresses(of interface: Draft) -> [String] {
        (interface["aliases"].array ?? []).compactMap { alias in
            guard let alias = alias.object, let address = alias["address"]?.string else { return nil }
            return "\(address)/\(alias["netmask"]?.int.map(String.init) ?? alias["netmask"]?.string ?? "")"
        }
    }

    /// "192.0.2.10/24" as the server takes it.
    static func alias(_ text: String) -> JSONValue? {
        let parts = text.split(separator: "/")
        guard parts.count == 2, let mask = Int64(parts[1]) else { return nil }
        let address = String(parts[0]), isV6 = address.contains(":")
        guard mask >= 0, mask <= (isV6 ? 128 : 32) else { return nil }
        if !isV6 {
            let numbers = address.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
            guard numbers.count == 4, !numbers.contains(nil) else { return nil }
        }
        return .object(["type": .string(isV6 ? "INET6" : "INET"), "address": .string(address), "netmask": .int(mask)])
    }

    private var type: String { draft.text("type") }

    /// Only what belongs to this kind of interface, and for one that exists only what changed.
    static func payload(_ draft: Draft, addresses: [String], from old: Draft?) -> Draft {
        let common = ["name", "description", "ipv4_dhcp", "ipv6_auto", "mtu"]
        let own: [String]
        switch draft.text("type") {
        case "BRIDGE": own = ["bridge_members", "stp", "enable_learning"]
        case "LINK_AGGREGATION":
            let lag = draft.text("lag_protocol")
            own = ["lag_protocol", "lag_ports"] + (lag == "LACP" ? ["xmit_hash_policy", "lacpdu_rate"] : lag == "LOADBALANCE" ? ["xmit_hash_policy"] : [])
        case "VLAN": own = ["vlan_parent_interface", "vlan_tag", "vlan_pcp"]
        default: own = []
        }
        var result = Draft((old.map { draft.changes(from: $0) } ?? draft).values.filter { (common + own).contains($0.key) })
        if old == nil {
            result["type"] = draft["type"]
            // The server picks the next free name.
            if draft.text("name").isEmpty { result.values["name"] = nil }
        }
        if old.map({ Self.addresses(of: $0) != addresses }) ?? !addresses.isEmpty { result["aliases"] = .array(addresses.compactMap(alias)) }
        return result
    }

    private var isValid: Bool {
        guard addresses.allSatisfy({ Self.alias($0) != nil }) else { return false }
        switch type {
        case "LINK_AGGREGATION": return !draft.strings("lag_ports").isEmpty
        case "VLAN": return !draft.text("vlan_parent_interface").isEmpty && (1...4094).contains(draft["vlan_tag"].int ?? 0)
        default: return true
        }
    }

    var body: some View {
        let changes = Self.payload(draft, addresses: addresses, from: interface)
        ServerForm(title: interface == nil ? "New Interface" : "Edit \(interface?.text("name") ?? "")", submitLabel: "Save",
                   shownFields: ["name", "description", "mtu", "vlan_tag", "vlan_pcp"], canSubmit: isValid && !changes.isEmpty, isLong: true) {
            let network = TrueNASNetworkManager.shared
            if let interface { try await network.send("interface.update", [interface.text("id"), changes.any]) }
            else { try await network.create("interface.create", changes) }
            await done()
        } fields: { errors in
            Section {
                if interface == nil {
                    Picker("Type", selection: $draft.text("type")) { Text("Bridge").tag("BRIDGE"); Text("Link aggregation").tag("LINK_AGGREGATION"); Text("VLAN").tag("VLAN") }
                    TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Automatic")
                }
                TextSetting(title: "Description", key: "description", draft: $draft, errors: errors)
            } footer: {
                if interface == nil { Text("Names start with \(type == "BRIDGE" ? "br" : type == "VLAN" ? "vlan" : "bond"), followed by a number.") }
            }
            kind(errors)
            Section {
                Toggle("Get an IPv4 address (DHCP)", isOn: $draft.bool("ipv4_dhcp"))
                Toggle("Get an IPv6 address", isOn: $draft.bool("ipv6_auto"))
            } footer: { Text("Only one interface can use DHCP.") }
            StringListSection(title: "Fixed Addresses", prompt: "192.0.2.10/24", footer: addresses.allSatisfy { Self.alias($0) != nil } ? "With the length of the network part, such as /24." : "Each address needs the length of its network part, such as /24.", items: $addresses)
            Section { NumberSetting(title: "MTU", key: "mtu", draft: $draft, errors: errors, prompt: "1500") }
            Section { Text("Nothing changes yet. You test the change first, and it is undone after a minute unless you keep it. If you change the address this app uses, enter the new one in App Settings during the test.").font(.callout).foregroundStyle(.secondary) }
        }
        .task(id: type) { await loadCandidates() }
    }

    @ViewBuilder private func kind(_ errors: FormErrors) -> some View {
        switch type {
        case "BRIDGE":
            Section("Members") { members("bridge_members") }
            Section { Toggle("Spanning tree (STP)", isOn: $draft.bool("stp")); Toggle("Learn addresses", isOn: $draft.bool("enable_learning")) }
        case "LINK_AGGREGATION":
            Section {
                Picker("Protocol", selection: $draft.text("lag_protocol")) {
                    Text("LACP").tag("LACP"); Text("Failover").tag("FAILOVER"); Text("Load balance").tag("LOADBALANCE")
                    // Offered only where it is already set.
                    if ["ROUNDROBIN", "NONE"].contains(draft.text("lag_protocol")) { Text(draft.text("lag_protocol").capitalized).tag(draft.text("lag_protocol")) }
                }
                if ["LACP", "LOADBALANCE"].contains(draft.text("lag_protocol")) {
                    Picker("Spread by", selection: $draft.text("xmit_hash_policy")) { ForEach(["LAYER2", "LAYER2+3", "LAYER3+4"], id: \.self) { Text($0.capitalized).tag($0) } }
                }
                if draft.text("lag_protocol") == "LACP" { Picker("LACP rate", selection: $draft.text("lacpdu_rate")) { Text("Slow").tag("SLOW"); Text("Fast").tag("FAST") } }
            } footer: { if draft.text("lag_protocol") == "LACP" { Text("The switch must be set up for LACP on these ports.") } }
            Section("Ports") { members("lag_ports") }
        case "VLAN":
            Section("VLAN") {
                NamePicker(title: "Parent", names: candidates, name: $draft.text("vlan_parent_interface"))
                NumberSetting(title: "Tag", key: "vlan_tag", draft: $draft, errors: errors, prompt: "1 to 4094")
                NumberSetting(title: "Priority", key: "vlan_pcp", draft: $draft, errors: errors, prompt: "None")
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func members(_ key: String) -> some View {
        let all = candidates + draft.strings(key).filter { !candidates.contains($0) }
        if all.isEmpty { Text("No free interfaces").foregroundStyle(.secondary) }
        ChoiceToggles(choices: all.map { ($0, $0) }, chosen: $draft.strings(key))
    }

    private func loadCandidates() async {
        candidates = []
        let method: String, params: [Any]
        let id: Any = interface.map { $0.text("id") as Any } ?? NSNull()
        switch type {
        case "BRIDGE":           (method, params) = ("interface.bridge_members_choices", [id])
        case "LINK_AGGREGATION": (method, params) = ("interface.lag_ports_choices", [id])
        case "VLAN":             (method, params) = ("interface.vlan_parent_interface_choices", [])
        default: return
        }
        guard let body = try? JSONSerialization.data(withJSONObject: params) else { return }
        candidates = ((await optional("the interfaces to choose from") { try await TrueNASNetworkManager.shared.call(method: method, params: body, as: Draft.self) })?.values.keys.sorted()) ?? []
    }
}

// MARK: - Configuration and routes

struct NetworkSettingsForm: View {
    @State private var activities: [(value: String, title: String)] = []

    var body: some View {
        ConfigForm(title: "Network Settings", service: "network.configuration",
                   shownFields: ["hostname", "domain", "ipv4gateway", "ipv6gateway", "nameserver1", "nameserver2", "nameserver3", "httpproxy"]) { $draft, errors in
            Section("Name") {
                TextSetting(title: "Hostname", key: "hostname", draft: $draft, errors: errors, prompt: "Required")
                TextSetting(title: "Domain", key: "domain", draft: $draft, errors: errors)
            }
            Section {
                TextSetting(title: "IPv4 gateway", key: "ipv4gateway", draft: $draft, errors: errors, prompt: "From DHCP")
                TextSetting(title: "IPv6 gateway", key: "ipv6gateway", draft: $draft, errors: errors, prompt: "Automatic")
            } header: { Text("Gateways") } footer: { Text("A wrong gateway can put the server out of reach from other networks. This applies at once, without a test.").foregroundStyle(.orange) }
            Section("DNS Servers") {
                ForEach(1...3, id: \.self) { TextSetting(title: "Server \($0)", key: "nameserver\($0)", draft: $draft, errors: errors, prompt: "From DHCP") }
            }
            StringListSection(title: "More Search Domains", prompt: "example.com", items: $draft.strings("domains"))
            Section { TextSetting(title: "HTTP proxy", key: "httpproxy", draft: $draft, errors: errors) }
            Section("Announce the Server") {
                let announce = $draft.object("service_announcement")
                Toggle("mDNS, for Apple devices", isOn: announce.bool("mdns"))
                Toggle("WS-Discovery, for Windows", isOn: announce.bool("wsd"))
                Toggle("NetBIOS, for old Windows", isOn: announce.bool("netbios"))
            }
            StringListSection(title: "Fixed Host Names", prompt: "192.0.2.20 backup", footer: "An address, then its names.", items: $draft.strings("hosts"))
            Section {
                let activity = $draft.object("activity")
                Picker("Allow", selection: activity.text("type")) { Text("Only what is chosen").tag("ALLOW"); Text("All but what is chosen").tag("DENY") }
                ChoiceToggles(choices: activities, chosen: activity.strings("activities"))
            } header: { Text("Outbound Traffic") } footer: { Text("Which of its own services the server may use the internet for.") }
        }
        .task {
            let found = await optional("the network activities") { try await TrueNASNetworkManager.shared.call(method: "network.configuration.activity_choices", as: [[String]].self) }
            activities = (found ?? []).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
        }
    }
}

extension ObjectType {
    static let staticRoute = ObjectType(
        service: "staticroute", name: "Static Route", plural: "Static Routes", icon: "arrow.triangle.branch",
        explanation: "Ways to networks that the gateway does not lead to.", shownFields: ["destination", "gateway", "description"],
        blank: Draft(["destination": .string(""), "gateway": .string(""), "description": .string("")]),
        title: { $0.text("destination") },
        detail: { "via \($0.text("gateway"))" + ($0.text("description").isEmpty ? "" : ", \($0.text("description"))") },
        isValid: { !$0.text("destination").isEmpty && !$0.text("gateway").isEmpty },
        deletionEffects: { ["Traffic to \($0.text("destination")) goes to the gateway instead.", "If you reach the server over this route, you lose the connection."] })
}

struct StaticRouteFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            TextSetting(title: "Network", key: "destination", draft: $draft, errors: errors, prompt: "198.51.100.0/24")
            TextSetting(title: "Gateway", key: "gateway", draft: $draft, errors: errors, prompt: "192.0.2.1")
            TextSetting(title: "Description", key: "description", draft: $draft, errors: errors)
        } footer: { Text("Applies at once.") }
    }
}

/// Every route in use, whoever made it.
struct SystemRoutesView: View {
    nonisolated struct Route: Decodable, Identifiable, Sendable {
        let id = UUID()
        let network: String
        let netmask: String
        let gateway: String?
        let interface: String?
        private enum CodingKeys: CodingKey { case network, netmask, gateway, interface }
    }
    @State private var routes: [Route] = []
    @State private var failures = LoadFailures()

    var body: some View {
        ItemList(items: routes, failures: failures, section: "routes", empty: EmptyText("No Routes", icon: "arrow.triangle.branch", detail: ""),
                 searchText: { [$0.network, $0.gateway ?? "", $0.interface ?? ""] }, sorts: [.text("Network") { $0.network }], refresh: load) { route in
            VStack(alignment: .leading, spacing: 3) {
                Text(route.network == "0.0.0.0" || route.network == "::" ? "Everything else" : route.network).font(.body.monospaced())
                Text([route.netmask, route.gateway.map { "via \($0)" }, route.interface].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Routes in Use")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .task { await load() }
    }

    private func load() async {
        if let value = failures.value("routes", await attempt { try await TrueNASNetworkManager.shared.call(method: "route.system_routes", as: [Route].self) }) { routes = value }
    }
}

// MARK: - IPMI

/// The server's management processor, which works even while the server is off.
struct IPMIView: View {
    /// A chassis value such as "false" or "ac-failed", as words.
    static func words(_ value: String) -> String {
        if let answer = ["true": "Yes", "false": "No"][value.lowercased()] { return answer }
        let text = value.replacing("_", with: " ")
        return text.lowercased().hasPrefix("ac-") ? "AC " + text.dropFirst(3) : text.prefix(1).uppercased() + text.dropFirst()
    }

    @State private var channels: [Draft] = []
    @State private var chassis: Draft?
    @State private var failures = LoadFailures()
    @State private var editing: Edited?
    @State private var events: [Event]?
    @State private var isReadingEvents = false
    @State private var pending: PendingAction?
    @State private var problem: String?

    private struct Edited: Identifiable { let channel: Draft; var id: Int64 { channel["channel"].int ?? 0 } }
    nonisolated struct Event: Decodable, Identifiable, Sendable {
        let id: String; let date: String; let time: String; let name: String; let type: String; let eventDirection: String; let event: String
    }

    var body: some View {
        ListState(isEmpty: channels.isEmpty, failures: failures, sections: ["IPMI"], empty: EmptyText("No IPMI Channels", icon: "cpu", detail: ""), refresh: load) {
            List {
                ForEach(channels, id: \.["channel"].int) { channel in
                    Section("Channel \(channel.text("channel"))") {
                        LabeledContent("Address", value: channel.text("ip_address"))
                        LabeledContent("From", value: channel.text("ip_address_source") == "use_dhcp" ? "DHCP" : "Fixed")
                        LabeledContent("Netmask", value: channel.text("subnet_mask"))
                        LabeledContent("Gateway", value: channel.text("default_gateway_ip_address"))
                        if let vlan = channel["vlan_id"].int { LabeledContent("VLAN", value: String(vlan)) }
                        LabeledContent("MAC", value: channel.text("mac_address"))
                        if let url = URL(string: "https://\(channel.text("ip_address"))"), !channel.text("ip_address").isEmpty { Link(destination: url) { Label("Open Its Web Page", systemImage: "safari") } }
                        Button("Edit", systemImage: "pencil") { editing = Edited(channel: channel) }.requires("ipmi.lan.update")
                    }
                }
                Section("Chassis") {
                    if let chassis {
                        ForEach(chassis.values.keys.sorted().filter { !chassis.text($0).isEmpty }, id: \.self) { key in
                            LabeledContent(key.replacingOccurrences(of: "_", with: " ").capitalized, value: Self.words(chassis.text(key)))
                        }
                    }
                    Button("Flash Its Light", systemImage: "lightbulb") { identify("ON") }.requires("ipmi.chassis.identify")
                    Button("Stop Flashing", systemImage: "lightbulb.slash") { identify("OFF") }.requires("ipmi.chassis.identify")
                }
                Section("Event Log") {
                    if let events {
                        if events.isEmpty { Text("No events").foregroundStyle(.secondary) }
                        ForEach(events.suffix(100).reversed()) { event in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(event.name): \(event.event)")
                                Text("\(event.date) \(event.time), \(event.type)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        DestructiveRow("Clear Log", systemImage: "trash") {
                            pending = PendingAction(title: "Clear Event Log", target: "\(events.count) events", effects: ["The management processor forgets its events. This cannot be undone."], button: "Clear") { clear() }
                        }
                        .requires("ipmi.sel.clear")
                    } else if isReadingEvents { ProgressView() }
                    else { Button("Read Events", systemImage: "list.bullet.rectangle") { Task { await readEvents() } } }
                }
            }
        }
        .confirmation($pending)
        .loadFailures(failures, shownInPlace: ["IPMI"])
        .sheet(item: $editing) { IPMIForm(channel: $0.channel, done: load) }
        .errorAlert($problem)
        .task { await load() }
    }

    private func load() async {
        let network = TrueNASNetworkManager.shared
        if let value = failures.value("IPMI", await attempt { try await network.call(method: "ipmi.lan.query", as: [Draft].self) }) { channels = value }
        if let value = failures.extra("the chassis status", await attempt { try await network.fetchDraft("ipmi.chassis.info") }) { chassis = value }
    }

    private func identify(_ verb: String) {
        Task {
            do {
                // 25.10 takes the word by itself.
                let argument: Any = AccountAccess.shared.isAtLeast(27) ? ["verb": verb] : verb
                try await TrueNASNetworkManager.shared.send("ipmi.chassis.identify", [argument])
                Notices.shared.show(verb == "ON" ? "The light is flashing" : "The light is off")
            }
            catch { problem = error.localizedDescription }
        }
    }

    private func readEvents() async {
        isReadingEvents = true
        defer { isReadingEvents = false }
        do {
            let network = TrueNASNetworkManager.shared
            let job = try await network.call(method: "ipmi.sel.elist", as: Int.self)
            try await JobCenter.shared.follow(job, title: "Read IPMI events")
            events = try await network.jobResult(job, as: [Event].self)
        } catch { problem = error.localizedDescription }
    }

    private func clear() {
        Task {
            do { try await TrueNASNetworkManager.shared.runJob("ipmi.sel.clear", Data("[]".utf8), title: "Clear IPMI events"); events = [] }
            catch { problem = error.localizedDescription }
        }
    }
}

private struct IPMIForm: View {
    let channel: Draft
    let done: () async -> Void
    @State private var draft: Draft

    init(channel: Draft, done: @escaping () async -> Void) {
        self.channel = channel
        self.done = done
        _draft = State(initialValue: Draft([
            "dhcp": .bool(channel.text("ip_address_source") == "use_dhcp"), "ipaddress": channel["ip_address"], "netmask": channel["subnet_mask"],
            "gateway": channel["default_gateway_ip_address"], "vlan": channel["vlan_id"], "password": .null]))
    }

    private var isPasswordValid: Bool {
        let password = draft.text("password")
        guard !password.isEmpty else { return true }
        let kinds = [password.contains { $0.isUppercase }, password.contains { $0.isLowercase }, password.contains { $0.isNumber }, password.contains { !$0.isLetter && !$0.isNumber }]
        return (8...16).contains(password.count) && kinds.filter { $0 }.count >= 3
    }

    var body: some View {
        ServerForm(title: "Channel \(channel.text("channel"))", submitLabel: "Save", shownFields: ["ipaddress", "netmask", "gateway", "vlan", "password"],
                   canSubmit: isPasswordValid && (draft.bool("dhcp") || ["ipaddress", "netmask", "gateway"].allSatisfy { !draft.text($0).isEmpty }), isLong: true) {
            var new = draft
            if new.bool("dhcp") { for key in ["ipaddress", "netmask", "gateway"] { new.values[key] = nil } }
            try await TrueNASNetworkManager.shared.send("ipmi.lan.update", [channel["channel"].any, new.any])
            Notices.shared.show("IPMI settings saved")
            await done()
        } fields: { errors in
            Section {
                Toggle("Get an address (DHCP)", isOn: $draft.bool("dhcp"))
                if !draft.bool("dhcp") {
                    TextSetting(title: "Address", key: "ipaddress", draft: $draft, errors: errors, prompt: "Required")
                    TextSetting(title: "Netmask", key: "netmask", draft: $draft, errors: errors, prompt: "Required")
                    TextSetting(title: "Gateway", key: "gateway", draft: $draft, errors: errors, prompt: "Required")
                }
                NumberSetting(title: "VLAN", key: "vlan", draft: $draft, errors: errors, prompt: "None")
            }
            Section {
                ValidatedField(key: "password", errors: errors) { SecretField("New password", text: $draft.text("password", emptyAsNull: true)) }
            } footer: { Text("Leave empty to keep the password. 8 to 16 characters, with three of: capitals, small letters, digits and symbols.") }
        }
    }
}
