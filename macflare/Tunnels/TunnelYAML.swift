//
//  TunnelYAML.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation

/// cloudflared's block mappings, sequences, and JSON flow values. Refuse syntax we
/// can't round-trip instead of guessing at anchors, directives, or multiline scalars.
struct TunnelYAML {
    private struct Line {
        let depth: Int
        let content: String
    }

    private var lines = [Line]()
    private var index = 0
    static let unsupported = TunnelProblem("Unsupported YAML. Check indentation or use block mappings and sequences without aliases or multiline values.")

    static func decode(_ source: String) throws -> TunnelValue {
        if source.trimmingCharacters(in: .whitespacesAndNewlines).first == "{" {
            return try JSONDecoder().decode(TunnelValue.self, from: Data(source.utf8))
        }
        var parser = TunnelYAML()
        for raw in source.components(separatedBy: .newlines) {
            guard !raw.contains("\t") else { throw unsupported }
            let depth = raw.prefix { $0 == " " }.count
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") || text == "---" && parser.lines.isEmpty { continue }
            if text.hasPrefix("- "), text.dropFirst(2).contains(": ") || text.hasSuffix(":") {
                parser.lines.append(Line(depth: depth, content: "-"))
                let remainder = text.dropFirst().drop(while: { $0 == " " })
                parser.lines.append(Line(depth: depth + text.count - remainder.count, content: String(remainder)))
            } else {
                parser.lines.append(Line(depth: depth, content: text))
            }
        }
        let result = try parser.block(0, level: 0)
        guard parser.index == parser.lines.count, case .object = result else { throw unsupported }
        return result
    }

    private func sequence(_ text: String) -> Bool { text == "-" || text.hasPrefix("- ") }

    private mutating func block(_ depth: Int, level: Int) throws -> TunnelValue {
        guard level < 48, index < lines.count, lines[index].depth == depth else { throw Self.unsupported }
        let array = sequence(lines[index].content)
        var items = [TunnelValue]()
        var fields = [String: TunnelValue]()
        while index < lines.count, lines[index].depth == depth, sequence(lines[index].content) == array {
            let text = lines[index].content
            index += 1
            let key: String
            let raw: String
            if array {
                key = ""
                raw = String(text.dropFirst())
            } else {
                guard let colon = text.firstIndex(of: ":") else { throw Self.unsupported }
                key = String(text[..<colon])
                guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || "-_.".contains($0) }),
                      fields[key] == nil else { throw Self.unsupported }
                raw = String(text[text.index(after: colon)...])
                guard raw.isEmpty || raw.hasPrefix(" ") else { throw Self.unsupported }
            }
            let token = raw.trimmingCharacters(in: .whitespaces)
            let value: TunnelValue
            if token.isEmpty || token.hasPrefix("#") {
                guard index < lines.count,
                      lines[index].depth > depth || (!array && lines[index].depth == depth && sequence(lines[index].content))
                else { throw Self.unsupported }
                value = try block(lines[index].depth, level: level + 1)
            } else {
                value = try Self.scalar(token)
            }
            if array { items.append(value) } else { fields[key] = value }
        }
        return array ? .array(items) : .object(fields)
    }

    private static func scalar(_ token: String) throws -> TunnelValue {
        if let native = try? JSONDecoder().decode(TunnelValue.self, from: Data(token.utf8)) { return native }
        if token.first == "'", token.last == "'", token.count > 1 {
            return .string(String(token.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'"))
        }
        guard let first = token.first, !"|>&*!%'\"{}[]@".contains(first), !token.contains(": ") else { throw unsupported }
        let value = token.components(separatedBy: " #")[0].trimmingCharacters(in: .whitespaces)
        if value != token { return try scalar(value) }
        guard !["~", "yes", "no", "on", "off", "true", "false", "null"].contains(value.lowercased()) else { throw unsupported }
        return .string(value)
    }

    static func encode(_ value: TunnelValue, depth: Int = 0) -> String {
        let spaces = String(repeating: " ", count: depth)
        func line(_ key: String, _ child: TunnelValue) -> String {
            switch child {
            case let .array(a) where !a.isEmpty:
                return spaces + key + "\n" + encode(child, depth: depth + 2)
            case let .object(o) where !o.isEmpty:
                return spaces + key + "\n" + encode(child, depth: depth + 2)
            case .object: return spaces + key + " {}"
            case .array: return spaces + key + " []"
            default: return spaces + key + " " + child.json
            }
        }
        switch value {
        case let .object(o): return o.keys.sorted().compactMap { key in o[key].map { line(key + ":", $0) } }.joined(separator: "\n")
        case let .array(a): return a.map { line("-", $0) }.joined(separator: "\n")
        default: return spaces + value.json
        }
    }
}
