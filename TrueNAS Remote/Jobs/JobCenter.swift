import Foundation
import Observation

/// The server's jobs, and the progress of those started from this app.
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

    /// Started from this app and not finished.
    private(set) var jobs: [Job] = []

    /// Everything the server lists, newest first.
    private(set) var serverJobs: [ServerJob] = []
    private(set) var failures = LoadFailures()

    var runningCount: Int {
        Set(serverJobs.filter(\.isRunning).map(\.id)).union(jobs.map(\.id)).count
    }

    @ObservationIgnored private let network = TrueNASNetworkManager.shared

    /// Starts work that may take minutes. Returns once it is done or well under way, so that a form
    /// can close; throws if it fails at once, so that the form can say why.
    func launch(_ method: String, _ params: Data, title: String, patience: Duration = .seconds(6), succeeded: @escaping () -> Void = {}, then done: @escaping () async -> Void = {}) async throws {
        let id = try await network.call(method: method, params: params, as: Int.self)
        final class Progress { var outcome: Result<Void, any Error>?; var isLate = false }
        let progress = Progress()
        Task {
            let result = await attempt { try await follow(id, title: title) }
            progress.outcome = result
            if case .success = result { Notices.shared.show("\(title): done"); succeeded() }
            else if progress.isLate { Notices.shared.show("\(title) failed. Activity shows why.") }
            await done()
        }
        let deadline = ContinuousClock.now + patience
        while progress.outcome == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(200)) }
        progress.isLate = true
        try progress.outcome?.get()
    }

    /// Returns when the job succeeds and throws the server's reason when it does not.
    /// There is no overall time limit: a replication can run for hours.
    func follow(_ id: Int, title: String, every interval: Duration = .seconds(1)) async throws {
        jobs.append(Job(id: id, title: title))
        defer {
            jobs.removeAll { $0.id == id }
            Task { await refresh() }
        }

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

    func refresh() async {
        let result = await attempt { try await network.fetchJobs() }
        if let value = failures.value("jobs", result) { serverJobs = value.filter { $0.transient != true } }
    }

    /// Call when switching servers: job numbers mean nothing on another server.
    func reset() { serverJobs = [] }

    /// Changes as the server announces them, ahead of the next poll. Whether a followed
    /// job is finished is still decided by `follow`.
    func apply(event params: Data) {
        nonisolated struct Event: Decodable { let fields: ServerJob }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let job = try? decoder.decode(Event.self, from: params).fields else { return }

        if job.transient != true {
            if let i = serverJobs.firstIndex(where: { $0.id == job.id }) {
                serverJobs[i] = job
            } else {
                serverJobs.insert(job, at: serverJobs.firstIndex { $0.id < job.id } ?? serverJobs.endIndex)
            }
        }
        if let i = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[i].percent   = job.progress?.percent ?? jobs[i].percent
            jobs[i].detail    = job.progress?.description ?? jobs[i].detail
            jobs[i].abortable = job.abortable ?? jobs[i].abortable
        }
    }

    func abort(_ job: Job) async throws { try await abort(id: job.id) }

    func abort(id: Int) async throws {
        try await network.abortJob(id)
        await refresh()
    }
}
