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

    func abort(_ job: Job) async throws {
        try await network.abortJob(job.id)
    }
}
