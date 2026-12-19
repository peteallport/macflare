//
//  DemoEnvironmentTests.swift
//  macflareTests
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI
import Testing
@testable import MacflareKit

@MainActor
struct DemoEnvironmentTests {
    @Test(arguments: DemoProfile.allCases)
    func deterministicProfiles(_ profile: DemoProfile) {
        let first = DemoEnvironment.sample(profile: profile)
        let second = DemoEnvironment.sample(profile: profile)
        #expect(first.resources == second.resources)
        #expect(first.updated == second.updated)
        #expect(Set(first.resources.map(\.id)).count == first.resources.count)
        let domains = Set(first.resources.filter { $0.id.type == "zone" }.map(\.id.raw))
        #expect(first.resources.allSatisfy { row in row.zone.map(domains.contains) ?? true })
        if profile == .empty { #expect(first.resources.isEmpty) }
        if profile == .enterprise { #expect(first.resources.count == 10_000) }
        if profile == .degraded || profile == .restricted { #expect(!first.issues.isEmpty) }
    }

    @Test func demoEditsSurviveRefreshButNotReset() async throws {
        let demo = DemoEnvironment()
        let first = try await demo.load("demo")
        let original = try #require(first.resources.first)
        let change = try #require(TagOperation(key: "project", value: "testing").changes(for: [original]).first)
        var tagged = original
        tagged.tags = change.tags
        var checkpoints = [InventorySnapshot]()
        demo.onCommit = { checkpoints.append($0) }
        try demo.commit([ResourcePreview(original: original, updated: tagged)])
        let edit = ResourceBatch(.edit, rows: [tagged])
        try demo.commit(edit.changes(names: [tagged.id: "renamed.test"], confirmation: ""))
        let after = try await demo.load("demo")
        let renamed = try #require(after.resources.first)
        #expect(renamed.name == "renamed.test")
        #expect(renamed.tags?["project"] == "testing")
        let deletion = ResourceBatch(.delete, rows: [renamed])
        #expect(deletion.changes(names: [:], confirmation: "").isEmpty)
        try demo.commit(deletion.changes(names: [:], confirmation: deletion.phrase))
        #expect(checkpoints.count == 3)
        #expect(demo.snapshot.resources.count == first.resources.count - 1)
        #expect(DemoEnvironment().snapshot.resources == first.resources)
        #expect(DemoEnvironment(snapshot: after).snapshot.resources.first == renamed)
    }

    @Test func staleEditsRejectWholeBatch() throws {
        let demo = DemoEnvironment()
        let original = demo.snapshot.resources
        var stale = original[1]
        stale.name = "stale"
        let edits = [ResourcePreview(original: original[0], updated: nil),
                     ResourcePreview(original: stale, updated: nil)]
        do {
            try demo.commit(edits)
            Issue.record("Stale edits should fail.")
        } catch DemoEnvironment.EditError.stale {}
        #expect(demo.snapshot.resources == original)
    }

    @Test func restrictedAccountRejectsEdits() throws {
        let demo = DemoEnvironment(profile: .restricted)
        let first = try #require(demo.snapshot.resources.first)
        do {
            try demo.commit([ResourcePreview(original: first, updated: nil)])
            Issue.record("Read-only edits should fail.")
        } catch DemoEnvironment.EditError.readOnly {}
        #expect(demo.snapshot.resources.first == first)
    }

    @Test func interruptedAndDegradedLoads() async throws {
        let demo = DemoEnvironment(latency: .seconds(30))
        let task = Task { try await demo.load("demo") }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Cancelled requests should not finish.")
        } catch is CancellationError {}
        demo.latency = .zero
        demo.failure = .offline
        do {
            _ = try await demo.load("demo")
            Issue.record("Offline request succeeded.")
        } catch URLError.notConnectedToInternet {}
        demo.failure = .rateLimited
        do {
            _ = try await demo.load("demo")
            Issue.record("Rate-limited request succeeded.")
        } catch CloudflareAPIError.httpStatus(429) {}
        demo.failure = .partial
        let partial = try await demo.load("demo")
        #expect(!partial.issues.isEmpty)
        #expect(partial.resources.count < demo.snapshot.resources.count)
        demo.failure = .denied
        let denied = try await demo.load("demo")
        #expect(denied.resources.isEmpty)
        demo.failure = .none
        let recovered = try await demo.load("demo")
        #expect(recovered.resources == demo.snapshot.resources)
    }

    @Test func workspaceDisablesPersistenceAndLiveLoader() async throws {
        let demo = DemoEnvironment()
        let view = ResourceWorkspace(account: "demo", store: ResourceStore(), remember: true, demo: demo) { _ in
            Issue.record("Demo escaped into the supplied live loader.")
            throw URLError(.badURL)
        }
        #expect(!view.remember)
        #expect(view.access == nil)
        let loaded = try await view.load("demo")
        #expect(loaded.resources == demo.snapshot.resources)
        func cloud() -> (any TableCloudStore)? {
            Issue.record("Disabled preferences evaluated cloud storage.")
            return nil
        }
        let preference = TablePreference(key: "test", value: Binding.constant(1), enabled: false, cloud: cloud())
        #expect(preference.cloud == nil)
    }
}

@MainActor
@Test func demoAccessoryOnlyReceivesOneSimulatedSelection() throws {
    let rows = Array(DemoEnvironment.sample().resources.prefix(2))
    #expect(EnvironmentValues().demoInspectorAccessory == nil)
    #expect(DemoInspectorSelection(rows: [], simulated: true) == nil)
    #expect(DemoInspectorSelection(rows: rows, simulated: true) == nil)
    #expect(DemoInspectorSelection(rows: [rows[1]], simulated: false) == nil)
    let selection = try #require(DemoInspectorSelection(rows: [rows[1]], simulated: true))
    #expect(selection.name == "edge-router")
    #expect(selection.typeName == "Worker")
    #expect(selection.tagCount == 2)
}
