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

enum ResourceSort: String, CaseIterable {
    case name = "Name"
    case type = "Type"
    case tags = "Tags"

    func sorted(_ rows: [Resource]) -> [Resource] {
        guard self != .name else { return rows }
        return rows.sorted {
            let lhs = self == .type ? Resource.title($0.id.type) : $0.tagText
            let rhs = self == .type ? Resource.title($1.id.type) : $1.tagText
            let result = lhs.localizedStandardCompare(rhs)
            return result == .orderedSame ? Resource.ordered($0, $1) : result == .orderedAscending
        }
    }
}

extension Resource {
    var symbol: String {
        switch id.type {
        case "zone", "registered_domain": "globe"
        case "account": "building.2"
        case "dns_record": "point.3.connected.trianglepath.dotted"
        case "d1_database", "kv_namespace", "durable_object_namespace", "vectorize_index": "cylinder"
        case "worker", "namespace_worker", "workflow": "bolt"
        case "worker_version": "clock.arrow.circlepath"
        case "worker_route", "worker_domain", "custom_hostname": "arrow.triangle.branch"
        case "r2_bucket": "shippingbox"
        case "queue": "tray.full"
        case "pages_project": "doc.on.doc"
        case "ai_gateway", "ai_search_namespace", "ai_search_instance": "sparkles"
        case "stream_video", "stream_live_input": "video"
        case "image": "photo"
        case "cloudflared_tunnel": "network"
        case "alerting_policy", "alerting_webhook": "bell"
        case "access_application", "access_group", "access_service_token", "identity_provider": "lock.shield"
        default: "square.stack.3d.up"
        }
    }
}

struct ResourceList: View {
    let rows: [Resource]
    let grouped: Bool
    @Binding var selection: Set<ResourceSelection>
    @Binding var sort: ResourceSort
    let proposed: Set<Resource.ID>
    let showInspector: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ForEach(ResourceSort.allCases, id: \.self) { column in
                    Button {
                        sort = column
                    } label: {
                        HStack(spacing: 5) {
                            Text(column.rawValue)
                            if sort == column { Image(systemName: "chevron.up").imageScale(.small) }
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(width: column == .type ? 145 : nil, alignment: .leading)
                    .frame(maxWidth: column == .type ? nil : .infinity, alignment: .leading)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20).padding(.vertical, 7)
            Divider()
            List(selection: $selection) {
                if grouped {
                    ForEach(ResourceGroup.sections(rows)) { group in
                        Section {
                            ForEach(group.rows) { row in
                                item(row, section: group.id)
                            }
                        } header: {
                            Text("\(group.title) · \(group.rows.count)")
                        }
                    }
                } else {
                    ForEach(rows) { row in item(row, section: .all) }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .monospacedDigit()
            .accessibilityIdentifier("resourceList")
        }
    }

    private func item(_ row: Resource, section: ResourceScope) -> some View {
        let entry = ResourceSelection(id: row.id, section: section)
        return ResourceRow(row: row, proposed: proposed.contains(row.id))
            .tag(entry)
            .contextMenu {
                Button("Show in Inspector") { selection = [entry]; showInspector() }
                Button("Copy Resource ID") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(row.id.raw, forType: .string)
                }
            }
    }
}

private struct ResourceRow: View {
    let row: Resource
    let proposed: Bool

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: row.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 27, height: 27)
                    .background(.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
                Text(row.name).fontWeight(.medium).truncationMode(.middle).help(row.name)
                if proposed { Image(systemName: "pencil.circle").help("Local Preview") }
                if row.tagOnly { Image(systemName: "questionmark.circle").help("Tag Listing Only") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Resource.title(row.id.type))
                .foregroundStyle(.secondary)
                .frame(width: 145, alignment: .leading)
            HStack(spacing: 5) {
                if row.keys.isEmpty {
                    Text(row.tagText).foregroundStyle(.secondary)
                } else {
                    ForEach(row.keys.prefix(2), id: \.self) { key in
                        let value = row.tags?[key] ?? ""
                        Text(value.isEmpty ? key : "\(key)=\(value)")
                            .font(.callout)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.primary.opacity(0.07), in: Capsule())
                    }
                    if row.keys.count > 2 { Text("+\(row.keys.count - 2)").fixedSize() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(row.tagText)
        }
        .lineLimit(1)
        .padding(.vertical, 4)
    }
}

struct ResourceInspector: View {
    let rows: [Resource]
    let edit: () -> Void

    var body: some View {
        if rows.isEmpty {
            ContentUnavailableView("Select a Resource", systemImage: "sidebar.right")
        } else {
            Form {
                if rows.count == 1, let row = rows.first {
                    Section("Resource") {
                        Label(row.name, systemImage: row.symbol).font(.headline)
                        Text(Resource.title(row.id.type)).foregroundStyle(.secondary)
                        Text(row.id.raw).font(.caption.monospaced())
                        if let zone = row.zone, row.id.type != "zone" {
                            LabeledContent("Zone ID", value: zone)
                        }
                        if row.tagOnly { Text("Only the tag listing returned this ID. Availability is unconfirmed.") }
                    }
                    Section("Tags") {
                        if row.keys.isEmpty { Text(row.tagText) }
                        ForEach(row.keys, id: \.self) { key in
                            LabeledContent(key, value: row.tags?[key] ?? "")
                        }
                    }
                } else {
                    Section("\(rows.count) Selected") {
                        ForEach(ResourceGroup.sections(rows)) { group in
                            LabeledContent(group.title, value: String(group.rows.count))
                        }
                    }
                }
                Button("Manage Tags…", systemImage: "tag", action: edit)
                    .disabled(!rows.contains(where: \.canPreviewTags))
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .textSelection(.enabled)
        }
    }
}

struct ResourceStatus: View {
    let store: ResourceStore
    let count: Int
    let frozen: Bool
    let selectionCount: Int
    let filterType: (String) -> Void
    @State private var coverage = false

    var body: some View {
        HStack {
            Text("\(count) shown")
            if selectionCount > 0 { Text("· \(selectionCount) selected") }
            Spacer()
            if store.refreshing {
                ProgressView().controlSize(.small)
                Text("Scanning…")
            }
            if let failure = store.failure {
                Text(failure).foregroundStyle(.orange)
            }
            if let snapshot = store.snapshot, !store.refreshing {
                if frozen {
                    Text("Snapshot · \(snapshot.updated.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    TimelineView(.periodic(from: snapshot.updated, by: 1)) { context in
                        let elapsed = max(0, Int(context.date.timeIntervalSince(snapshot.updated)))
                        let duration = String(format: "%02d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60)
                        if store.failure != nil || elapsed >= 600 {
                            Text("Stale · \(duration) ago")
                        } else {
                            Text("Updated \(duration) ago")
                        }
                    }
                }
            }
            Button(store.refreshing ? "Coverage" : store.snapshot?.issues.isEmpty == false ? "Partial · Check Access" : "Partial Coverage",
                   systemImage: "info.circle") { coverage.toggle() }
                .buttonStyle(.borderless)
                .popover(isPresented: $coverage) {
                    CoverageView(snapshot: store.snapshot) { type in
                        coverage = false
                        filterType(type)
                    }
                }
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(10)
    }
}

private struct CoverageView: View {
    let snapshot: InventorySnapshot?
    let choose: (String) -> Void
    @State private var search = ""

    var body: some View {
        let counts = Dictionary(grouping: snapshot?.resources ?? [], by: { $0.id.type }).mapValues(\.count)
        let types = ProductSource.types.union(counts.keys).filter {
            search.isEmpty || Resource.title($0).localizedCaseInsensitiveContains(search)
        }.sorted { lhs, rhs in
            let left = counts[lhs] ?? 0
            let right = counts[rhs] ?? 0
            return left == right ? lhs < rhs : left > right
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Inventory Coverage").font(.headline)
            Text("Counts include tag-only results. Product availability and account permissions can limit listings. Other Cloudflare services may be missing.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Find a Resource Type", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if let issues = snapshot?.issues, !issues.isEmpty, search.isEmpty {
                        Text("Incomplete Listings").font(.headline)
                        ForEach(issues, id: \.self) { issue in
                            Text(issue).font(.callout).foregroundStyle(.secondary)
                        }
                        Divider()
                    }
                    Text("Resource Types").font(.headline)
                    if types.isEmpty { Text("No Matches").foregroundStyle(.secondary) }
                    ForEach(types, id: \.self) { type in
                        Button {
                            choose(type)
                        } label: {
                            HStack {
                                Text(Resource.title(type))
                                Spacer()
                                Text(counts[type].map(String.init) ?? "—")
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(counts[type] == nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
            }
        }
        .monospacedDigit()
        .padding()
        .frame(width: 365, height: 425)
    }
}
