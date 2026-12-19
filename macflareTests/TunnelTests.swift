//
//  TunnelTests.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI
import Testing
@testable import MacflareKit

struct TunnelHostTests {
    private let id = "00000000-0000-4000-8000-000000000001"
    private var yaml: String {
        """
        tunnel: \(id)
        credentials-file: /tmp/example.json
        ingress:
          - hostname: demo.example.test
            service: http://localhost:3000
            originRequest:
              http2Origin: true
              connectTimeout: 15s
          - service: http_status:404
        """
    }

    @MainActor @Test func packagedConnectorSupportsRestrictedSharing() async throws {
        guard ConnectorRunner.shared.available else { return }
        try await ConnectorRunner.shared.validate(TunnelYAML.encode(TunnelYAML.decode(yaml)))
        let process = Process()
        let pipe = Pipe()
        process.executableURL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/cloudflared")
        process.arguments = ["tunnel", "--help"]
        process.environment = ["HOME": FileManager.default.temporaryDirectory.path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(String(decoding: data, as: UTF8.self).contains("--allowed-mail"))
    }

    @MainActor @Test func sandboxedConnectorReadsConfigurationFromAnUnlinkedDescriptor() async throws {
        let input = try ConnectorRunner.configurationInput(Data(yaml.utf8))
        defer { try? input.close() }
        var info = stat()
        try #require(fstat(input.fileDescriptor, &info) == 0)
        #expect(info.st_nlink == 0)
        #expect(info.st_mode & 0o077 == 0)
        #expect(try input.readToEnd() == Data(yaml.utf8))
        guard ConnectorRunner.shared.available else { return }
        let config = try TunnelYAML.decode(yaml)
        try await ConnectorRunner.shared.validate(config.json)
        var invalid = config
        invalid.routes.removeLast()
        await #expect(throws: TunnelProblem.invalid) { try await ConnectorRunner.shared.validate(invalid.json) }
    }

    @MainActor @Test func fixtureWindowShowsAccountAndQuickRows() async throws {
        let host = NSHostingController(rootView: TunnelDemoView().modifier(ResourceHeader(section: .tunnels)))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1024, height: 550),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbar = NSToolbar(identifier: UUID().uuidString)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 1024, height: 550))
        defer { window.orderOut(nil) }
        func findTable(_ view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.compactMap { findTable($0) }.first
        }
        for _ in 0 ..< 20 {
            try await Task.sleep(for: .milliseconds(50))
            window.layoutIfNeeded()
            if let table = findTable(host.view), table.numberOfRows == 5, table.visibleRect.height > 300 { break }
        }
        let table = try #require(findTable(host.view))
        #expect(table.numberOfRows == 5)
        #expect(table.tableColumns.count >= 4)
        #expect(table.visibleRect.height > 300)
        #expect(table.selectedRowIndexes.isEmpty)
        let fullWidth = table.visibleRect.width
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        for _ in 0 ..< 20 {
            try await Task.sleep(for: .milliseconds(50))
            window.layoutIfNeeded()
            if table.visibleRect.width < fullWidth { break }
        }
        #expect(table.selectedRow == 1)
        #expect(table.visibleRect.width < fullWidth)
    }
}
