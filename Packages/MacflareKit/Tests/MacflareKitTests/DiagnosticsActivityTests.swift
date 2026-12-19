//
//  DiagnosticsActivityTests.swift
//  MacflareKitTests
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation
import Testing
@testable import MacflareKit

@MainActor
struct DiagnosticsActivityTests {
    private final class Storage: AuthTokenStoring {
        var reads = 0
        var fails = false

        func save(_: AuthToken) throws {}
        func delete() throws {}
        func load() throws -> AuthToken? {
            reads += 1
            if fails { throw URLError(.cannotOpenFile) }
            return nil
        }
    }

    @Test func storageHealthReflectsOnlyRealOperations() async {
        let storage = Storage()
        var configuration = CloudflareOAuthConfig(clientID: "sample")
        configuration.includeRegisteredReads("dns.read dns.read unknown.write tag.read")
        let manager = CloudflareAuthManager(keychain: storage, configuration: configuration)
        let before = DiagnosticsReport.Status(manager)
        #expect(before.storage == .configured)
        #expect(before.registeredReads == 3)
        #expect(before.grantedReads == nil)
        #expect(storage.reads == 0)
        storage.fails = true
        await manager.restore()
        #expect(DiagnosticsReport.Status(manager).storage == .failed)
        storage.fails = false
        await manager.retry()
        #expect(DiagnosticsReport.Status(manager).storage == .available)
        #expect(storage.reads == 2)
        #expect(manager.makeAPIClient().requestHistory === manager.requestHistory)
    }

    @Test func permissionCountsExcludeWriteAndRefreshGrants() {
        let grants: Set<String> = ["workers-scripts.metadata_read", "dns.read", "offline_access", "tag.write", "unexpected"]
        #expect(CloudflareAuthManager.readCount(grants) == 2)
        var report = DiagnosticsReport()
        var status = DiagnosticsReport.Status(configured: true, state: .signedIn, loading: false, hasError: false, hasAccounts: true)
        status.registeredReads = 3
        status.grantedReads = 2
        report.record(status)
        #expect(report.text(including: []).contains("Registered Reads: 3"))
        #expect(report.text(including: []).contains("Granted Reads: 2"))
        #expect(report.text(including: []).contains("Local Only"))
        status.cloudConfigured = true
        report.record(status)
        #expect(report.text(including: []).contains("iCloud Configured"))
    }

    @Test func transportSummaryOmitsURLHeadersAndBody() async throws {
        let log = RequestHistory()
        let url = try #require(URL(string: "https://fixture.invalid/never-export"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil,
                                                  headerFields: ["X-Test": "never-export"]))
        let data = Data("never-export".utf8)
        let result = try await log.measure {
            try await Task.sleep(for: .milliseconds(3))
            return (data, response)
        }
        #expect(result.0 == data)
        let entry = try #require(log.entries.first)
        #expect(entry.outcome == .http(429))
        #expect(entry.milliseconds >= 1)
        let text = DiagnosticsReport().text(including: log.entries)
        #expect(!text.contains("never-export"))
        #expect(!text.contains("fixture.invalid"))
        #expect(text.contains("HTTP 429"))
        let items = ["Session · Loading", entry.text]
        #expect(DiagnosticsReport.matching(items, query: "429 htTP") == [entry.text])
        #expect(DiagnosticsReport.matching(items, query: "429 session").isEmpty)
        #expect(DiagnosticsReport.matching(items, query: "") == items)
    }

    @Test func transportFailuresAreRethrownAndHistoryIsBounded() async throws {
        let history = RequestHistory()
        for _ in 0 ..< 52 {
            do {
                _ = try await history.measure { throw URLError(.timedOut) }
                Issue.record("Expected original timeout")
            } catch let error as URLError {
                #expect(error.code == .timedOut)
            }
        }
        #expect(history.entries.count == 50)
        #expect(history.entries.last?.outcome == .timedOut)
        do {
            _ = try await history.measure { throw CancellationError() }
            Issue.record("Expected cancellation")
        } catch is CancellationError {}
        #expect(history.entries.last?.outcome == .cancelled)
        history.clear()
        #expect(history.entries.isEmpty)
    }
}
