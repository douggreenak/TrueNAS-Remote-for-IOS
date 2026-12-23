import SwiftUI

struct PoolDetailView: View {
    let pool: StoragePool
    @Environment(StorageViewModel.self) private var vm
    @State private var showScrubAlert = false
    @State private var pending: PendingAction?
    @State private var isExporting = false
    @State private var isAdding = false
    @State private var isUpgraded: Bool?
    @Environment(\.dismiss) private var dismiss

    // Always read from the live ViewModel so disk enrichment (model/serial/temp)
    // is reflected even when this view was navigated to before a full refresh.
    private var livePool: StoragePool {
        vm.pools.first(where: { $0.id == pool.id }) ?? pool
    }

    var body: some View {
        List {
            // ── Health banner ─────────────────────────────────────────
            Section {
                HStack(spacing: 14) {
                    Image(systemName: pool.status.icon)
                        .font(.system(size: 36))
                        .foregroundStyle(pool.status.color)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pool.status.label)
                            .font(.title2.bold())
                            .foregroundStyle(pool.status.color)
                        HStack(spacing: 12) {
                            InlineLabel("\(livePool.disks.count) disk\(livePool.disks.count == 1 ? "" : "s")",
                                  systemImage: "internaldrive")
                                .font(.caption).foregroundStyle(.secondary)
                            InlineLabel("\(livePool.vdevs.count) VDEV\(livePool.vdevs.count == 1 ? "" : "s")",
                                  systemImage: "cylinder.split.1x2")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if pool.totalErrors > 0 {
                        VStack(spacing: 2) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("\(pool.totalErrors) error\(pool.totalErrors == 1 ? "" : "s")")
                                .font(.caption2.bold()).foregroundStyle(.orange)
                        }
                    }
                }
                .padding(.vertical, 6)
            }

            // ── Capacity ──────────────────────────────────────────────
            Section("Capacity") {
                LabeledContent("Total",     value: pool.formattedTotal).textSelection(.enabled)
                LabeledContent("Used",      value: pool.formattedUsed).textSelection(.enabled)
                LabeledContent("Free",      value: pool.formattedFree).textSelection(.enabled)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Usage")
                        Spacer()
                        Text(String(format: "%.1f%%", pool.usedFraction * 100))
                            .foregroundStyle(.secondary)
                    }
                    CapacityBar(fraction: pool.usedFraction)
                }
            }

            // ── Errors ───────────────────────────────────────────────
            if pool.totalErrors > 0 {
                Section("Errors") {
                    HStack {
                        Text("Read")
                        Spacer()
                        Text("\(pool.readErrors)")
                            .foregroundStyle(pool.readErrors > 0 ? Color.red : Color.secondary)
                            .fontWeight(pool.readErrors > 0 ? .semibold : .regular)
                    }
                    HStack {
                        Text("Write")
                        Spacer()
                        Text("\(pool.writeErrors)")
                            .foregroundStyle(pool.writeErrors > 0 ? Color.red : Color.secondary)
                            .fontWeight(pool.writeErrors > 0 ? .semibold : .regular)
                    }
                    HStack {
                        Text("Checksum")
                        Spacer()
                        Text("\(pool.checksumErrors)")
                            .foregroundStyle(pool.checksumErrors > 0 ? Color.orange : Color.secondary)
                            .fontWeight(pool.checksumErrors > 0 ? .semibold : .regular)
                    }
                }
            }

            if livePool.status == .offline, AccountAccess.shared.isAtLeast(27) {
                Section {
                    Button("Import Again", systemImage: "arrow.clockwise") {
                        vm.runInBackground("Import \(pool.name)", done: "\(pool.name) imported") { try await $0.reimportPool(id: pool.id) }
                    }
                    .requires("pool.reimport")
                } footer: { Text("Unlock self-encrypting drives first, from their pages under Disks.") }
            }

            // ── Scrub or resilver ────────────────────────────────────
            maintenance

            // ── VDEVs ────────────────────────────────────────────────
            if !livePool.vdevs.isEmpty {
                Section("VDEVs") {
                    ForEach(livePool.vdevs) { vdev in
                        NavigationLink { VDEVDetailView(poolID: pool.id, vdevID: vdev.id) } label: { VDEVRow(vdev: vdev) }
                    }
                }
            }

            // ── Disks ────────────────────────────────────────────────
            if !livePool.disks.isEmpty {
                Section("Disks (\(livePool.disks.count))") {
                    ForEach(livePool.disks) { disk in
                        DiskRow(disk: disk)
                    }
                }
            }

            management
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .tightTop()
        .navigationTitle(livePool.name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .errorAlert(Bindable(vm).errorMessage)
        .task {
            await vm.refresh()
            isUpgraded = try? await TrueNASNetworkManager.shared.isPoolUpgraded(id: pool.id)
        }
        .accessNotice("pool.export")
        .confirmation($pending)
        .sheet(isPresented: $isAdding) { PoolWizard(pool: livePool, vm: vm) }
        .sheet(isPresented: $isExporting) { ExportPoolForm(pool: livePool, vm: vm) }
        .onChange(of: vm.pools.contains { $0.id == pool.id }) { _, exists in if !exists { dismiss() } }
        .alert("Start Scrub?", isPresented: $showScrubAlert) {
            Button("Scrub", role: .destructive) { Task { await vm.scrub(pool: livePool) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A scrub will check all data on \"\(livePool.name)\" for errors. This may take hours.")
        }
    }

    private var management: some View {
        Section("Pool") {
            if let autotrim = livePool.autotrim {
                Toggle("Automatic TRIM", isOn: Binding(get: { autotrim }, set: { on in
                    Task {
                        await vm.changeDisk(on ? "Automatic TRIM is on" : "Automatic TRIM is off") {
                            let job = try await $0.setAutotrim(pool: pool.id, on: on)
                            try await JobCenter.shared.follow(job, title: "Update \(pool.name)")
                        }
                    }
                }))
                .requires("pool.update")
            }
            Button("Add Disks", systemImage: "plus") { isAdding = true }.requires("pool.update")
            if AccountAccess.shared.isAtLeast(27) {
                Button("Load Metadata into Memory", systemImage: "memorychip") {
                    vm.runInBackground("Load metadata of \(pool.name)", done: "Metadata of \(pool.name) is in memory") { try await $0.prefetchPool(name: pool.name) }
                }
                .requires("pool.prefetch")
            }
            Button("Use Space of Larger Disks", systemImage: "arrow.up.left.and.arrow.down.right") {
                pending = PendingAction(title: "Expand Pool", target: pool.name,
                                        effects: ["The pool grows to fill its disks. This helps after every disk of a VDEV was replaced by a larger one.",
                                                  "It cannot be made smaller again."],
                                        button: "Expand") {
                    vm.runInBackground("Expand \(pool.name)", done: "\(pool.name) expanded") { try await $0.expandPool(id: pool.id) }
                }
            }
            .requires("pool.expand")
            if isUpgraded == false {
                Button("Upgrade Pool", systemImage: "arrow.up.circle") {
                    pending = PendingAction(title: "Upgrade Pool", target: pool.name,
                                            effects: ["The pool gets the newest ZFS features.",
                                                      "Older TrueNAS versions can then no longer open it, so going back to one is not possible."],
                                            button: "Upgrade") {
                        Task {
                            await vm.changeDisk("\(pool.name) upgraded") { try await $0.upgradePool(id: pool.id) }
                            isUpgraded = try? await TrueNASNetworkManager.shared.isPoolUpgraded(id: pool.id)
                        }
                    }
                }
                .requires("pool.upgrade")
            }
            Button("Export or Destroy", systemImage: "eject", role: .destructive) { isExporting = true }
                .requires("pool.export")
        }
        .disabled(vm.isActing)
    }

    private var maintenance: some View {
        Section("Maintenance") {
            if let scan = livePool.scan, scan.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(scan.name) \(scan.isPaused ? "paused" : "running")")
                        Spacer()
                        Text(scan.progressText).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ProgressView(value: min(max((scan.percentage ?? 0) / 100, 0), 1))
                }
                .accessibilityElement(children: .combine)
                if !scan.isResilver {
                    if scan.isPaused {
                        Button("Resume Scrub", systemImage: "play") { Task { await vm.scrub(pool: livePool) } }
                            .requires("pool.scrub.scrub")
                    } else {
                        Button("Pause Scrub", systemImage: "pause") { Task { await vm.pauseScrub(of: livePool) } }
                            .requires("pool.scrub.scrub")
                    }
                    Button("Stop Scrub", systemImage: "stop", role: .destructive) { Task { await vm.stopScrub(of: livePool) } }
                        .requires("pool.scrub.scrub")
                }
            } else {
                let name = livePool.scan?.name ?? "Scrub"
                if let date = livePool.lastScrub {
                    LabeledContent("Last \(name)") {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(date, format: .dateTime.month(.abbreviated).day().year()).font(.subheadline)
                            Text(date.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    LabeledContent("Last Scrub", value: "Never")
                }
                if let state = livePool.lastScrubStatus {
                    let errors = livePool.scan?.errors ?? 0
                    LabeledContent("Result") {
                        Text(errors > 0 ? "\(errors) error\(errors == 1 ? "" : "s")" : state.capitalized)
                            .foregroundStyle(errors > 0 ? Color.red : state == "FINISHED" ? .green : .secondary)
                    }
                }
                if vm.scrubbingPoolIDs.contains(pool.id) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Starting scrub…").foregroundStyle(.secondary)
                    }
                } else {
                    Button("Start Scrub", systemImage: "wand.and.sparkles") { showScrubAlert = true }
                        .requires("pool.scrub.scrub")
                }
            }
        }
        .disabled(vm.isActing)
        .task(id: livePool.scan?.isRunning == true || vm.scrubbingPoolIDs.contains(pool.id)) {
            guard livePool.scan?.isRunning == true || vm.scrubbingPoolIDs.contains(pool.id) else { return }
            while !Task.isCancelled {
                await vm.refreshScans()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

// MARK: - Sub-views
private struct VDEVRow: View {
    let vdev: VDEV
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: vdev.type.icon)
                .foregroundStyle(vdev.status.color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(vdev.type.label).font(.subheadline.weight(.medium))
                Text("\(vdev.disks.count) disk\(vdev.disks.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            InlineLabel(vdev.status.label, systemImage: vdev.status == .online
                  ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.caption.bold())
                .foregroundStyle(vdev.status.color)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(vdev.status.color.opacity(0.1), in: Capsule())
        }
    }
}

private struct DiskRow: View {
    let disk: Disk
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "internaldrive.fill").foregroundStyle(.tint)
                Text(disk.id).font(.headline)
                Spacer()
                if disk.smartStatus != .unknown {
                    InlineLabel(disk.smartStatus == .passed ? "SMART OK" : "SMART FAIL", systemImage: disk.smartStatus.icon)
                        .font(.caption.bold())
                        .foregroundStyle(disk.smartStatus.color)
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(disk.model).font(.caption).foregroundStyle(.secondary)
                    Text("S/N: \(disk.serial)").font(.caption2).foregroundStyle(.tertiary).textSelection(.enabled)
                }
                Spacer()
                if let t = disk.temperature {
                    InlineLabel("\(t)°C", systemImage: "thermometer.medium")
                        .font(.caption).foregroundStyle(disk.temperatureColor)
                }
            }
            if disk.totalErrors > 0 {
                InlineLabel("\(disk.totalErrors) error(s)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    let tb: Int64 = 1_099_511_627_776
    let disks = [
        Disk(id: "sda", serial: "WD-WXB1A34TPZ8F", model: "WDC WD80EAZZ", size: tb,
             temperature: 38, poolName: "tank", smartStatus: .passed,
             readErrors: 0, writeErrors: 0, checksumErrors: 0, smartResults: []),
        Disk(id: "sdb", serial: "WD-WXB1A34TRK9G", model: "WDC WD80EAZZ", size: tb,
             temperature: nil, poolName: "tank", smartStatus: .unknown,
             readErrors: 1, writeErrors: 0, checksumErrors: 2, smartResults: [])
    ]
    NavigationStack {
        PoolDetailView(pool: StoragePool(
            id: 1, name: "tank", status: .degraded,
            usedBytes: Int64(3.2 * Double(tb)), totalBytes: Int64(7.2 * Double(tb)),
            freeBytes: Int64(4.0 * Double(tb)),
            vdevs: [VDEV(id: "v0", type: .data, status: .degraded, disks: disks)],
            disks: disks, readErrors: 1, writeErrors: 0, checksumErrors: 2,
            lastScrub: Date(), lastScrubStatus: "FINISHED"
        ))
    }
    .environment(StorageViewModel())
}
