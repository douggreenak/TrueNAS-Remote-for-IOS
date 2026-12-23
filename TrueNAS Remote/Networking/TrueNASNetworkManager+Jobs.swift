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

    func abortJob(_ id: Int) async throws {
        let params = try JSONSerialization.data(withJSONObject: [id])
        try await call(method: "core.job_abort", params: params)
    }
}
