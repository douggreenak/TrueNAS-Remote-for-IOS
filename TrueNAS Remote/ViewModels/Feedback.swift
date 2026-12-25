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

extension LoadFailures {
    /// For something a page can be used without. A server whose version lacks the method is not a failure.
    mutating func extra<T>(_ section: String, _ result: Result<T, any Error>) -> T? {
        if case .failure(NetworkError.rpcError(-32601, _)) = result { return nil }
        return value(section, result)
    }
}

/// What the form on screen could not load, besides the thing it edits. `ServerForm` shows it.
@Observable
final class FormLoads {
    static let shared = FormLoads()
    fileprivate(set) var failures = LoadFailures()
    func clear() { failures = LoadFailures() }
}

/// Loads something a form can be used without, such as a list of choices. A failure is noted on the
/// form, except when the server's version does not have the method.
func optional<T>(_ name: String, _ operation: () async throws -> T) async -> T? {
    let result = await attempt(operation)
    return FormLoads.shared.failures.extra(name, result)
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
