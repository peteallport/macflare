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

/// Keep the sheet scoped to its original targets if the selection changes during a refresh.
struct TagEditRequest: Identifiable {
    let id = UUID()
    let targets: Set<Resource.ID>
    let operation: TagOperation

    init(rows: [Resource], key: String? = nil) {
        targets = Set(rows.map(\.id))
        if rows.count == 1, let key, let value = rows.first?.tags?[key] {
            operation = TagOperation(key: key, value: value)
        } else {
            operation = TagOperation()
        }
    }
}

struct TagEditor: View {
    let rows: [Resource]
    let live: Bool
    let simulated: Bool
    let apply: ([TagChange], Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var operation: TagOperation

    init(rows: [Resource], operation: TagOperation, live: Bool, simulated: Bool = false, apply: @escaping ([TagChange], Bool) -> Void) {
        self.rows = rows
        self.live = live
        self.simulated = simulated
        self.apply = apply
        _operation = State(initialValue: operation)
    }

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
            Form {
                Picker("Action", selection: $operation.removing) {
                    Text("Add or Update").tag(false)
                    Text("Remove").tag(true)
                }.pickerStyle(.segmented)
                suggestionField("Tag Key", text: $operation.key, options: keys)
                    .onChange(of: operation.key) { previous, current in
                        guard rows.count == 1, let tags = rows.first?.tags,
                              operation.value.isEmpty || operation.value == tags[previous] else { return }
                        operation.value = tags[current] ?? ""
                    }
                if !operation.removing {
                    let values = Set(rows.compactMap { $0.tags?[operation.key] }).sorted()
                    suggestionField("Value (Optional)", text: $operation.value, options: values)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(height: operation.removing ? 122 : 164)
            if let validation = operation.validation, !operation.key.isEmpty {
                Text(validation).foregroundStyle(.red)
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
                        Image(systemName: operation.removing ? "minus.circle" : change.original.tags?[operation.key] == nil ? "plus.circle" : "pencil.circle")
                            .foregroundStyle(operation.removing ? Color.red : Color.primary)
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
            Text(simulated ? "Changes last only for this demo." : live ? "Save updates tags in Cloudflare. You may be asked to allow Tag Write." : "Preview only. Open a live account to save tags.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Text("\(changes.count) Changes").foregroundStyle(.secondary)
                ChangeButtons(disabled: changes.isEmpty, canSave: live || simulated) { save in
                    guard !changes.isEmpty else { return }
                    apply(changes, save)
                    dismiss()
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .monospacedDigit()
        .padding(20)
        .frame(minWidth: 460, idealWidth: 540, maxWidth: 850, minHeight: 480, idealHeight: 540, maxHeight: 820)
    }

    @ViewBuilder private func suggestionField(_ title: String, text: Binding<String>, options: [String]) -> some View {
        let query = text.wrappedValue
        // A prefilled or accepted completion should not reopen the suggestion menu on focus.
        let matches = options.contains(query) ? [] : options.filter {
            !$0.isEmpty && (query.isEmpty || $0.localizedCaseInsensitiveContains(query))
        }
        if #available(macOS 15, *) {
            TextField(title, text: text)
                .textInputSuggestions {
                    ForEach(matches, id: \.self) { Text($0).textInputCompletion($0) }
                }
        } else {
            HStack {
                TextField(title, text: text)
                if !matches.isEmpty {
                    Menu("Suggestions") {
                        ForEach(matches, id: \.self) { value in Button(value) { text.wrappedValue = value } }
                    }.fixedSize()
                }
            }
        }
    }

    private func description(_ value: String?) -> String {
        guard let value else { return "Absent" }
        return value.isEmpty ? "Key Only" : value
    }
}
