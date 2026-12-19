//
//  LocalResourceChanges.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import Foundation

struct ResourcePreview: Codable, Equatable {
    let original: Resource
    let updated: Resource?

    var tagChange: TagChange? {
        guard let tags = updated?.tags, tags != original.tags else { return nil }
        return TagChange(original: original, tags: tags)
    }
}

/// Local edits are applied only to matching source records. Partial inventories
/// must not erase saved edits for resources that have yet to load.
struct LocalResourceChanges {
    private(set) var entries: [Resource.ID: ResourcePreview] = [:]

    func applying(to rows: [Resource]) -> [Resource] {
        guard !entries.isEmpty else { return rows }
        return rows.compactMap { row -> Resource? in
            guard let change = entries[row.id], change.original == row else { return row }
            guard var updated = change.updated else { return nil }
            // Older versions saved tags to disk. Only live tags belong in the table.
            updated.tags = row.tags
            return updated
        }
    }

    func earlierTags(in rows: [Resource]) -> [ResourcePreview] {
        guard !entries.isEmpty else { return [] }
        return rows.compactMap { row in
            guard let entry = entries[row.id], let change = entry.tagChange,
                  change.original.tags == row.tags, row.canPreviewTags else { return nil }
            var updated = row
            updated.tags = change.tags
            return ResourcePreview(original: row, updated: updated)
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
            guard change.tagChange == nil, let row = live[id], baseline[id] == change.original else {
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
