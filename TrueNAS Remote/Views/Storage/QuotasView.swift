import SwiftUI

/// Space and file limits for the users and groups of a dataset.
struct QuotasView: View {
    let dataset: String
    @State private var kind = AccountQuota.Kind.user
    @State private var quotas: [AccountQuota] = []
    @State private var failures = LoadFailures()
    @State private var editing: AccountQuota?
    @State private var isAdding = false

    var body: some View {
        ItemList(items: quotas, failures: failures, section: "quotas",
                 empty: EmptyText("No Usage", icon: "person.crop.circle.badge.questionmark",
                                  detail: "No \(kind.plural) have files or quotas here."),
                 searchText: { [$0.title] },
                 sorts: [.largest("Most Used") { $0.usedBytes },
                         .text("Name") { $0.title }],
                 refresh: { await load() }) { quota in
            Button { editing = quota } label: { row(quota) }
                .buttonStyle(.plain)
                .disabled(quota.xid == 0)
                .requires("pool.dataset.set_quota")
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Show", selection: $kind) {
                Text("Users").tag(AccountQuota.Kind.user)
                Text("Groups").tag(AccountQuota.Kind.group)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.bar)
        }
        .navigationTitle("Quotas")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Quota", systemImage: "plus") { isAdding = true }.requires("pool.dataset.set_quota")
            }
        }
        .task(id: kind) {
            quotas = []
            failures = LoadFailures()
            await load()
        }
        .sheet(item: $editing) { QuotaForm(dataset: dataset, kind: kind, quota: $0) { await load() } }
        .sheet(isPresented: $isAdding) { QuotaForm(dataset: dataset, kind: kind, quota: nil) { await load() } }
        .accessNotice("pool.dataset.set_quota")
    }

    private func load() async {
        let kind = kind
        let result = await attempt { try await TrueNASNetworkManager.shared.fetchQuotas(dataset: dataset, kind: kind) }
        guard kind == self.kind else { return }
        if let value = failures.value("quotas", result) { quotas = value }
    }

    private func row(_ quota: AccountQuota) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(quota.title).font(.body.weight(.medium))
                Spacer()
                Text(quota.quota > 0 ? "\(format(quota.usedBytes)) of \(format(quota.quota))" : format(quota.usedBytes))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if quota.quota > 0 { CapacityBar(fraction: Double(quota.usedBytes) / Double(quota.quota), height: 6) }
            Text(quota.objectQuota > 0 ? "\(quota.objectsUsed) of \(quota.objectQuota) files" : "\(quota.objectsUsed) files")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary) }
}

private struct QuotaForm: View {
    let dataset: String
    let kind: AccountQuota.Kind
    let quota: AccountQuota?
    let saved: () async -> Void
    @State private var account: String
    @State private var bytes: Int64?
    @State private var objects: String

    init(dataset: String, kind: AccountQuota.Kind, quota: AccountQuota?, saved: @escaping () async -> Void) {
        self.dataset = dataset
        self.kind = kind
        self.quota = quota
        self.saved = saved
        _account = State(initialValue: quota.map { String($0.xid) } ?? "")
        _bytes = State(initialValue: quota.flatMap { $0.quota > 0 ? $0.quota : nil })
        _objects = State(initialValue: quota.flatMap { $0.objectQuota > 0 ? String($0.objectQuota) : nil } ?? "")
    }

    var body: some View {
        ServerForm(title: quota == nil ? "Add Quota" : "Edit Quota", submitLabel: "Save", shownFields: [],
                   canSubmit: !account.trimmingCharacters(in: .whitespaces).isEmpty
                       && (objects.isEmpty || Int64(objects) != nil)) {
            try await TrueNASNetworkManager.shared.setQuota(dataset: dataset, kind: kind,
                                                            account: account.trimmingCharacters(in: .whitespaces),
                                                            bytes: bytes ?? 0, objects: Int64(objects) ?? 0)
            Notices.shared.show("Quota saved")
            await saved()
        } fields: { _ in
            Section {
                if let quota {
                    LabeledContent(kind.title, value: quota.title)
                } else {
                    TextField("\(kind.title) name or ID", text: $account)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("quotaAccount")
                }
                SizeField("Space", bytes: $bytes)
                LabeledContent("Files") {
                    TextField("Files", text: $objects, prompt: Text("None"))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
            } footer: { Text("Leave a limit empty to remove it.") }
        }
    }
}
