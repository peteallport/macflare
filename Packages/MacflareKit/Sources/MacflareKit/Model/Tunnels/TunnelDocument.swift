//
//  TunnelDocument.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation

struct TunnelProblem: LocalizedError, Equatable {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
    static let changed = Self("Settings changed elsewhere. Refresh and review before saving.")
    static let invalid = Self("Check the configuration, including route destinations and the final catch-all rule.")
    static let unconfirmed = Self("Cloudflare did not confirm the operation. Refresh before retrying.")
}

/// Preserve properties that have no native control. Configuration keys are case-sensitive.
enum TunnelValue: Codable, Equatable, Sendable {
    case object([String: Self]), array([Self]), string(String), bool(Bool), number(Decimal), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode(Decimal.self) { self = .number(value) }
        else if let value = try? c.decode([Self].self) { self = .array(value) }
        else { self = .object(try c.decode([String: Self].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case let .array(v): try c.encode(v)
        case let .object(v): try c.encode(v)
        case let .bool(v): try c.encode(v)
        case let .number(v): try c.encode(v)
        case let .string(v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(decoding: encoder.encode(self), as: UTF8.self)) ?? ""
    }

    var text: String? {
        if case let .string(v) = self { return v }
        return nil
    }

    subscript(key: String) -> Self? {
        get {
            if case let .object(dict) = self { return dict[key] }
            return nil
        }
        set {
            guard case var .object(dict) = self else { return }
            dict[key] = newValue
            self = .object(dict)
        }
    }

    var routes: [Self] {
        get {
            if case let .array(rows) = self["ingress"] { return rows }
            return []
        }
        set { self["ingress"] = .array(newValue) }
    }

    static let emptyConfig = Self.object(["ingress": .array([.object(["service": .string("http_status:404")])])])

    var hosts: Set<String> {
        Set(routes.compactMap { $0["hostname"]?.text?.lowercased() })
    }

    func validated() throws -> Self {
        guard case .object = self else { throw TunnelProblem.invalid }
        guard self["token"] == nil, self["credentials-contents"] == nil else { throw TunnelProblem.invalid }
        if self["ingress"] != nil {
            guard !routes.isEmpty else { throw TunnelProblem.invalid }
            for (index, rule) in routes.enumerated() {
                let host = rule["hostname"]?.text ?? ""
                let path = rule["path"]?.text ?? ""
                guard rule["hostname"] == nil || rule["hostname"]?.text != nil,
                      rule["path"] == nil || rule["path"]?.text != nil else { throw TunnelProblem.invalid }
                let fallback = host.isEmpty && path.isEmpty
                guard fallback == (index == routes.count - 1),
                      !host.contains(where: \.isWhitespace), !host.contains("/"),
                      let service = rule["service"]?.text, !service.isEmpty,
                      !service.contains(where: \.isWhitespace) else { throw TunnelProblem.invalid }
            }
        }
        return self
    }

    /// A three-way merge. Align routes only when their order is unambiguous.
    /// An insertion on one side can coexist with edits to unchanged route identities.
    static func merge(_ base: Self?, _ mine: Self?, _ live: Self?, key: String = "") throws -> Self? {
        if mine == base || mine == live { return live }
        if live == base { return mine }
        if case let .object(left) = mine, case let .object(right) = live {
            let original: [String: Self]
            if case let .object(dict) = base { original = dict }
            else if base == nil { original = [:] }
            else { throw TunnelProblem.changed }
            var merged = right
            for field in Set(original.keys).union(left.keys) {
                merged[field] = try merge(original[field], left[field], right[field], key: field)
            }
            return .object(merged)
        }
        if key == "ingress", case let .array(old) = base,
           case let .array(left) = mine, case let .array(right) = live {
            func ids(_ rules: [Self]) throws -> [String] {
                let values = rules.map { ($0["hostname"]?.text ?? "").lowercased() + "\u{0}" + ($0["path"]?.text ?? "") }
                guard Set(values).count == values.count else { throw TunnelProblem.changed }
                return values
            }
            let a = try ids(old), b = try ids(left), c = try ids(right)
            guard a == b || a == c || b == c else { throw TunnelProblem.changed }
            let order = a == b ? c : b
            var result: [String: Self] = [:]
            for id in Set(a + b + c) {
                result[id] = try merge(a.firstIndex(of: id).map { old[$0] },
                                       b.firstIndex(of: id).map { left[$0] },
                                       c.firstIndex(of: id).map { right[$0] })
            }
            return .array(order.compactMap { result[$0] })
        }
        throw TunnelProblem.changed
    }
}
