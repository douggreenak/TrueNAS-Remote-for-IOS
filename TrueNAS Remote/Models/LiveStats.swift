import Foundation

/// The `fields` of a `reporting.realtime` event. The server sends more than this.
nonisolated struct LiveStats: Decodable {
    struct CPU: Decodable { let usage: Double?; let temp: Double? }
    struct Memory: Decodable {
        let physicalMemoryTotal: Int64?
        let physicalMemoryAvailable: Int64?
        let arcSize: Int64?
    }
    struct Interface: Decodable {
        let linkState: String?
        let receivedBytesRate: Double?
        let sentBytesRate: Double?
    }

    let cpu: [String: CPU]?              // "cpu" is the whole machine, "cpu0"… the cores
    let memory: Memory?
    let interfaces: [String: Interface]?

    var receivedPerSecond: Double { total(\.receivedBytesRate) }
    var sentPerSecond: Double { total(\.sentBytesRate) }

    private func total(_ rate: KeyPath<Interface, Double?>) -> Double {
        (interfaces ?? [:]).values.reduce(0) { $0 + ($1[keyPath: rate] ?? 0) }
    }
}
