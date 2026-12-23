import Foundation
import Observation

/// Runs one part of a screen's load so that its failure does not take the others with it.
func attempt<T>(_ operation: () async throws -> T) async -> Result<T, any Error> {
    do { return .success(try await operation()) }
    catch { return .failure(error) }
}

/// Which parts of a screen could not be loaded, and why.
struct LoadFailures: Equatable {
    struct Item: Equatable, Identifiable {
        let section: String
        let message: String
        var id: String { section }
    }

    private(set) var items: [Item] = []
    /// Sections that have loaded at least once, so an empty one really is empty.
    private(set) var loaded: Set<String> = []
    private var cancelled: Set<String> = []

    /// False while something failed or was cancelled, and so still needs loading.
    var isComplete: Bool { items.isEmpty && cancelled.isEmpty }

    /// The loaded value, or `nil` after noting what went wrong.
    mutating func value<T>(_ section: String, _ result: Result<T, any Error>) -> T? {
        items.removeAll { $0.section == section }
        cancelled.remove(section)
        switch result {
        case .success(let value):
            loaded.insert(section)
            return value
        case .failure(let error):
            if error is CancellationError {
                cancelled.insert(section)
            } else {
                items.append(Item(section: section, message: error.localizedDescription))
            }
            return nil
        }
    }
}

/// A short confirmation that something the user asked for was done.
@Observable
final class Notices {
    static let shared = Notices()
    private(set) var message: String?
    @ObservationIgnored private var clearing: Task<Void, Never>?

    func show(_ text: String) {
        message = text
        clearing?.cancel()
        clearing = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { message = nil }
        }
    }
}
