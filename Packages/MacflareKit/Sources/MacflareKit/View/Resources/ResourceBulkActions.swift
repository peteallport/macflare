//
//  ResourceBulkActions.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import SwiftUI

struct ResourceBatch: Identifiable {
    enum Action { case edit, delete }

    let id = UUID()
    let action: Action
    let rows: [Resource]

    init(_ action: Action, rows: [Resource]) {
        self.action = action
        var seen = Set<Resource.ID>()
        self.rows = rows.filter { seen.insert($0.id).inserted }
    }

    var phrase: String { "delete \(rows.count) records" }

    func isCurrent(in resources: [Resource]) -> Bool {
        let current = Dictionary(resources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return !rows.isEmpty && rows.allSatisfy { current[$0.id] == $0 }
    }

    func changes(names: [Resource.ID: String], confirmation: String) -> [ResourcePreview] {
        switch action {
        case .delete:
            guard confirmation == phrase else { return [] }
            return rows.map { ResourcePreview(original: $0, updated: nil) }
        case .edit:
            var changes = [ResourcePreview]()
            for row in rows {
                guard let name = names[row.id], name != row.name else { continue }
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
                var updated = row
                updated.name = name
                changes.append(ResourcePreview(original: row, updated: updated))
            }
            return changes
        }
    }
}

struct ResourceActionButtons: View {
    let rows: [Resource]
    let review: (ResourceBatch) -> Void
    let tag: () -> Void

    var body: some View {
        Button("Edit Names", systemImage: "pencil") { review(ResourceBatch(.edit, rows: rows)) }
        Button("Manage Tags", systemImage: "tag", action: tag)
            .disabled(!rows.contains(where: \.canPreviewTags))
        Button("Copy Rows", systemImage: "doc.on.doc") { ResourceClipboard.copyRows(rows) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { review(ResourceBatch(.delete, rows: rows)) }
    }
}

struct ResourceBatchSheet: View {
    let batch: ResourceBatch
    let resources: [Resource]
    var simulated = false
    var canSave = true
    let apply: ([ResourcePreview], Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var names: [Resource.ID: String] = [:]
    @State private var confirmation = ""
    @FocusState private var confirming: Bool

    private var deleting: Bool { batch.action == .delete }

    var body: some View {
        let current = batch.isCurrent(in: resources)
        let changes = batch.changes(names: names, confirmation: confirmation)
        VStack(alignment: .leading, spacing: 12) {
            Label(deleting ? "Delete Records" : "Edit Names", systemImage: deleting ? "trash" : "pencil")
                .font(.title2.bold())
            Text(simulated ? "Changes last only for this demo." : !canSave ? "Preview only." : "Save keeps changes on this Mac only. Cloudflare is unchanged.").foregroundStyle(.secondary)
            List(batch.rows) { row in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name).fontWeight(.medium)
                        Text("\(Resource.title(row.id.type)) · \(row.id.raw)")
                            .font(.caption).foregroundStyle(.secondary)
                            .help(row.id.raw)
                    }
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !deleting {
                        TextField("Name", text: Binding(get: { names[row.id] ?? row.name },
                                                       set: { names[row.id] = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Name for \(row.name)")
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 3)
            }
            .frame(minHeight: 130, idealHeight: 230)
            if !current {
                Text("The resources changed. Cancel and review the selection again.").foregroundStyle(.red)
            } else if deleting {
                Text("Type **\(batch.phrase)** to confirm.")
                TextField("Confirmation", text: $confirmation)
                    .textFieldStyle(.roundedBorder)
                    .focused($confirming)
                    .onSubmit { submit(save: true) }
                    .onAppear { confirming = true }
            }
            HStack {
                Text("\(batch.rows.count) Selected").foregroundStyle(.secondary)
                ChangeButtons(disabled: !current || changes.isEmpty, destructive: deleting, localOnly: !simulated, canSave: canSave, submit: submit)
            }
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 560, minHeight: 360, idealHeight: 450)
    }

    private func submit(save: Bool) {
        let changes = batch.changes(names: names, confirmation: confirmation)
        guard (!save || canSave), batch.isCurrent(in: resources), !changes.isEmpty else { return }
        apply(changes, save)
        dismiss()
    }
}

struct ChangeButtons: View {
    let disabled: Bool
    var destructive = false
    var localOnly = false
    var canSave = true
    let submit: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Preview") { submit(false) }.disabled(disabled)
        Button(localOnly ? "Save on This Mac" : "Save", role: destructive ? .destructive : nil) { submit(true) }
            .keyboardShortcut(.defaultAction)
            .disabled(disabled || !canSave)
    }
}
