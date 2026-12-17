//
//  DiagnosticsTests.swift
//  macflareTests
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI
import Testing
@testable import MacflareKit

@MainActor
struct DiagnosticsTests {
    @Test func reportOnlyExportsCategoricalSessionData() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let message = "untrusted service text"
        var report = DiagnosticsReport()
        report.record(.init(configured: true, state: .failed(message), loading: false, hasError: true, hasAccounts: false))
        let output = try report.export(in: directory)
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(text == report.text)
        #expect(text.contains("Sign-In Failed"))
        #expect(text.contains("Load Failed"))
        #expect(!text.contains(message))
        #expect(DiagnosticsReport.numericVersion("2.1-dev") == "Unavailable")
        #expect(DiagnosticsReport.numericVersion("2.1") == "2.1")
    }

    @Test func repeatedStatusDoesNotFillWindowHistory() {
        var report = DiagnosticsReport()
        for index in 0 ..< 40 {
            let status = DiagnosticsReport.Status(configured: true, state: .signedIn, loading: index.isMultiple(of: 2),
                                                  hasError: false, hasAccounts: true)
            report.record(status)
            report.record(status)
        }
        #expect(report.history.count == 20)
        #expect(report.history.first?.accounts == .loading)
        report.clear()
        #expect(report.history.count == 1)
        #expect(report.history.first?.accounts == .ready)
    }

    @Test func paletteSearchMatchesAllWordsWithoutRunningActions() {
        var ran = false
        let action = PaletteAction("Reset Table Layout", "tablecells") { ran = true }
        #expect(action.matches("  LAY out  reset"))
        #expect(action.matches(""))
        #expect(!action.matches("reset inspector"))
        #expect(!ran)
        action.run()
        #expect(ran)
    }

    #if DEBUG
    @Test func rewindRestoresCommittedRowsAndRejectsStaleActions() throws {
        let replay = ResourceReplay()
        let original = replay.generation
        let demo = replay.session(from: original)
        let worker = try #require(demo.snapshot.resources.first(where: { $0.id.type == "worker" }))
        replay.record(search: worker.name, selection: [worker.id], from: original)
        replay.bookmark()
        let index = replay.position
        try demo.commit([ResourcePreview(original: worker, updated: nil)])
        #expect(!replay.current.snapshot.resources.contains(worker))
        #expect(replay.current.selection.isEmpty)
        replay.seek(index)
        #expect(replay.current.snapshot.resources.contains(worker))
        #expect(replay.current.selection == [worker.id])
        #expect(replay.current.search == worker.name)
        replay.record(search: "late response", selection: [], from: original)
        try demo.commit([])
        #expect(replay.position == index)
        #expect(replay.branches == 0)
        replay.record(search: "", selection: [], from: replay.generation)
        #expect(replay.branches == 1)
        #expect(replay.current.snapshot.resources.contains(worker))
        #expect(replay.history.count == index + 2)
    }

    @Test func replayRestoresPendingEditsAndNoticeWithoutSaving() throws {
        let replay = ResourceReplay()
        replay.load(.rejected)
        let original = replay.session(from: replay.generation)
        let state = try #require(original.replaySeed)
        let edit = try #require(state.proposals.values.first)
        #expect(state.notice != nil)
        #expect(throws: DemoEnvironment.EditError.self) { try original.commit([edit]) }
        #expect(replay.current.snapshot.resources.contains(edit.original))
        replay.seek(replay.position - 1)
        var resumed = try #require(replay.session(from: replay.generation).replaySeed)
        #expect(resumed.proposals == state.proposals)
        #expect(resumed.notice == nil)
        resumed.tokens = [.value("staging")]
        resumed.inspector = false
        replay.record(resumed, from: replay.generation)
        #expect(replay.branches == 1)
        original.onReplayChange?(state)
        #expect(replay.current.workspace == resumed)
        replay.reset(to: .personal)
        #expect(replay.history.count == 1)
        #expect(replay.current.workspace == DemoEnvironment.WorkspaceState())
        #expect(replay.branches == 0)
        original.onReplayChange?(state)
        #expect(replay.history.count == 1)
    }

    @Test func replayCommitRemovesOnlySavedProposalsAndRestoresOnRewind() throws {
        let replay = ResourceReplay()
        replay.load(.pending)
        let checkpoint = replay.position
        let change = try #require(replay.current.workspace.proposals.values.first)
        let demo = replay.session(from: replay.generation)
        try demo.commit([change])
        #expect(replay.current.workspace.proposals.isEmpty)
        #expect(!replay.current.snapshot.resources.contains(change.original))
        replay.seek(checkpoint)
        #expect(replay.current.workspace.proposals[change.original.id] == change)
        #expect(replay.current.snapshot.resources.contains(change.original))
        replay.record(.init(), from: replay.generation)
        #expect(replay.current.workspace.proposals.isEmpty)
        #expect(replay.current.snapshot.resources.contains(change.original))
        #expect(replay.branches == 1)
    }

    @Test func replayScenariosUseOnlySimulatedResponses() async throws {
        let replay = ResourceReplay()
        replay.load(.inspect)
        #expect(replay.current.selection.count == 1)
        replay.load(.coverage)
        let partial = try await replay.session(from: replay.generation).load("demo")
        #expect(!partial.issues.isEmpty)
        replay.load(.recovery)
        do {
            _ = try await replay.session(from: replay.generation).load("demo")
            Issue.record("Expected the rate limit checkpoint")
        } catch CloudflareAPIError.httpStatus(429) {}
        replay.seek(2)
        #expect(replay.current.failure == .none)
        replay.reset(to: .restricted)
        #expect(replay.history.count == 1)
        #expect(throws: DemoEnvironment.EditError.self) { try replay.session(from: replay.generation).commit([]) }
    }
    #endif
}

#if DEBUG
/// Capture only synthetic SwiftUI views. The host never attaches to a window or changes desktop focus.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MACFLARE_CATALOG_CAPTURE_DIR"] != nil))
struct DiagnosticsCatalogReferences {
    private func capture(_ view: some View, name: String, width: CGFloat, height: CGFloat) throws {
        let root = try #require(ProcessInfo.processInfo.environment["MACFLARE_CATALOG_CAPTURE_DIR"])
        let content = view.frame(width: width, height: height)
            .background(Color.white).environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "en_US"))
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: root, isDirectory: true)
        try data.write(to: folder.appending(path: name + ".png"), options: .withoutOverwriting)
    }

    @Test func catalog() throws {
        let manager = CloudflareAuthManager(configuration: .init(clientID: ""))
        try capture(WelcomeView().environment(manager), name: "welcome", width: 780, height: 520)
        let rows = DemoEnvironment.sample(count: 5).resources.filter(\.canPreviewTags)
        let first = try #require(rows.first)
        try capture(ResourceInspector(rows: [first], domains: [:], simulated: true, edit: {}),
                    name: "inspector", width: 380, height: 520)
        try capture(ResourceInspector(rows: rows, domains: [:], simulated: true, edit: {}),
                    name: "inspector-multiple", width: 380, height: 520)
    }
}
#endif
