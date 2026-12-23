import Foundation

/// The disks of a new pool, or those to add to one, by purpose.
nonisolated struct PoolLayout: Equatable, Sendable {
    enum Purpose: String, CaseIterable, Identifiable, Sendable {
        case data, log, cache, spare, special, dedup
        var id: String { rawValue }

        var title: String {
            switch self {
            case .data:    "Data"
            case .log:     "Log"
            case .cache:   "Cache"
            case .spare:   "Spares"
            case .special: "Metadata"
            case .dedup:   "Deduplication"
            }
        }
        var explanation: String {
            switch self {
            case .data:    "Holds the files."
            case .log:     "Speeds up synchronous writes, such as those of NFS and databases. Use fast SSDs."
            case .cache:   "Keeps a copy of often-read data on an SSD. Losing it is harmless."
            case .spare:   "Takes over by itself when a data disk fails. Must be at least as large as the data disks."
            case .special: "Holds file names and other metadata, and optionally small files. If it fails, the whole pool is lost."
            case .dedup:   "Holds the deduplication table. If it fails, the whole pool is lost."
            }
        }
        var layouts: [Layout] {
            switch self {
            case .data:    Layout.allCases
            case .special: [.mirror, .stripe, .raidz1, .raidz2, .raidz3]
            case .log, .dedup: [.mirror, .stripe]
            case .cache, .spare: [.stripe]
            }
        }
    }

    enum Layout: String, CaseIterable, Identifiable, Sendable {
        case mirror = "MIRROR", raidz1 = "RAIDZ1", raidz2 = "RAIDZ2", raidz3 = "RAIDZ3", stripe = "STRIPE"
        case draid1 = "DRAID1", draid2 = "DRAID2", draid3 = "DRAID3"
        var id: String { rawValue }

        var title: String {
            switch self {
            case .mirror: "Mirror"
            case .stripe: "Stripe (no protection)"
            default: rawValue.replacingOccurrences(of: "DRAID", with: "dRAID")
            }
        }
        var isDraid: Bool { rawValue.hasPrefix("DRAID") }
        /// Disks' worth of parity. A mirror has copies instead.
        var parity: Int { self == .mirror || self == .stripe ? 0 : Int(rawValue.suffix(1)) ?? 0 }
        var minimum: Int {
            switch self {
            case .stripe: 1
            case .mirror: 2
            default: parity + (isDraid ? 1 : 2)
            }
        }
    }

    struct Group: Equatable, Sendable {
        var layout = Layout.mirror
        var disks: [UnusedDisk] = []
        /// Disks in each VDEV. Stripes and dRAID always make one VDEV of all disks.
        var width = 2
        var draidData = 1
        var draidSpares = 0

        var vdevs: [[UnusedDisk]] {
            guard !disks.isEmpty else { return [] }
            if layout == .stripe || layout.isDraid { return [disks] }
            return stride(from: 0, to: disks.count, by: max(1, width)).map { Array(disks[$0..<min($0 + max(1, width), disks.count)]) }
        }

        var problem: String? {
            guard !disks.isEmpty else { return nil }
            if layout.isDraid {
                let needed = draidData + layout.parity + draidSpares
                return disks.count < needed ? "\(layout.title) with these settings needs at least \(needed) disks." : nil
            }
            if disks.count < layout.minimum { return "\(layout.title) needs at least \(layout.minimum) disks." }
            if layout != .stripe, width < layout.minimum || disks.count % width != 0 {
                return "\(disks.count) disks cannot be split into groups of \(width)."
            }
            return nil
        }

        /// Before the few percent ZFS keeps for itself.
        var usableBytes: Int64 {
            vdevs.reduce(0) { total, disks in
                let smallest = disks.compactMap(\.size).min() ?? 0
                switch layout {
                case .stripe: return total + disks.reduce(0) { $0 + ($1.size ?? 0) }
                case .mirror: return total + smallest
                case .raidz1, .raidz2, .raidz3: return total + smallest * Int64(max(0, disks.count - layout.parity))
                case .draid1, .draid2, .draid3:
                    let share = Double(draidData) / Double(draidData + layout.parity)
                    return total + Int64(Double(smallest) * Double(max(0, disks.count - draidSpares)) * share)
                }
            }
        }
        var hasMixedSizes: Bool { Set(disks.compactMap(\.size)).count > 1 }
    }

    var groups: [Purpose: Group] = [.data: Group()]

    subscript(purpose: Purpose) -> Group {
        get { groups[purpose] ?? Group(layout: purpose.layouts[0]) }
        set { groups[purpose] = newValue }
    }

    var used: Set<String> { Set(groups.values.flatMap { $0.disks.map(\.name) }) }
    var problems: [String] {
        var all = Purpose.allCases.compactMap { purpose in self[purpose].problem.map { "\(purpose.title): \($0)" } }
        // The server refuses this too.
        if self[.special].layout == .stripe, !self[.special].disks.isEmpty, self[.data].layout != .stripe, !self[.data].disks.isEmpty {
            all.append("Metadata: needs protection too when the data has it.")
        }
        return all
    }

    /// The server requires `data`, which is empty when only something else is added to a pool.
    var parameters: [String: Any] {
        var result: [String: Any] = ["data": [[String: Any]]()]
        for purpose in Purpose.allCases where !self[purpose].disks.isEmpty {
            let group = self[purpose]
            if purpose == .spare { result["spares"] = group.disks.map(\.name); continue }
            result[purpose.rawValue] = group.vdevs.map { disks -> [String: Any] in
                var vdev: [String: Any] = ["type": group.layout.rawValue, "disks": disks.map(\.name)]
                if group.layout.isDraid {
                    vdev["draid_data_disks"] = group.draidData
                    vdev["draid_spare_disks"] = group.draidSpares
                }
                return vdev
            }
        }
        return result
    }
}
