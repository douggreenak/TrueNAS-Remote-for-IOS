import Foundation
import Observation

/// Follows the server jobs started from this app until they finish.
@Observable
final class JobCenter {
    static let shared = JobCenter()

    struct Job: Identifiable {
        let id: Int
        let title: String
        var percent: Double?
        var detail: String?
        var abortable = false
    }

    private(set) var jobs: [Job] = []

    @ObservationIgnored private let network = TrueNASNetworkManager.shared

    /// Returns when the job succeeds and throws the server's reason when it does not.
    /// There is no overall time limit: a replication can run for hours.
    func follow(_ id: Int, title: String, every interval: Duration = .seconds(1)) async throws {
        jobs.append(Job(id: id, title: title))
        defer { jobs.removeAll { $0.id == id } }

        var missing = 0, failures = 0
        while true {
            let status: TrueNASNetworkManager.JobStatus?
            do {
                status = try await network.jobStatus(id)
                failures = 0
            } catch {
                // A dropped connection says nothing about the job; try again.
                failures += 1
                if failures >= 5 { throw error }
                try await Task.sleep(for: interval)
                continue
            }

            switch status?.state {
            case "SUCCESS":
                return
            case "FAILED":
                throw NetworkError.rpcError(-32001, status?.error ?? "\(title) failed")
            case "ABORTED":
                throw NetworkError.rpcError(-32001, "\(title) was aborted")
            case nil:
                missing += 1
                if missing >= 5 {
                    throw NetworkError.connectionFailed("The server no longer lists this job, so its result is unknown")
                }
            default:
                if let i = jobs.firstIndex(where: { $0.id == id }) {
                    jobs[i].percent   = status?.progress?.percent
                    jobs[i].detail    = status?.progress?.description
                    jobs[i].abortable = status?.abortable ?? false
                }
            }
            try await Task.sleep(for: interval)
        }
    }

    /// Progress as the server announces it, ahead of the next poll. Completion is
    /// still decided by `follow`.
    func apply(event params: Data) {
        nonisolated struct Event: Decodable {
            struct Fields: Decodable {
                struct Progress: Decodable { let percent: Double?; let description: String? }
                let id: Int
                let progress: Progress?
                let abortable: Bool?
            }
            let fields: Fields
        }
        guard let fields = try? JSONDecoder().decode(Event.self, from: params).fields,
              let i = jobs.firstIndex(where: { $0.id == fields.id }) else { return }
        jobs[i].percent   = fields.progress?.percent ?? jobs[i].percent
        jobs[i].detail    = fields.progress?.description ?? jobs[i].detail
        jobs[i].abortable = fields.abortable ?? jobs[i].abortable
    }

    func abort(_ job: Job) async throws {
        try await network.abortJob(job.id)
    }
}
