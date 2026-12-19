//
//  CatalogRenderingTests.swift
//  macflareTests
//
//  Created by Peter C. Allport on 12/17/26.
//

import AppKit
import SwiftUI
import Testing
@testable import MacflareKit

@Test @MainActor func referenceAndReportTreesMustBeDisjoint() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let approved = root.appending(path: "approved")
    let nested = approved.appending(path: "candidate")
    let alias = root.appending(path: "alias")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: approved)
    #expect(!VisualReferenceReport.separateTrees(approved, approved))
    #expect(!VisualReferenceReport.separateTrees(approved, nested))
    #expect(!VisualReferenceReport.separateTrees(nested, approved))
    #expect(!VisualReferenceReport.separateTrees(alias, approved))
    #expect(VisualReferenceReport.separateTrees(approved, root.appending(path: "approved-candidates")))
}

#if DEBUG
/// Catalog renders never attach to a window. A shared key identifies the OS, fixture, width, and appearance.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MACFLARE_CATALOG_CAPTURE_DIR"] != nil))
struct DiagnosticsCatalogReferences {
    // Without a window, AppKit can defer all table cells and cache only the headers.
    private func populateTable(in view: NSView, rows: Int) throws {
        func firstTable(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for subview in view.subviews {
                if let table = firstTable(in: subview) { return table }
            }
            return nil
        }
        let table = try #require(firstTable(in: view))
        table.layoutSubtreeIfNeeded()
        try #require(table.numberOfRows == rows)
        for row in 0 ..< rows {
            _ = try #require(table.rowView(atRow: row, makeIfNecessary: true))
            for column in 0 ..< table.numberOfColumns {
                _ = try #require(table.view(atColumn: column, row: row, makeIfNecessary: true))
            }
        }
        view.layoutSubtreeIfNeeded()
    }

    private func capture(_ view: some View, name: String, width: Int, height: Int,
                         scheme: ColorScheme = .light, sketch: Bool = false, tableRows: Int? = nil) throws {
        let root = try #require(ProcessInfo.processInfo.environment["MACFLARE_CATALOG_CAPTURE_DIR"])
        let report = try VisualReferenceReport(destination: URL(fileURLWithPath: root, isDirectory: true))
        let content = view.frame(width: CGFloat(width), height: CGFloat(height))
            .background(scheme == .light ? Color.white : Color.black)
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: "en_US"))
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        if let tableRows { try populateTable(in: host, rows: tableRows) }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let actual = try #require(rep.cgImage)
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        try report.compare(actual, name: "macOS\(major)-\(name)-\(width)-\(scheme).png")
        if sketch {
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: report.directory.appending(path: name + ".png"), options: .atomic)
        }
    }

    // Native Liquid Glass needs the window server. Keep these fallback references distinct.
    private func captureDiagram(_ view: some View, name: String, width: Int, height: Int,
                                scheme: ColorScheme, tableRows: Int? = nil) throws {
        try capture(view.environment(\.diagramOpaqueCapture, true), name: name + "-opaque",
                    width: width, height: height, scheme: scheme, tableRows: tableRows)
    }

    @Test func catalog() throws {
        let manager = CloudflareAuthManager(configuration: .init(clientID: ""))
        let rows = DemoEnvironment.sample(count: 5).resources.filter(\.canPreviewTags)
        let first = try #require(rows.first)
        let tunnelRows = TunnelFixture.controller().rows(filter: .all, search: "").count
        let full = ProcessInfo.processInfo.environment["MACFLARE_FULL_COVERAGE"] == "1"
        for scheme in full ? [ColorScheme.light, .dark] : [.light] {
            for width in full ? [780, 1_100] : [780] {
                try autoreleasepool {
                    try capture(WelcomeView().environment(manager), name: "welcome", width: width, height: 520,
                                scheme: scheme, sketch: width == 780 && scheme == .light)
                    try captureDiagram(ConnectionDiagram(map: .sample), name: "resource-map", width: width, height: 520, scheme: scheme)
                    try capture(TunnelDemoView(), name: "tunnels", width: width, height: 520, scheme: scheme, tableRows: tunnelRows)
                    try captureDiagram(TunnelDemoView(showingMap: true), name: "tunnel-map",
                                       width: width, height: 520, scheme: scheme, tableRows: tunnelRows)
                }
            }
            for width in full ? [230, 380, 440] : [380] {
                try autoreleasepool {
                    let sketch = width == 380 && scheme == .light
                    try capture(ResourceInspector(rows: [first], domains: [:], simulated: true, edit: {}),
                                name: "inspector", width: width, height: 520, scheme: scheme, sketch: sketch)
                    try capture(ResourceInspector(rows: rows, domains: [:], simulated: true, edit: {}),
                                name: "inspector-multiple", width: width, height: 520, scheme: scheme, sketch: sketch)
                    if full {
                        try capture(ResourceInspector(rows: [], domains: [:], simulated: true, edit: {}),
                                    name: "inspector-empty", width: width, height: 520, scheme: scheme)
                    }
                }
            }
            if full {
                let configured = CloudflareAuthManager(keychain: nil, configuration: .init(clientID: "sample"))
                try capture(WelcomeView().environment(configured), name: "welcome-full", width: 780, height: 520, scheme: scheme)
                configured.signInAccess = CloudflareWriteAccess()
                try capture(WelcomeView().environment(configured), name: "welcome-read-only", width: 780, height: 520, scheme: scheme)
                configured.signInAccess = CloudflareWriteAccess(tunnels: true, dns: true)
                try capture(WelcomeView().environment(configured), name: "welcome-access", width: 780, height: 520, scheme: scheme)
                let account = try JSONDecoder().decode(CloudflareAccount.self, from: Data(#"{"id":"sample"}"#.utf8))
                let form = TunnelSheetController(action: .delete(NamedTunnel(id: "sample", name: "Development", status: "inactive")), account: account, auth: configured)
                form.preview = true
                form.dns = false
                try capture(TunnelSheet(form: form), name: "tunnel-delete-access", width: 580, height: 410, scheme: scheme)
                try captureDiagram(ConnectionDiagram(map: .dnsSample), name: "resource-map-dns", width: 946, height: 298, scheme: scheme)
                try captureDiagram(ConnectionDiagram(map: ResourceMapExample.partial.map), name: "resource-map-partial",
                                   width: 780, height: 400, scheme: scheme)
                try captureDiagram(ConnectionDiagram(map: ResourceMapExample.empty.map), name: "resource-map-empty",
                                   width: 780, height: 400, scheme: scheme)
                try captureDiagram(ConnectionDiagram(map: ResourceMapExample.long.map).environment(\.layoutDirection, .rightToLeft),
                                   name: "resource-map-long-rtl", width: 780, height: 400, scheme: scheme)
                try capture(TagEditor(rows: rows, operation: .init(key: "team", value: "Edge"), live: false, simulated: true) { _, _ in },
                            name: "tag-preview", width: 540, height: 540, scheme: scheme)
                try capture(ResourceBatchSheet(batch: ResourceBatch(.delete, rows: rows), resources: rows, simulated: true) { _, _ in },
                            name: "delete-confirmation", width: 560, height: 450, scheme: scheme)
            }
        }
    }
}
#endif
