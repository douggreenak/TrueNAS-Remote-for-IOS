import Foundation

/// One question an app asks before it is installed. Answers are a tree with the same shape.
nonisolated struct AppQuestion: Decodable, Sendable {
    nonisolated struct Choice: Decodable, Sendable { let value: JSONValue; let description: String? }
    nonisolated struct Schema: Decodable, Sendable {
        var type: String
        var `default`: JSONValue?
        var required: Bool?
        var hidden: Bool?
        var `private`: Bool?
        var immutable: Bool?
        var null: Bool?
        var `enum`: [Choice]?
        var attrs: [AppQuestion]?
        var items: [AppQuestion]?
        /// Such as [["mode", "=", "custom"]], about answers beside this one.
        var showIf: [[JSONValue]]?
        var min: Int64?
        var max: Int64?
        var minLength: Int?
    }
    var variable: String
    let label: String?
    let description: String?
    let group: String?
    var schema: Schema

    var title: String { label.flatMap { $0.isEmpty ? nil : $0 } ?? variable.replacingOccurrences(of: "_", with: " ").capitalized }

    /// What the answer starts as. Nil when the app suggests nothing.
    var initial: JSONValue? {
        switch schema.type {
        case "dict":
            if schema.default == .null { return .null }
            let given = schema.default?.object ?? [:]
            return .object(Self.initial(of: schema.attrs ?? []).merging(given) { $1 })
        case "list":    return schema.default ?? .array([])
        case "boolean": return schema.default ?? .bool(false)
        default:        return schema.default
        }
    }

    static func initial(of questions: [AppQuestion]) -> [String: JSONValue] {
        questions.reduce(into: [:]) { if let value = $1.initial { $0[$1.variable] = value } }
    }

    /// Fills in what `answers` leaves open, for settings an older version of an app did not have.
    static func complete(_ answers: [String: JSONValue], for questions: [AppQuestion]) -> [String: JSONValue] {
        var result = answers
        for question in questions {
            if question.schema.type == "dict", let inner = answers[question.variable]?.object {
                result[question.variable] = .object(complete(inner, for: question.schema.attrs ?? []))
            } else if answers[question.variable] == nil, let value = question.initial { result[question.variable] = value }
        }
        return result
    }

    /// Whether the answers beside it call for this question.
    func applies(to answers: [String: JSONValue]) -> Bool {
        guard schema.hidden != true else { return false }
        return (schema.showIf ?? []).allSatisfy { condition in
            guard condition.count == 3, let path = condition[0].string, let comparison = condition[1].string else { return true }
            var value: JSONValue? = .object(answers)
            for step in path.split(separator: ".") { value = value?.object?[String(step)] }
            let found = value ?? .null, wanted = condition[2]
            switch comparison {
            case "=":   return found == wanted
            case "!=":  return found != wanted
            case "in":  return wanted.array?.contains(found) ?? false
            case "nin": return !(wanted.array?.contains(found) ?? false)
            case "^":   return wanted.string.map { found.string?.hasPrefix($0) ?? false } ?? true
            case ">":   return (found.int ?? .min) > (wanted.int ?? .max)
            case "<":   return (found.int ?? .max) < (wanted.int ?? .min)
            case ">=":  return (found.int ?? .min) >= (wanted.int ?? .max)
            case "<=":  return (found.int ?? .max) <= (wanted.int ?? .min)
            default:    return true
            }
        }
    }

    /// The answers to send: only to questions that apply, and nothing for those left open.
    static func payload(_ answers: [String: JSONValue], for questions: [AppQuestion]) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for question in questions where question.schema.hidden == true || question.applies(to: answers) {
            if let value = question.payload(of: answers[question.variable]) { result[question.variable] = value }
        }
        return result
    }

    private func payload(of answer: JSONValue?) -> JSONValue? {
        guard let answer else { return nil }
        if schema.type == "dict", let inner = answer.object {
            guard let attrs = schema.attrs, !attrs.isEmpty else { return answer }
            return .object(Self.payload(inner, for: attrs))
        }
        if schema.type == "list", let list = answer.array, let item = schema.items?.first { return .array(list.compactMap { item.payload(of: $0) }) }
        // Null is only an answer where the app allows it.
        if answer == .null, schema.null != true, schema.default != .null { return nil }
        if answer == .string(""), schema.default == nil, schema.required != true { return nil }
        return answer
    }

    /// Titles of questions that still need an answer, or a different one.
    static func problems(in answers: [String: JSONValue], for questions: [AppQuestion]) -> [String] {
        questions.filter { $0.applies(to: answers) }.flatMap { $0.problems(with: answers[$0.variable]) }
    }

    func problems(with answer: JSONValue?) -> [String] {
        let answer = answer ?? .null
        if schema.type == "dict" { return answer.object.map { Self.problems(in: $0, for: schema.attrs ?? []) } ?? [] }
        if schema.type == "list" {
            let list = answer.array ?? []
            return (schema.required == true && list.isEmpty ? [title] : []) + (schema.items?.first.map { item in list.flatMap { item.problems(with: $0) } } ?? [])
        }
        let isMissing = answer == .null || answer == .string("")
        if schema.required == true, isMissing, schema.null != true { return [title] }
        if let number = answer.int, number < schema.min ?? .min || number > schema.max ?? .max { return [title] }
        if let text = answer.string, !text.isEmpty, text.count < schema.minLength ?? 0 { return [title] }
        return []
    }
}

nonisolated struct AppSchema: Decodable, Sendable {
    nonisolated struct Group: Decodable, Sendable { let name: String; let description: String? }
    let groups: [Group]?
    let questions: [AppQuestion]
}

/// An app in the catalog.
nonisolated struct CatalogApp: Decodable, Identifiable, Sendable {
    let name: String
    let title: String
    let description: String?
    let train: String
    let iconUrl: String?
    let categories: [String]?
    let tags: [String]?
    let latestAppVersion: String?
    let installed: Bool?
    let recommended: Bool?
    let popularityRank: Int?
    let home: String?
    let healthy: Bool?
    var id: String { "\(train)/\(name)" }
}

nonisolated struct CatalogVersions: Decodable, Sendable {
    nonisolated struct Version: Decodable, Sendable {
        let version: String?
        let humanVersion: String?
        let healthy: Bool?
        let supported: Bool?
        let schema: AppSchema?
    }
    let versions: [String: Version]

    /// Newest first.
    var sorted: [(name: String, details: Version)] {
        versions.map { ($0.key, $0.value) }.sorted { $0.0.compare($1.0, options: .numeric) == .orderedDescending }
    }
}

/// Writes answers as YAML, for custom apps.
nonisolated enum YAML {
    static func text(_ value: JSONValue) -> String { lines(value, indent: 0).joined(separator: "\n") }

    private static func lines(_ value: JSONValue, indent: Int) -> [String] {
        let pad = String(repeating: " ", count: indent)
        switch value {
        case .object(let object) where !object.isEmpty:
            return object.sorted { $0.key < $1.key }.flatMap { key, inner -> [String] in
                isBlock(inner) ? ["\(pad)\(plain(key)):"] + lines(inner, indent: indent + 2) : ["\(pad)\(plain(key)): \(scalar(inner))"]
            }
        case .array(let array) where !array.isEmpty:
            return array.flatMap { inner -> [String] in
                guard isBlock(inner) else { return ["\(pad)- \(scalar(inner))"] }
                var block = lines(inner, indent: indent + 2)
                block[0] = "\(pad)- " + block[0].dropFirst(indent + 2)
                return block
            }
        default: return [pad + scalar(value)]
        }
    }

    private static func isBlock(_ value: JSONValue) -> Bool {
        switch value {
        case .object(let object): !object.isEmpty
        case .array(let array):   !array.isEmpty
        default:                  false
        }
    }

    private static func scalar(_ value: JSONValue) -> String {
        switch value {
        case .null:          "null"
        case .bool(let v):   v ? "true" : "false"
        case .int(let v):    String(v)
        case .double(let v): String(v)
        case .string(let v): plain(v)
        case .array:         "[]"
        case .object:        "{}"
        }
    }

    /// Quotes anything YAML could read as something other than this text.
    private static func plain(_ text: String) -> String {
        let isSafe = text.range(of: #"^[A-Za-z_./][A-Za-z0-9_./-]*$"#, options: .regularExpression) != nil
            && !["true", "false", "null", "yes", "no", "on", "off", "y", "n"].contains(text.lowercased()) && text != "." && !text.hasPrefix(".")
        if isSafe { return text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }
}
