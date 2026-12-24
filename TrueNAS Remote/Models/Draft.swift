import SwiftUI

/// Any JSON value. Keys inside keep the server's spelling.
nonisolated enum JSONValue: Codable, Hashable, Sendable {
    case null, bool(Bool), int(Int64), double(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null:          try c.encodeNil()
        case .bool(let v):   try c.encode(v)
        case .int(let v):    try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v):  try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    var bool: Bool? { if case .bool(let v) = self { v } else { nil } }
    var int: Int64? { if case .int(let v) = self { v } else { nil } }
    var double: Double? { if case .double(let v) = self { v } else { nil } }
    var string: String? { if case .string(let v) = self { v } else { nil } }
    var array: [JSONValue]? { if case .array(let v) = self { v } else { nil } }
    var object: [String: JSONValue]? { if case .object(let v) = self { v } else { nil } }
    var strings: [String] { array?.compactMap(\.string) ?? [] }

    /// For `JSONSerialization`.
    var any: Any {
        switch self {
        case .null:          NSNull()
        case .bool(let v):   v
        case .int(let v):    v
        case .double(let v): v
        case .string(let v): v
        case .array(let v):  v.map(\.any)
        case .object(let v): v.mapValues(\.any)
        }
    }
}

/// The settings of something on the server, under the server's own names, while a form edits
/// them. Values the form does not know are kept, and only what changed is sent.
nonisolated struct Draft: Codable, Equatable, Sendable {
    var values: [String: JSONValue]

    init(_ values: [String: JSONValue] = [:]) { self.values = values }
    init(from decoder: Decoder) throws { values = try decoder.singleValueContainer().decode([String: JSONValue].self) }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(values)
    }

    subscript(key: String) -> JSONValue {
        get { values[key] ?? .null }
        set { values[key] = newValue }
    }
    func has(_ key: String) -> Bool { values[key] != nil }

    func bool(_ key: String) -> Bool { self[key].bool ?? false }
    func text(_ key: String) -> String { self[key].string ?? self[key].int.map(String.init) ?? "" }
    func strings(_ key: String) -> [String] { self[key].strings }

    func changes(from old: Draft) -> Draft { Draft(values.filter { old.values[$0.key] != $0.value }) }
    var isEmpty: Bool { values.isEmpty }
    var any: [String: Any] { values.mapValues(\.any) }
}

extension Binding where Value == Draft {
    func bool(_ key: String) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue.bool(key) }, set: { wrappedValue[key] = .bool($0) })
    }
    /// `emptyAsNull` for settings that the server wants to be null rather than "".
    func text(_ key: String, emptyAsNull: Bool = false) -> Binding<String> {
        Binding<String>(get: { wrappedValue.text(key) }, set: { new in
            // A field may report its text again on focus, which must not turn null into "".
            guard new != wrappedValue.text(key) else { return }
            wrappedValue[key] = new.isEmpty && emptyAsNull ? .null : .string(new)
        })
    }
    func number(_ key: String) -> Binding<Int?> {
        Binding<Int?>(get: { wrappedValue[key].int.map(Int.init) }, set: { wrappedValue[key] = $0.map { .int(Int64($0)) } ?? .null })
    }
    func strings(_ key: String) -> Binding<[String]> {
        Binding<[String]>(get: { wrappedValue.strings(key) }, set: { wrappedValue[key] = .array($0.map(JSONValue.string)) })
    }
    func object(_ key: String) -> Binding<Draft> {
        Binding<Draft>(get: { Draft(wrappedValue[key].object ?? [:]) }, set: { wrappedValue[key] = .object($0.values) })
    }
}

extension TrueNASNetworkManager {
    /// The settings `method` returns, unchanged.
    func fetchDraft(_ method: String) async throws -> Draft { try await call(method: method, as: Draft.self) }

    func create(_ method: String, _ draft: Draft) async throws { try await send(method, [draft.any]) }
    func createReturningID(_ method: String, _ draft: Draft) async throws -> Int64 {
        struct Created: Decodable { let id: Int64 }
        return try await call(method: method, params: JSONSerialization.data(withJSONObject: [draft.any]), as: Created.self).id
    }
    func update(_ method: String, id: Int, _ changes: Draft) async throws { try await send(method, [id, changes.any]) }
    /// Creates or updates and returns what the server answered, which may hold a new secret.
    func submit(_ method: String, id: Int64?, _ draft: Draft) async throws -> Draft {
        let params: [Any] = id.map { [$0, draft.any] } ?? [draft.any]
        let data = try await call(method: method, params: JSONSerialization.data(withJSONObject: params))
        return (try? JSONDecoder().decode(Draft.self, from: data)) ?? Draft()
    }
    func updateConfig(_ method: String, _ changes: Draft) async throws { try await send(method, [changes.any]) }
    func remove(_ method: String, id: Int) async throws { try await send(method, [id]) }
    func removeForced(_ method: String, id: Int) async throws { try await send(method, [id, ["force": true]]) }
}
