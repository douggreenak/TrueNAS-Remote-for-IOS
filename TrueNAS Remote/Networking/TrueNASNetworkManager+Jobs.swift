import Foundation

extension TrueNASNetworkManager {

    nonisolated struct JobStatus: Decodable {
        struct Progress: Decodable { let percent: Double?; let description: String? }
        let state: String
        let error: String?
        let abortable: Bool?
        let progress: Progress?
    }

    /// `nil` when the server has no job with this ID.
    func jobStatus(_ id: Int) async throws -> JobStatus? {
        let params = try JSONSerialization.data(withJSONObject: [[["id", "=", id]]])
        return try await call(method: "core.get_jobs", params: params, as: [JobStatus].self).first
    }

    /// The newest jobs. Accounts that are not full administrators only see their own.
    func fetchJobs(limit: Int = 100) async throws -> [ServerJob] {
        let params = try JSONSerialization.data(withJSONObject: [[], ["order_by": ["-id"], "limit": limit]] as [Any])
        return try await call(method: "core.get_jobs", params: params, as: [ServerJob].self)
    }

    /// Returns the ID to unsubscribe with.
    func subscribe(to event: String) async throws -> String {
        let params = try JSONSerialization.data(withJSONObject: [event])
        return try await call(method: "core.subscribe", params: params, as: String.self)
    }

    func unsubscribe(_ id: String) async throws {
        let params = try JSONSerialization.data(withJSONObject: [id])
        try await call(method: "core.unsubscribe", params: params)
    }

    func abortJob(_ id: Int) async throws {
        let params = try JSONSerialization.data(withJSONObject: [id])
        try await call(method: "core.job_abort", params: params)
    }
}
