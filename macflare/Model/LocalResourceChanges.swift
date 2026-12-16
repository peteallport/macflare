//
//  LocalResourceChanges.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import Foundation

struct ResourcePreview: Codable {
    let original: Resource
    let updated: Resource?
}

/// Local edits are applied only to matching source records. Partial inventories
/// must not erase saved edits for resources that have yet to load.
struct LocalResourceChanges {
    private(set) var entries: [Resource.ID: ResourcePreview] = [:]

    func applying(to rows: [Resource]) -> [Resource] {
        guard !entries.isEmpty else { return rows }
        return rows.compactMap { row -> Resource? in
            guard let change = entries[row.id], change.original == row else { return row }
            return change.updated
        }
    }

    mutating func reload(from url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { entries = [:]; return }
        let changes = try JSONDecoder().decode([ResourcePreview].self, from: Data(contentsOf: url))
        entries = Dictionary(changes.map { ($0.original.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    mutating func save(_ changes: [ResourcePreview], source: [Resource], to url: URL) throws {
        var next = LocalResourceChanges()
        try next.reload(from: url)
        let live = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0) })
        let baseline = Dictionary(uniqueKeysWithValues: next.applying(to: source).map { ($0.id, $0) })
        for change in changes {
            let id = change.original.id
            guard let row = live[id], baseline[id] == change.original else {
                throw CocoaError(.fileWriteFileExists)
            }
            next.entries[id] = row == change.updated ? nil : ResourcePreview(original: row, updated: change.updated)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(next.entries.values)).write(to: url, options: .atomic)
        self = next
    }

    mutating func clear(at url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        entries = [:]
    }
}
