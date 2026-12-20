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

struct InventoryRow: Identifiable {
    let resource: Resource
    let section: ResourceScope
    let domain: String
    var id: ResourceSelection { ResourceSelection(id: resource.id, section: section) }
    var name: String { resource.name }
    var type: String { Resource.title(resource.id.type) }
    var tags: String {
        resource.keys.isEmpty ? resource.tagText : resource.keys.map { resource.tagLabel(for: $0) }.joined(separator: "   ")
    }
    var raw: String { resource.id.raw }
    var count: Int { resource.tags?.count ?? -1 }
    var support: String { resource.supportsTags ? (resource.tags == nil ? "Unknown" : "Supported") : "Not Supported" }

    static var defaults: TableColumnCustomization<Self> {
        var columns = TableColumnCustomization<Self>()
        for key in ["Resource ID", "Tag Count", "Tag Support"] { columns[visibility: key] = .hidden }
        return columns
    }
}

enum ResourceClipboard {
    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    static func copyRows(_ rows: [Resource]) {
        copy(rows.map { [$0.name, Resource.title($0.id.type), $0.id.raw, $0.tagText].joined(separator: "\t") }
            .joined(separator: "\n"))
    }
}

struct ResourceList: View {
    let rows: [Resource]
    let domains: [String: String]
    let grouping: ResourceGrouping
    @Binding var selection: Set<ResourceSelection>
    @Binding var columns: TableColumnCustomization<InventoryRow>
    let proposed: Set<Resource.ID>
    let showInspector: () -> Void
    let editTags: (Resource, String?) -> Void
    let review: (ResourceBatch) -> Void
    let manageTags: ([Resource]) -> Void
    @State private var order = [KeyPathComparator(\InventoryRow.name, comparator: .localizedStandard)]
    let compact: Bool
    var alternate = true

    private func entries(_ group: ResourceGroup) -> [InventoryRow] {
        group.rows.map {
            InventoryRow(resource: $0, section: group.id, domain: domains[$0.zone ?? ""] ?? $0.zone ?? "")
        }.sorted(using: order)
    }

    var body: some View {
        Table(of: InventoryRow.self, selection: $selection, sortOrder: $order, columnCustomization: $columns) {
            TableColumn("Name", value: \.name) { entry in
                HStack(spacing: 6) {
                    Image(systemName: entry.resource.symbol).foregroundStyle(.secondary).frame(width: 18)
                    Text(entry.name).truncationMode(.middle).help(entry.name)
                    if proposed.contains(entry.resource.id) { Image(systemName: "pencil.circle").help("Local Preview") }
                    if entry.resource.tagOnly { Image(systemName: "questionmark.circle").help("Tag Listing Only") }
                }
                .lineLimit(1)
                .padding(.vertical, compact ? 0 : 4)
            }
            .width(min: 170, ideal: 300).customizationID("Name").disabledCustomizationBehavior(.visibility)
            TableColumn("Type", value: \.type).width(min: 110, ideal: 170).customizationID("Type")
            TableColumn("Domain", value: \.domain) { entry in
                Text(entry.domain).lineLimit(1).truncationMode(.middle).help(entry.domain)
            }.width(min: 90, ideal: 135).customizationID("Domain")
            TableColumn("Tags", value: \.tags) { entry in
                if entry.resource.showsAddTag {
                    AddTagButton(compact: compact) {
                        selection = [entry.id]
                        editTags(entry.resource, nil)
                    }
                    .accessibilityHint("Add a tag to \(entry.name)")
                } else {
                    TagSummary(row: entry.resource, compact: compact) { key in
                        selection = [entry.id]
                        editTags(entry.resource, key)
                    }
                }
            }.width(min: 90, ideal: 118).customizationID("Tags")
            TableColumn("Resource ID", value: \.raw) { entry in
                Text(entry.raw).lineLimit(1).truncationMode(.middle).help(entry.raw)
            }.width(min: 78, ideal: 108).customizationID("Resource ID")
            TableColumn("Tag Count", value: \.count) { entry in
                Text(entry.resource.tags == nil ? "—" : String(entry.count)).monospacedDigit()
            }.customizationID("Tag Count")
            TableColumn("Tag Support", value: \.support).customizationID("Tag Support")
        } rows: {
            if grouping != .none {
                ForEach(ResourceGroup.sections(rows, by: grouping)) { group in
                    Section("\(group.title) · \(group.rows.count)") {
                        ForEach(entries(group)) { TableRow($0) }
                    }
                }
            } else {
                ForEach(entries(ResourceGroup(id: .all, title: "", rows: rows))) { TableRow($0) }
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: alternate))
        .transaction(value: selection) { transaction in
            // Keep bulk selection in one native table update, including when search is active.
            transaction.animation = nil
        }
        .environment(\.defaultMinListRowHeight, compact ? 18 : 26)
        .controlSize(compact ? .small : .regular)
        .contextMenu(forSelectionType: ResourceSelection.self) { ids in
            let keys = Set(ids.map(\.id))
            let items = rows.filter { keys.contains($0.id) }
            if !items.isEmpty {
                Button("Show in Inspector") { selection = ids; showInspector() }
                ResourceActionButtons(rows: items, review: review, tag: { manageTags(items) })
                if items.count == 1, let item = items.first {
                    Divider()
                    Button("Copy Resource ID") { ResourceClipboard.copy(item.id.raw) }
                    Button("Copy Name") { ResourceClipboard.copy(item.name) }
                    Button("Copy Type") { ResourceClipboard.copy(Resource.title(item.id.type)) }
                    if let zone = item.zone { Button("Copy Domain") { ResourceClipboard.copy(domains[zone] ?? zone) } }
                    Button("Copy Tags") { ResourceClipboard.copy(item.tagText) }
                }
            }
        } primaryAction: { ids in
            if !ids.isEmpty { selection = ids; showInspector() }
        }
        .accessibilityIdentifier("resourceList")
        // Recreate the table when density changes so AppKit remeasures cached row heights.
        .id(compact)
    }
}

private extension Resource {
    var showsAddTag: Bool { canPreviewTags && tags?.isEmpty == true }
}

private struct AddTagButton: View {
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "tag").imageScale(.small)
                Text("Add Tag")
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, compact ? 1 : 3)
            .overlay {
                Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3]))
            }
            .foregroundStyle(.secondary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Preview a new tag for this resource")
    }
}

private struct TagSummary: View {
    let row: Resource
    let compact: Bool
    let edit: (String) -> Void

    private func capsule(_ key: String) -> some View {
        Text(row.tagLabel(for: key))
            .accessibilityLabel("\(key): \(row.tags?[key] ?? "")")
            .font(.callout)
            .padding(.horizontal, 6).padding(.vertical, compact ? 0 : 2)
            .background(.primary.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
    }

    var body: some View {
        HStack(spacing: 4) {
            if row.keys.isEmpty { Text(row.tagText).foregroundStyle(.secondary) }
            ForEach(row.keys.prefix(2), id: \.self) { key in
                if row.canPreviewTags {
                    Button { edit(key) } label: { capsule(key) }
                        .buttonStyle(.plain)
                        .help("Edit Tag · \(key)=\(row.tags?[key] ?? "")")
                } else {
                    capsule(key)
                }
            }
            if row.keys.count > 2 { Text("+\(row.keys.count - 2)").fixedSize() }
        }
        .lineLimit(1).help(row.tagText)
    }
}

struct ResourceInspector: View {
    let rows: [Resource]
    let domains: [String: String]
    var simulated = false
    let edit: () -> Void
    @Environment(\.demoInspectorAccessory) private var accessory

    private func identifier(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Button("Copy " + label, systemImage: "doc.on.doc") { ResourceClipboard.copy(value) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Copy " + label)
            }
            Text(value).font(.caption.monospaced()).fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        if rows.isEmpty {
            ContentUnavailableView("Select a Resource", systemImage: "sidebar.right")
        } else {
            Form {
                if rows.count == 1, let row = rows.first {
                    Section("Resource") {
                        InspectorHeader(title: row.name, symbol: row.symbol, subtitle: Resource.title(row.id.type))
                        if let accessory, let selection = DemoInspectorSelection(rows: rows, simulated: simulated) {
                            accessory(selection)
                        }
                        identifier("Resource ID", row.id.raw)
                        if let zone = row.zone, row.id.type != "zone" {
                            if let domain = domains[zone] { LabeledContent("Domain", value: domain) }
                            identifier("Zone ID", zone)
                        }
                        if row.tagOnly { Text("Only the tag listing returned this ID. Availability is unconfirmed.") }
                    }
                    Section("Tags") {
                        if row.showsAddTag {
                            AddTagButton(action: edit)
                        } else if row.keys.isEmpty {
                            Text(row.tagText)
                        }
                        ForEach(row.keys, id: \.self) { key in
                            LabeledContent(key, value: row.tags?[key]?.isEmpty == true ? "Key Only" : row.tags?[key] ?? "")
                                .contextMenu {
                                    Button("Copy Key") { ResourceClipboard.copy(key) }
                                    Button("Copy Value") { ResourceClipboard.copy(row.tags?[key] ?? "") }
                                }
                        }
                    }
                } else {
                    Section("Common Tags") {
                        let common = Resource.commonTags(rows)
                        if common.isEmpty { Text("No Common Tags").foregroundStyle(.secondary) }
                        ForEach(common.keys.sorted(), id: \.self) { key in
                            LabeledContent(key, value: common[key]?.isEmpty == true ? "Key Only" : common[key] ?? "")
                        }
                    }
                    Section("\(rows.count) Selected") {
                        ForEach(ResourceGroup.sections(rows)) { group in
                            LabeledContent(group.title, value: String(group.rows.count))
                        }
                    }
                }
                if rows.count != 1 || rows.first?.showsAddTag != true {
                    Button("Manage Tags", systemImage: "tag", action: edit)
                        .disabled(!rows.contains(where: \.canPreviewTags))
                }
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
    let account: String
    let access: CloudflareAuthManager?
    var simulated = false
    let filterType: (String) -> Void
    @State private var coverage = false

    var body: some View {
        HStack {
            Text(count == 1 ? "1 Resource" : "\(count) Resources")
            if selectionCount > 0 { Text("· \(selectionCount) Selected") }
            Spacer()
            if store.refreshing {
                ProgressView().controlSize(.small).help("Scanning Resources")
            }
            if let failure = store.failure {
                Label("Refresh Failed", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red).help(failure)
            }
            if let snapshot = store.snapshot {
                let stamp = snapshot.updated.formatted(date: .abbreviated, time: .standard)
                if simulated {
                    Text("Demo Data")
                } else if frozen {
                    Text("Snapshot · \(stamp)")
                } else {
                    TimelineView(.periodic(from: snapshot.updated, by: 60)) { context in
                        let elapsed = max(0, Int(context.date.timeIntervalSince(snapshot.updated)))
                        let age = elapsed < 60 ? "just now" : elapsed < 3600 ? "\(elapsed / 60) min ago" : "\(elapsed / 3600) hr ago"
                        let stale = store.failure != nil || elapsed >= 600
                        Text(stale ? "Stale · \(age)" : "Updated \(age)").help(stamp)
                    }.layoutPriority(-1)
                }
            }
            let partial = store.snapshot?.issues.isEmpty == false
            Button(partial ? "Partial Coverage" : "Coverage") { coverage.toggle() }
                .buttonStyle(.borderless)
                .popover(isPresented: $coverage) {
                    CoverageView(snapshot: store.snapshot, account: account, access: access) { type in
                        coverage = false
                        filterType(type)
                    }
                }
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

private struct CoverageView: View {
    let snapshot: InventorySnapshot?
    let account: String
    let access: CloudflareAuthManager?
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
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
            let issues = snapshot?.issues ?? []
            let requested = access?.requestedScopes ?? []
            let granted = access?.grantedScopes == nil ? nil : access?.effectiveScopes
            let groups = Dictionary(grouping: issues) {
                CoverageSection.classify($0, requested: requested, granted: granted)
            }
            HStack {
                Text("Inventory Coverage").font(.headline)
                Spacer()
                if groups[.missing] != nil, let access {
                    Button("Update Access", systemImage: "key") {
                        dismiss()
                        Task { await access.updateAccess(account: account, request: .inventory) }
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(access.updatingAccess || access.isLoadingAccounts)
                }
            }
            Text(groups[.missing] != nil ? "Update access to request missing read permissions." :
                groups[.restricted] != nil ? "Cloudflare denied some listings. Check account roles, zone access, and product availability." :
                "Counts include resources found only through tags.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Find a Resource Type", text: $search).textFieldStyle(.roundedBorder)
            List {
                ForEach(CoverageSection.allCases, id: \.self) { section in
                    let matches = (groups[section] ?? []).filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
                    if !matches.isEmpty {
                        Section(section.rawValue) {
                            ForEach(matches, id: \.self) { issue in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(issue.replacingOccurrences(of: ": access denied", with: ""))
                                    if let scope = InventoryPermissions.suggestedScope(for: issue) {
                                        Text(granted?.contains(scope) == true ? "Granted · " + scope :
                                            !requested.contains(scope) ? "Not Requested · " + scope :
                                            granted == nil ? "Suggested · " + scope : "Not Granted · " + scope)
                                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                }
                Section("Resource Types") {
                    if types.isEmpty { Text("No Matches").foregroundStyle(.secondary) }
                    ForEach(types, id: \.self) { type in
                        Button { choose(type) } label: {
                            HStack {
                                Text(Resource.title(type))
                                Spacer()
                                Text(counts[type].map(String.init) ?? "—")
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(counts[type] == nil)
                    }
                }
            }.listStyle(.inset)
            Text("— means no results were reported.").font(.caption).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .padding()
        .lineLimit(nil)
        .frame(minWidth: 360, idealWidth: 410, maxWidth: 480, minHeight: 300, idealHeight: 460, maxHeight: 600)
    }
}
