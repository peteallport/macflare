//
//  ResourceList.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import SwiftUI

/// One resource may appear in several sections. Each occurrence has its own keyboard selection.
struct ResourceSelection: Hashable {
    let id: Resource.ID
    let section: ResourceScope
}

struct ResourceList: View {
    let rows: [Resource]
    let grouped: Bool
    @Binding var selection: ResourceSelection?

    var body: some View {
        List(selection: $selection) {
            if grouped {
                ForEach(ResourceGroup.sections(rows)) { group in
                    Section {
                        ForEach(group.rows) { row in
                            ResourceRow(row: row).tag(ResourceSelection(id: row.id, section: group.id))
                        }
                    } header: {
                        Text("\(group.title) · \(group.rows.count)")
                    }
                }
            } else {
                ForEach(rows) { row in
                    ResourceRow(row: row).tag(ResourceSelection(id: row.id, section: .all))
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .accessibilityIdentifier("resourceList")
    }
}

private struct ResourceRow: View {
    let row: Resource

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.name).fontWeight(.medium)
                HStack {
                    Text(Resource.title(row.id.type))
                    if row.tagOnly { Text("· Tag Listing Only") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            Text(row.tagText)
                .foregroundStyle(row.tags?.isEmpty == false ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1)
        .padding(.vertical, 4)
        .help(row.tagText)
    }
}

struct ResourceInspector: View {
    let row: Resource?

    var body: some View {
        if let row {
            Form {
                Section("Resource") {
                    Text(row.name).font(.headline)
                    Text(Resource.title(row.id.type))
                    Text(row.id.raw).font(.caption.monospaced())
                    if row.tagOnly {
                        Text("Only the tag listing returned this ID. Current resource availability is unconfirmed.")
                    }
                }
                Section("Tags") {
                    if row.keys.isEmpty { Text(row.tagText) }
                    ForEach(row.keys, id: \.self) { key in
                        LabeledContent(key, value: row.tags?[key] ?? "")
                    }
                }
            }
            .formStyle(.grouped)
            .textSelection(.enabled)
        } else {
            ContentUnavailableView("Select a Resource", systemImage: "sidebar.right")
        }
    }
}

struct ResourceStatus: View {
    let store: ResourceStore
    let count: Int
    @State private var coverage = false

    var body: some View {
        HStack {
            Text("\(count) shown")
            Spacer()
            if store.refreshing { ProgressView().controlSize(.small) }
            if let failure = store.failure {
                Text(failure).foregroundStyle(.orange)
            }
            if let snapshot = store.snapshot {
                TimelineView(.periodic(from: snapshot.updated, by: 60)) { context in
                    if store.failure != nil || context.date.timeIntervalSince(snapshot.updated) >= 600 {
                        Text("Stale · \(snapshot.updated, style: .relative) ago")
                    } else {
                        Text("Updated \(snapshot.updated, style: .relative) ago")
                    }
                }
            }
            Button(store.snapshot?.issues.isEmpty == false ? "Partial · Check Access" : "Partial Coverage", systemImage: "info.circle") { coverage.toggle() }
                .buttonStyle(.borderless)
                .popover(isPresented: $coverage) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Inventory Coverage").font(.headline)
                        Text("Macflare checks zones, DNS records, Workers, D1 databases, Durable Object namespaces, Access applications and service tokens. Other types appear only when returned by Resource Tagging.")
                        if let issues = store.snapshot?.issues, !issues.isEmpty {
                            Divider()
                            ForEach(issues, id: \.self) { issue in Text(issue) }
                            Text("Check the registered client’s read scopes and sign in again after access changes.")
                        }
                    }
                    .frame(width: 300)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(10)
    }
}
