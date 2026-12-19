//
//  WorkspaceLayoutTests.swift
//  macflareTests
//
//  Created by Peter C. Allport on 12/15/26.
//

import SwiftUI
import Testing
@testable import MacflareKit

@MainActor
struct WorkspaceLayoutTests {
    @Test func allTagsRequiresExplicitSelection() {
        var selection = SidebarTagSelection()
        var tokens = [SearchToken.type("worker")]
        let row = Resource(id: .init(type: "worker", raw: "sample"), name: "Demo", zone: nil, tags: [:])
        #expect(!selection.all)
        #expect(ResourceQuery("", tokens: tokens).matches(row, domain: ""))
        selection.toggleAll(in: &tokens)
        #expect(selection.all)
        #expect(ResourceQuery("", tokens: tokens).matches(row, domain: ""))
        tokens.append(.value("preview"))
        selection.update(for: tokens)
        #expect(!selection.all)
        #expect(!ResourceQuery("", tokens: tokens).matches(row, domain: ""))
        tokens.removeLast()
        selection.update(for: tokens)
        #expect(!selection.all)
        #expect(ResourceQuery("", tokens: tokens).matches(row, domain: ""))
        tokens += [.tag("project"), .value("preview")]
        selection.toggleAll(in: &tokens)
        #expect(selection.all)
        #expect(tokens == [.type("worker")])
        selection.toggleAll(in: &tokens)
        #expect(!selection.all)
        #expect(tokens == [.type("worker")])
    }

    #if DEBUG
    @Test func sidebarSwitchesBetweenResourceMapAndUnselectedTunnels() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        func content(_ section: Workspace) -> some View {
            ResourceFixture(section: .constant(section)).modifier(ResourceHeader(section: section)).defaultAppStorage(defaults)
        }
        let host = NSHostingController(rootView: content(.resources))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 700),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbar = NSToolbar(identifier: UUID().uuidString)
        window.contentViewController = host
        defer { window.orderOut(nil) }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        for (section, width) in [(Workspace.resources, 1100.0), (.tunnels, 780), (.resources, 780)] {
            host.rootView = content(section)
            window.setContentSize(NSSize(width: width, height: 580))
            try await Task.sleep(for: .milliseconds(350))
            window.layoutIfNeeded()
            let views = descendants(host.view)
            let table = try #require(views.compactMap { $0 as? NSTableView }.first { $0.numberOfColumns >= 4 })
            #expect(table.numberOfRows > 0)
            #expect(!table.visibleRect.isEmpty)
            let split = views.compactMap { $0 as? NSSplitView }.first { !$0.isVertical && $0.arrangedSubviews.count == 2 }
            if section == .resources {
                let panes = try #require(split)
                #expect(table.isDescendant(of: panes.arrangedSubviews[1]))
                panes.setPosition(220, ofDividerAt: 0)
                window.layoutIfNeeded()
                #expect(abs(panes.arrangedSubviews[0].frame.height - 220) <= 1)
                #expect(panes.arrangedSubviews[1].frame.height >= 120)
            } else {
                #expect(split == nil)
                #expect(table.selectedRow == -1)
            }
            if #available(macOS 26, *) {
                #expect(window.titlebarAppearsTransparent == (section == .resources))
            }
        }
    }
    #endif

    @Test func selectAllAfterFilteringGroupedResources() async throws {
        let account = UUID().uuidString
        let key = SavedRows.key(account)
        var saved = SavedRows()
        saved.setGrouping(.values("project"), account: account)
        UserDefaults.standard.set(try JSONEncoder().encode(saved), forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let rows = (0 ..< 1139).map { i -> Resource in
            let tags: [String: String]? = i < 45 ? [:] : i < 70 ? nil : ["project": "other"]
            return Resource(id: .init(type: i < 45 ? "dns_record" : "worker_version", raw: String(i)),
                            name: i < 70 ? "match-\(i)" : "other-\(i)", zone: nil,
                            tags: tags)
        }
        let workspace = ResourceWorkspace(account: account, store: ResourceStore(), section: .constant(.resources), frozen: true, remember: true) { _ in
            InventorySnapshot(resources: rows, issues: [], updated: Date())
        }
        let host = NSHostingController(rootView: WorkspaceTransition(content: workspace, toolbarID: "selection-" + account))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1250, height: 680),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.toolbar = NSToolbar(identifier: UUID().uuidString)
        window.contentViewController = host
        defer { window.orderOut(nil) }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        try await Task.sleep(for: .milliseconds(500))
        window.layoutIfNeeded()
        let root = try #require(host.view.window?.contentView?.superview)
        let search = try #require(descendants(root).compactMap { $0 as? NSSearchField }.first)
        search.stringValue = "match-"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: search)
        search.sendAction(search.action, to: search.target)
        try await Task.sleep(for: .milliseconds(350))
        window.layoutIfNeeded()
        let table = try #require(descendants(root).compactMap { $0 as? NSTableView }.first { $0.numberOfRows > 50 })
        try #require(table.numberOfRows == 72)
        let origin = table.visibleRect.origin
        table.selectAll(nil)
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(50))
            window.layoutIfNeeded()
            #expect(table.numberOfSelectedRows == 70)
            #expect(table.visibleRect.origin == origin)
            #expect(table.window === window)
        }
    }

    @Test func compactRowsFitMoreRecords() async throws {
        let rows = (0 ..< 60).map { index in
            Resource(id: .init(type: "dns_record", raw: String(index)), name: "example-\(index)",
                     zone: nil, tags: index.isMultiple(of: 2) ? ["environment": "production"] : [:])
        }
        func table(_ compact: Bool) -> ResourceList {
            ResourceList(rows: rows, domains: [:], grouping: .none, selection: .constant([]),
                         columns: .constant(InventoryRow.defaults), proposed: [], showInspector: {},
                         editTags: { _, _ in }, review: { _ in }, manageTags: { _ in }, compact: compact)
        }
        func findTable(_ view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let table = findTable(child) { return table }
            }
            return nil
        }
        let host = NSHostingController(rootView: table(false))
        let window = NSWindow(contentViewController: host)
        defer { window.orderOut(nil) }
        window.setContentSize(NSSize(width: 920, height: 480))
        var heights = [CGFloat]()
        for compact in [false, true, false] {
            host.rootView = table(compact)
            try await Task.sleep(for: .milliseconds(220))
            window.layoutIfNeeded()
            let native = try #require(findTable(host.view))
            #expect(native.numberOfRows == rows.count)
            heights.append(native.rect(ofRow: 10).minY - native.rect(ofRow: 0).minY)
        }
        #expect(heights[1] < heights[0])
        #expect(heights[2] == heights[0])
    }

    @Test func restoresGroupedSelectionOnlyWithinItsAccount() throws {
        let row = Resource(id: .init(type: "worker", raw: "private-worker", parent: "private-parent"),
                           name: "private-name", zone: nil, tags: ["private-key": "private-tag", "environment": "production"])
        let other = Resource(id: .init(type: "worker", raw: row.id.raw, parent: "other"),
                             name: row.name, zone: nil, tags: row.tags)
        let account = "private-account"
        let chosen = ResourceSelection(id: row.id, section: .key("private-key"))
        var saved = SavedRows()
        saved.setGrouping(.tagKey, account: account)
        saved.select([chosen], account: account)
        let data = try JSONEncoder().encode(saved)
        #expect(!String(decoding: data, as: UTF8.self).contains("private-"))
        #expect(!SavedRows.key(account).contains(account))
        var loaded = try JSONDecoder().decode(SavedRows.self, from: data)
        #expect(loaded.restore([other], by: .tagKey, account: account).isEmpty)
        #expect(loaded.restore([other, row], by: .tagKey, account: account) == [chosen])
        #expect(loaded.restore([row], by: .tagKey, account: "other").isEmpty)
        loaded.setGrouping(.values("private-key"), account: account)
        #expect(loaded.resolvedGrouping(keys: row.keys, account: account) == .values("private-key"))
        #expect(loaded.restore([row], by: .none, account: account) == [.init(id: row.id, section: .all)])
        loaded.select([], account: account)
        #expect(loaded.restore([row], by: .none, account: account).isEmpty)
    }

    @Test func tableCustomizationRoundTrips() throws {
        var columns = InventoryRow.defaults
        columns[visibility: "Domain"] = .hidden
        columns[visibility: "Resource ID"] = .visible
        let data = try JSONEncoder().encode(columns)
        let loaded = try JSONDecoder().decode(TableColumnCustomization<InventoryRow>.self, from: data)
        #expect(loaded == columns)
    }

    @Test func panelWidthsRestoreIndependentlyBeforeLayout() throws {
        let suite = "layout." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let left = WorkspacePanel.sidebar
        let right = WorkspacePanel.inspector
        #expect(left.preferredWidth(defaults: defaults) == 194)
        #expect(right.preferredWidth(defaults: defaults) == 270)
        defaults.set(try JSONEncoder().encode(238.5), forKey: left.key)
        defaults.set(try JSONEncoder().encode(315.0), forKey: right.key)
        #expect(left.preferredWidth(defaults: defaults) == 238.5)
        #expect(right.preferredWidth(defaults: defaults) == 315)
        defaults.set(try JSONEncoder().encode(0), forKey: left.key)
        #expect(left.preferredWidth(defaults: defaults) == left.initial)
    }

    @Test func preferencePersistsLocallyAndAcceptsExternalChanges() async throws {
        let key = "test." + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let cloud = TestCloud()
        let model = WidthModel()
        func host(_ cloud: TestCloud?) -> NSWindow {
            let view = Color.clear
                .background { WorkspacePanel.inspector.trackWidth(Bindable(model).width) }
                .modifier(TablePreference(key: key, value: Bindable(model).width, enabled: true, cloud: cloud))
            return NSWindow(contentViewController: NSHostingController(rootView: view))
        }
        var window = host(cloud)
        try await Task.sleep(for: .milliseconds(100))
        window.setContentSize(NSSize(width: 320, height: 300))
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        let data = try #require(cloud.data(forKey: key))
        #expect(try JSONDecoder().decode(Double.self, from: data) == 320)
        cloud.set(try JSONEncoder().encode(360.0), forKey: key)
        NotificationCenter.default.post(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                        object: cloud, userInfo: [
                                            NSUbiquitousKeyValueStoreChangeReasonKey: NSUbiquitousKeyValueStoreServerChange,
                                            NSUbiquitousKeyValueStoreChangedKeysKey: [key]
                                        ])
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.width == 360)
        window.contentViewController = nil
        model.width = 270
        window = host(nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.width == 360)
        window.orderOut(nil)
    }

    @Test func toolbarSurvivesLongDomainsArrivingAfterSignIn() async throws {
        let domain = Resource(id: .init(type: "zone", raw: "example"),
                              name: "very-long-domain-name-for-toolbar-layout.example.test",
                              zone: "example", tags: [:])
        let store = ResourceStore()
        let workspace = ResourceWorkspace(account: "fixture", store: store, section: .constant(.resources), frozen: true) { _ in
            InventorySnapshot(resources: [domain], issues: [], updated: Date())
        }
        .toolbar {
            ToolbarItem(id: "account", placement: .navigation) {
                ToolbarSelectionMenu(title: Text("Example Team")) {
                    Button("Sign Out") {}
                }
            }
            .toolbarControlMargins()
        }
        // Isolate toolbar customization from the running test host's Resources window.
        let id = "resources-" + UUID().uuidString
        let welcome = WorkspaceNavigation(section: .constant(.resources)) { Text("Sign In") }
        let first = NSWindow(contentViewController: NSHostingController(rootView: WorkspaceTransition(content: welcome, toolbarID: id)))
        defer { first.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(250))
        first.layoutIfNeeded()
        let host = NSHostingController(rootView: WorkspaceTransition(content: workspace, toolbarID: id))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 580),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.contentViewController = host
        defer { window.orderOut(nil) }
        for width in [1100, 780] {
            window.setContentSize(NSSize(width: width, height: 580))
            try await Task.sleep(for: .milliseconds(300))
            window.layoutIfNeeded()
            #expect(window.toolbar?.identifier.contains(id) == true)
            #expect(window.toolbar?.identifier == first.toolbar?.identifier)
            #expect(window.toolbar?.items.isEmpty == false)
        }
        #expect(store.resources(for: "fixture") == [domain])
    }
}

private struct WorkspaceTransition<Content: View>: View {
    let content: Content
    let toolbarID: String
    @State private var signedIn = false

    var body: some View {
        Group {
            if signedIn { content } else { WorkspaceNavigation(section: .constant(.resources)) { Text("Sign In") } }
        }
        .toolbar(id: toolbarID) {
            ToolbarItem(id: "data-source") {
                SettingsLink { Label("Live", systemImage: "gearshape").labelStyle(.titleAndIcon).toolbarTextLabel() }
            }
            .toolbarControlMargins()
        }
        .frame(minWidth: 780, minHeight: 520)
        .task { signedIn = true }
    }
}

@MainActor @Observable
private final class WidthModel {
    var width = 270.0
}

@MainActor
private final class TestCloud: TableCloudStore {
    var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
    func removeObject(forKey key: String) { values[key] = nil }
}
