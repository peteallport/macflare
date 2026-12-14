//
//  TagEditor.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import SwiftUI

/// A local proposal always retains the complete original map. A refresh that
/// changes the underlying tags invalidates the proposal instead of merging it.
struct TagChange: Identifiable, Equatable {
    let original: Resource
    let tags: [String: String]
    var id: Resource.ID { original.id }
}

struct TagOperation {
    var key = ""
    var value = ""
    var removing = false

    var validation: String? {
        if key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a tag key." }
        if key.unicodeScalars.count > 256 { return "Use at most 256 characters for the key." }
        if !removing && value.unicodeScalars.count > 1024 { return "Use at most 1,024 characters for the value." }
        return nil
    }

    func changes(for rows: [Resource]) -> [TagChange] {
        guard validation == nil else { return [] }
        var seen = Set<Resource.ID>()
        return rows.compactMap { row in
            guard seen.insert(row.id).inserted, row.canPreviewTags, var tags = row.tags else { return nil }
            tags[key] = removing ? nil : value
            return tags == row.tags ? nil : TagChange(original: row, tags: tags)
        }
    }
}

extension Resource {
    var canPreviewTags: Bool { !tagOnly && tags != nil && ProductSource.taggable.contains(id.type) }
}

struct TagEditor: View {
    let rows: [Resource]
    let apply: ([TagChange]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var operation = TagOperation()

    var body: some View {
        let changes = operation.changes(for: rows)
        let keys = Set(rows.flatMap(\.keys)).sorted()
        let skipped = rows.filter { !$0.canPreviewTags }.count
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Manage Tags", systemImage: "tag").font(.title2.bold())
                Spacer()
                Text("\(rows.count) selected").foregroundStyle(.secondary)
            }
            Picker("Action", selection: $operation.removing) {
                Text("Add or Update").tag(false)
                Text("Remove").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack {
                TextField("Tag Key", text: $operation.key)
                if !keys.isEmpty {
                    Menu("Existing Keys") {
                        ForEach(keys, id: \.self) { key in
                            Button(key) {
                                operation.key = key
                                operation.value = rows.count == 1 ? rows.first?.tags?[key] ?? "" : ""
                            }
                        }
                    }
                    .fixedSize()
                }
            }
            if !operation.removing {
                TextField("Value (Optional)", text: $operation.value)
            }
            if let validation = operation.validation, !operation.key.isEmpty {
                Text(validation).foregroundStyle(.orange)
            }
            if skipped > 0 {
                Text("\(skipped) skipped because the resource or its tag support could not be verified.")
                    .foregroundStyle(.secondary)
            }
            List {
                ForEach(changes) { change in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(change.original.name).fontWeight(.medium)
                            Text(Resource.title(change.id.type)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(description(change.original.tags?[operation.key])).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(description(change.tags[operation.key]))
                    }
                    .lineLimit(1)
                }
            }
            .overlay {
                if changes.isEmpty {
                    Text(operation.key.isEmpty ? "Choose a key to preview changes." : "No changes")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 110, idealHeight: 170)
            Text("Preview only. Changes stay in this window and are never sent to Cloudflare.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Preview Changes (\(changes.count))") {
                    apply(changes)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(changes.isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .monospacedDigit()
        .padding(20)
        .frame(width: 520)
    }

    private func description(_ value: String?) -> String {
        guard let value else { return "Absent" }
        return value.isEmpty ? "Key Only" : value
    }
}
