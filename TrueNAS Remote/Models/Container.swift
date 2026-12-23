import Foundation

/// A Linux container (LXC).
struct Container: Identifiable {
    let id: String
    let name: String
    let description: String
    var status: VMState
    let memoryBytes: Int64?    // nil when unlimited
    let autostart: Bool

    var formattedMemory: String {
        memoryBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .binary) } ?? "No memory limit"
    }
}
