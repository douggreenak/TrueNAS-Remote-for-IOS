import Foundation
import SwiftUI

/// One entry of `core.get_jobs`, or the `fields` of its change events.
nonisolated struct ServerJob: Decodable, Identifiable {
    struct Progress: Decodable { let percent: Double?; let description: String? }
    struct When: Decodable {
        let date: Date?
        init(from decoder: Decoder) throws { date = try? decodeBSONDate(from: decoder) }
    }

    let id: Int
    let method: String
    let description: String?
    let state: String
    let progress: Progress?
    let abortable: Bool?
    let transient: Bool?
    let error: String?
    let logsExcerpt: String?
    let timeStarted: When?
    let timeFinished: When?

    var isRunning: Bool { state == "RUNNING" || state == "WAITING" }
    var title: String { description.flatMap { $0.isEmpty ? nil : $0 } ?? method }
    var stateLabel: String { state == "SUCCESS" ? "Succeeded" : state.capitalized }

    /// The line under the title.
    var summary: String {
        if isRunning {
            let detail = progress?.description ?? ""
            let percent = progress?.percent.map { "\(Int($0))%" }
            return [percent, detail.isEmpty ? stateLabel : detail].compactMap { $0 }.joined(separator: " · ")
        }
        let when = timeFinished?.date?.formatted(.relative(presentation: .named))
        return [stateLabel, when].compactMap { $0 }.joined(separator: " · ")
    }

    var icon: String {
        switch state {
        case "SUCCESS": "checkmark.circle.fill"
        case "FAILED":  "xmark.octagon.fill"
        case "ABORTED": "stop.circle.fill"
        case "WAITING": "clock"
        default:        "arrow.triangle.2.circlepath"
        }
    }

    var color: Color {
        switch state {
        case "SUCCESS": .green
        case "FAILED":  .red
        case "ABORTED": .orange
        default:        .blue
        }
    }
}
