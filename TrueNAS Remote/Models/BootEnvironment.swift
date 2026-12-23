import Foundation
import SwiftUI

struct BootEnvironment: Identifiable {
    let id: String           // name
    let name: String
    let created: Date
    let size: Int64          // bytes
    /// What the server runs now.
    var isRunning: Bool
    /// What it starts from next.
    var isNext: Bool
    var canActivate = true
    var keepForever: Bool

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .binary)
    }

    var formattedDate: String {
        created.formatted(date: .abbreviated, time: .omitted)
    }
}
