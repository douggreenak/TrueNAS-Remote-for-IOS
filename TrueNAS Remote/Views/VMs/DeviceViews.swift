import SwiftUI

/// What virtual hardware belongs to. Both kinds use the same methods under different names.
enum DeviceOwner: String {
    case vm, container
    var name: String { self == .vm ? "virtual machine" : "container" }
    var service: String { "\(rawValue).device" }
    var kinds: [DeviceKind] { self == .vm ? [.disk, .cdrom, .nic, .display, .raw, .pci, .usb] : [.filesystem, .nic, .usb, .gpu] }
}

enum DeviceKind: String, CaseIterable, Identifiable {
    case disk = "DISK", cdrom = "CDROM", nic = "NIC", display = "DISPLAY", raw = "RAW", pci = "PCI", usb = "USB", filesystem = "FILESYSTEM", gpu = "GPU"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .disk: "Disk"
        case .cdrom: "CD-ROM"
        case .nic: "Network Adapter"
        case .display: "Display"
        case .raw: "Disk File"
        case .pci: "PCI Device"
        case .usb: "USB Device"
        case .filesystem: "Folder"
        case .gpu: "GPU"
        }
    }
    var icon: String {
        switch self {
        case .disk: "internaldrive"
        case .cdrom: "opticaldisc"
        case .nic: "network"
        case .display: "display"
        case .raw: "doc"
        case .pci: "cpu"
        case .usb: "cable.connector"
        case .filesystem: "folder"
        case .gpu: "square.stack.3d.up"
        }
    }

    /// What a new one starts with.
    var attributes: Draft {
        switch self {
        case .disk:       Draft(["type": .string("VIRTIO"), "create_zvol": .bool(true), "zvol_name": .string(""), "zvol_volsize": .int(20 << 30), "path": .null, "iotype": .string("THREADS")])
        case .cdrom:      Draft(["path": .string("")])
        case .nic:        Draft(["type": .string("VIRTIO"), "nic_attach": .null, "mac": .null, "trust_guest_rx_filters": .bool(false)])
        case .display:    Draft(["type": .string("SPICE"), "resolution": .string("1024x768"), "bind": .string("0.0.0.0"), "port": .null, "web_port": .null, "password": .string(""), "web": .bool(true), "wait": .bool(false)])
        case .raw:        Draft(["type": .string("VIRTIO"), "path": .string(""), "exists": .bool(true), "size": .null, "boot": .bool(false), "iotype": .string("THREADS")])
        case .pci:        Draft(["pptdev": .string("")])
        case .usb:        Draft(["device": .string("")])
        case .filesystem: Draft(["source": .string(""), "target": .string("")])
        case .gpu:        Draft(["pci_address": .string(""), "gpu_type": .string("")])
        }
    }

    func isValid(_ a: Draft) -> Bool {
        switch self {
        case .disk:       a.bool("create_zvol") ? Self.isZvolName(a.text("zvol_name")) && (a["zvol_volsize"].int ?? 0) > 0 : !a.text("path").isEmpty
        case .cdrom:      a.text("path").hasPrefix("/mnt/")
        case .nic:        true
        case .display:    !a.text("password").isEmpty
        case .raw:        a.text("path").hasPrefix("/mnt/") && (a["exists"].bool != false || (a["size"].int ?? 0) > 0)
        case .pci:        !a.text("pptdev").isEmpty
        case .usb:        !a.text("device").isEmpty || a["usb"].object != nil
        case .filesystem: a.text("source").hasPrefix("/mnt/") && a.text("target").hasPrefix("/") && a.text("target") != "/"
        case .gpu:        !a.text("pci_address").isEmpty
        }
    }

    /// A pool, and a name inside it.
    static func isZvolName(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count > 1 && parts.allSatisfy { !$0.isEmpty }
    }

    func detail(_ a: Draft) -> String {
        switch self {
        case .disk:       a.text("path").replacingOccurrences(of: "/dev/zvol/", with: "")
        case .cdrom, .raw: a.text("path")
        case .nic:        [a.text("nic_attach"), a.text("mac")].filter { !$0.isEmpty }.joined(separator: ", ")
        case .display:    "\(a.text("resolution")), port \(a.text("port"))"
        case .pci:        a.text("pptdev")
        case .usb:        a["usb"].object.map { "\($0["vendor_id"]?.string ?? ""):\($0["product_id"]?.string ?? "")" } ?? a.text("device")
        case .filesystem: "\(a.text("source")) at \(a.text("target"))"
        case .gpu:        a.text("pci_address")
        }
    }

    static func of(_ device: Draft) -> DeviceKind? { DeviceKind(rawValue: Draft(device["attributes"].object ?? [:]).text("dtype")) }
}

extension ObjectType {
    static func device(_ kind: DeviceKind, of owner: DeviceOwner, id: Int64) -> ObjectType {
        var attributes = kind.attributes
        attributes["dtype"] = .string(kind.rawValue)
        return ObjectType(
            service: owner.service, name: kind.title, plural: "Devices", icon: kind.icon,
            blank: Draft([owner.rawValue: .int(id), "attributes": .object(attributes.values)]),
            title: { _ in kind.title }, isValid: { kind.isValid(Draft($0["attributes"].object ?? [:])) },
            prepare: { draft in
                guard let given = draft["attributes"].object else { return draft }
                var draft = draft, attributes = Draft(given)
                // The server refuses details of a new zvol beside an existing one, and the reverse.
                if kind == .disk {
                    if attributes.bool("create_zvol") { attributes["path"] = .null }
                    else { for key in ["create_zvol", "zvol_name", "zvol_volsize"] { attributes.values[key] = nil } }
                }
                if kind == .usb, !attributes.text("device").isEmpty { attributes["usb"] = .null }
                draft["attributes"] = .object(attributes.values)
                return draft
            })
    }
}

/// Which form of a `DeviceSection` is open.
///
/// The page shows the forms, through `deviceForms`. A sheet attached to a `Section` belongs to each
/// of its rows, and when they all try to open it, it may not open.
@Observable
final class DeviceForms {
    struct Edited: Identifiable { let kind: DeviceKind; let device: Draft?; let id = UUID() }

    var editing: Edited?
    var removing: Edited?
}

private struct DeviceFormSheets: ViewModifier {
    @Bindable var forms: DeviceForms
    let owner: DeviceOwner
    let id: Int64
    let changed: () async -> Void

    func body(content: Content) -> some View {
        content
            .background {
                Color.clear.sheet(item: $forms.editing) { edited in
                    ObjectForm(type: .device(edited.kind, of: owner, id: id), object: edited.device, saved: changed) { $draft, errors in
                        DeviceFields(kind: edited.kind, owner: owner, isNew: edited.device == nil, attributes: $draft.object("attributes"), errors: errors)
                        if owner == .vm, edited.device != nil, [.disk, .cdrom, .raw].contains(edited.kind) {
                            Section { NumberSetting(title: "Boot order", key: "order", draft: $draft, errors: errors) } footer: { Text("The lowest number starts first.") }
                        }
                    }
                }
            }
            .background { Color.clear.sheet(item: $forms.removing) { DeviceRemovalForm(owner: owner, kind: $0.kind, device: $0.device ?? Draft(), done: changed) } }
    }
}

extension View {
    /// Goes on the page that has the `DeviceSection`.
    func deviceForms(_ forms: DeviceForms, owner: DeviceOwner, id: Int64, changed: @escaping () async -> Void) -> some View {
        modifier(DeviceFormSheets(forms: forms, owner: owner, id: id, changed: changed))
    }
}

/// The hardware of one virtual machine or container.
struct DeviceSection: View {
    let owner: DeviceOwner
    let devices: [Draft]
    let isStopped: Bool
    let forms: DeviceForms

    var body: some View {
        Section {
            ForEach(devices, id: \.["id"].int) { device in
                if let kind = DeviceKind.of(device) {
                    Button { forms.editing = .init(kind: kind, device: device) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: kind.icon).foregroundStyle(.tint).frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(kind.title).foregroundStyle(Color.primary)
                                Text(kind.detail(Draft(device["attributes"].object ?? [:]))).font(.caption).foregroundStyle(Color.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .requires("\(owner.service).update")
                    .swipeActions { removal(kind, device) }
                    .contextMenu { removal(kind, device) }
                }
            }
            RowMenu("Add Device", systemImage: "plus") {
                ForEach(owner.kinds) { kind in Button(kind.title, systemImage: kind.icon) { forms.editing = .init(kind: kind, device: nil) } }
            }
            .requires("\(owner.service).create")
        } header: { Text("Devices") } footer: {
            if !isStopped { Text("Changes apply the next time the \(owner.name) starts. It must be stopped to remove a device.") }
        }
    }

    private func removal(_ kind: DeviceKind, _ device: Draft) -> some View {
        Button("Remove", systemImage: "trash", role: .destructive) { forms.removing = .init(kind: kind, device: device) }
            .requires("\(owner.service).delete").disabled(!isStopped)
    }
}

private struct DeviceRemovalForm: View {
    let owner: DeviceOwner
    let kind: DeviceKind
    let device: Draft
    let done: () async -> Void
    @State private var destroys = false
    @State private var typed = ""

    private var detail: String { kind.detail(Draft(device["attributes"].object ?? [:])) }
    private var name: String { detail.split(separator: "/").last.map(String.init) ?? detail }

    var body: some View {
        ServerForm(title: "Remove \(kind.title)", submitLabel: "Remove", shownFields: [], canSubmit: !destroys || typed == name) {
            var options: [String: Any] = [:]
            if destroys { options[kind == .disk ? "zvol" : "raw_file"] = true }
            try await TrueNASNetworkManager.shared.send("\(owner.service).delete", [device["id"].any, options])
            Notices.shared.show("\(kind.title) removed")
            await done()
        } fields: { _ in
            Section { Text(detail).font(.callout.monospaced()) }
            if owner == .vm, kind == .disk || kind == .raw {
                Section {
                    Toggle("Destroy its data", isOn: $destroys)
                    if destroys { TextField("Type \(name) to confirm", text: $typed).autocorrectionDisabled().textInputAutocapitalization(.never) }
                } footer: {
                    if destroys { Text("The \(kind == .disk ? "zvol" : "file") and everything on it are destroyed. This cannot be undone.").foregroundStyle(.red) }
                    else { Text("The \(kind == .disk ? "zvol" : "file") stays on the server.") }
                }
            }
        }
    }
}

struct DeviceFields: View {
    let kind: DeviceKind
    let owner: DeviceOwner
    let isNew: Bool
    @Binding var attributes: Draft
    let errors: FormErrors
    @State private var choices: [(value: String, title: String)] = []
    @State private var parents: [String] = []
    @State private var problem: String?

    var body: some View {
        Section {
            switch kind {
            case .disk:       disk
            case .cdrom:      FolderField(title: "/mnt/pool/iso/installer.iso", path: $attributes.text("path"), showsFiles: true)
            case .nic:        adapter
            case .display:    display
            case .raw:        file
            case .pci:        choice("Device", "pptdev")
            case .usb:        choice("Device", "device")
            case .filesystem:
                FolderField(title: "Folder on the server", path: $attributes.text("source"))
                TextSetting(title: "Appears at", key: "target", draft: $attributes, errors: errors, prompt: "/data")
            case .gpu:
                Picker("GPU", selection: Binding(get: { attributes.text("pci_address") }, set: { new in
                    attributes["pci_address"] = .string(new)
                    attributes["gpu_type"] = .string(choices.first { $0.value == new }?.title ?? "")
                })) {
                    Text("Choose").tag("")
                    ForEach(choices, id: \.value) { Text("\($0.title), \($0.value)").tag($0.value) }
                }
            }
            if let problem { Text(problem).foregroundStyle(.red) }
        } footer: { footer }
        .task { await load() }
        if kind == .disk || kind == .raw {
            Section {
                bus
                Picker("Input and output", selection: $attributes.text("iotype")) {
                    Text("Threads").tag("THREADS"); Text("Native").tag("NATIVE"); Text("io_uring").tag("IO_URING")
                }
                TextSetting(title: "Serial number", key: "serial", draft: $attributes, errors: errors, prompt: "Automatic", emptyAsNull: true)
            }
        }
    }

    @ViewBuilder private var footer: some View {
        switch kind {
        case .cdrom:      Text("The file must be in a dataset, not directly in a pool.")
        case .disk, .raw: if isNew { Text("Windows needs a driver before it can use a VirtIO disk. AHCI works without one.") }
        case .display:    Text("Shown in a web browser. Anyone who can reach the server and knows the password can use it.")
        case .pci:        Text("The server cannot use the device while the \(owner.name) runs.")
        case .filesystem: Text("The container can read the folder, and change it where its permissions allow.")
        default:          EmptyView()
        }
    }

    private var bus: some View {
        Picker("Type", selection: $attributes.text("type")) { Text("VirtIO").tag("VIRTIO"); Text("AHCI").tag("AHCI") }
    }

    @ViewBuilder private var disk: some View {
        if isNew { Toggle("Create a new zvol", isOn: $attributes.bool("create_zvol")) }
        if attributes.bool("create_zvol") {
            NewZvolFields(name: $attributes.text("zvol_name"), size: $attributes.number("zvol_volsize"), parents: parents)
        } else { choice("Zvol", "path") }
    }

    @ViewBuilder private var adapter: some View {
        Picker("Connect to", selection: $attributes.text("nic_attach", emptyAsNull: true)) {
            Text(owner == .vm ? "Choose" : "Automatic").tag("")
            ForEach(shown("nic_attach"), id: \.value) { Text($0.title).tag($0.value) }
        }
        Picker("Type", selection: $attributes.text("type")) { Text("VirtIO").tag("VIRTIO"); Text("Intel E1000").tag("E1000") }
        TextSetting(title: "MAC address", key: "mac", draft: $attributes, errors: errors, prompt: "Automatic", emptyAsNull: true)
        // Bridges do not have this setting.
        if !attributes.text("nic_attach").isEmpty, !attributes.text("nic_attach").hasPrefix("br") {
            Toggle("Trust guest filters", isOn: $attributes.bool("trust_guest_rx_filters"))
        }
    }

    @ViewBuilder private var display: some View {
        LabeledContent("Password") { SecretField("Required", text: $attributes.text("password")).multilineTextAlignment(.trailing) }
        Picker("Resolution", selection: $attributes.text("resolution")) {
            ForEach(["1920x1200", "1920x1080", "1600x1200", "1600x900", "1400x1050", "1280x1024", "1280x720", "1024x768", "800x600", "640x480"], id: \.self) { Text($0).tag($0) }
        }
        choice("Address", "bind")
        NumberSetting(title: "Port", key: "port", draft: $attributes, errors: errors)
        Toggle("Open in a browser", isOn: $attributes.bool("web"))
        Toggle("Wait for a viewer before starting", isOn: $attributes.bool("wait"))
    }

    @ViewBuilder private var file: some View {
        if isNew { Toggle("Use an existing file", isOn: $attributes.bool("exists")) }
        FolderField(title: "/mnt/pool/vm/disk.img", path: $attributes.text("path"), showsFiles: true)
        if !isNew || attributes["exists"].bool == false { GibibytesField(title: "Size (GiB)", bytes: $attributes.number("size")) }
        Toggle("Start from it", isOn: $attributes.bool("boot"))
    }

    /// The choices, with one that is set but gone.
    private func shown(_ key: String) -> [(value: String, title: String)] {
        let current = attributes.text(key)
        return choices + (current.isEmpty || choices.contains { $0.value == current } ? [] : [(current, current)])
    }

    private func choice(_ title: String, _ key: String) -> some View {
        Picker(title, selection: $attributes.text(key)) {
            if attributes.text(key).isEmpty { Text("Choose").tag("") }
            ForEach(shown(key), id: \.value) { Text($0.title).tag($0.value) }
        }
    }

    private func load() async {
        let network = TrueNASNetworkManager.shared
        do {
            switch kind {
            case .disk:
                choices = try await network.fetchDraft("vm.device.disk_choices").values.map { ($0.key, $0.value.string ?? $0.key) }.sorted { $0.1 < $1.1 }
                if isNew { parents = try await network.fetchFilesystemNames() }
            case .nic:
                choices = try await network.fetchDraft("\(owner.service).nic_attach_choices").values.sorted { $0.key < $1.key }.flatMap { $0.value.strings }.map { ($0, $0) }
            case .display:
                choices = try await network.fetchDraft("vm.device.bind_choices").values.keys.sorted().map { ($0, $0 == "0.0.0.0" ? "Every address" : $0) }
            case .pci:
                choices = try await passthrough("vm.device.passthrough_device_choices")
            case .usb:
                choices = try await passthrough(owner == .vm ? "vm.device.usb_passthrough_choices" : "container.device.usb_choices")
            case .gpu:
                choices = try await network.fetchDraft("container.device.gpu_choices").values.map { ($0.key, $0.value.string ?? "") }.sorted { $0.0 < $1.0 }
            case .cdrom, .raw, .filesystem: break
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    /// Devices the server can give away. It needs those marked critical itself.
    private func passthrough(_ method: String) async throws -> [(value: String, title: String)] {
        try await TrueNASNetworkManager.shared.fetchDraft(method).values.compactMap { key, value in
            guard let details = value.object, details["available"]?.bool != false, details["critical"]?.bool != true else { return nil }
            let capability = details["capability"]?.object ?? [:]
            let product = [capability["vendor"]?.string, capability["product"]?.string].compactMap { $0 }.joined(separator: " ")
            return (key, details["description"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? (product.isEmpty ? key : product))
        }
        .sorted { $0.title < $1.title }
    }
}

struct GibibytesField: View {
    let title: String
    @Binding var bytes: Int?
    var body: some View {
        LabeledContent(title) {
            TextField("20", value: Binding(get: { bytes.map { Double($0) / 1_073_741_824 } }, set: { bytes = $0.map { Int($0 * 1_073_741_824) } }), format: .number)
                .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
        }
    }
}

/// Where a new zvol goes, what it is called and how large it is.
struct NewZvolFields: View {
    /// The full name, such as "tank/vms/web".
    @Binding var name: String
    @Binding var size: Int?
    let parents: [String]

    private var parent: String { name.contains("/") ? String(name[..<name.lastIndex(of: "/")!]) : "" }
    private var leaf: String { name.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? "" }

    var body: some View {
        NamePicker(title: "Create in", names: parents, name: Binding(get: { parent }, set: { name = "\($0)/\(leaf)" }))
        LabeledContent("Zvol name") {
            TextField("Required", text: Binding(get: { leaf }, set: { name = "\(parent)/\($0.replacingOccurrences(of: "/", with: ""))" }))
                .multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never)
        }
        GibibytesField(title: "Size (GiB)", bytes: $size)
    }
}

extension TrueNASNetworkManager {
    /// Names of every dataset that can hold others.
    func fetchFilesystemNames() async throws -> [String] {
        struct Entry: Decodable { let id: String }
        let params = try JSONSerialization.data(withJSONObject: [[["type", "=", "FILESYSTEM"]], ["extra": ["flat": true, "properties": [String]()] as [String: Any], "order_by": ["id"]] as [String: Any]] as [Any])
        return try await call(method: "pool.dataset.query", params: params, as: [Entry].self).map(\.id)
    }
}
