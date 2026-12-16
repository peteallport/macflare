//
//  ResourceStore.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import Foundation
import Observation

/// Scoped to the signed-in window. Dropping the workspace discards its cache.
@Observable
@MainActor
final class ResourceStore {
    private(set) var snapshot: InventorySnapshot?
    private(set) var failure: String?
    private(set) var refreshing = false
    private(set) var retrySeconds = 300
    @ObservationIgnored private var cache: [String: InventorySnapshot] = [:]
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var current: String?

    func resources(for account: String) -> [Resource] {
        current == account ? snapshot?.resources ?? [] : []
    }

    /// Show the first completed listings during a cold scan. Keep the last full
    /// snapshot visible on subsequent refreshes, even if a product times out.
    func preview(for account: String) -> @MainActor @Sendable (InventorySnapshot) -> Void {
        let expected = request
        return { [weak self] partial in
            guard let self, !Task.isCancelled, refreshing, request == expected,
                  current == account, snapshot == nil else { return }
            snapshot = InventorySnapshot(resources: partial.resources,
                                         issues: partial.issues + ["Extended inventory pending"], updated: partial.updated)
        }
    }

    func retain(accounts: Set<String>) {
        cache = cache.filter { accounts.contains($0.key) }
        if let current, !accounts.contains(current) {
            select(nil)
        }
    }

    func select(_ account: String?) {
        guard current != account else { return }
        request = UUID()
        current = account
        snapshot = account.flatMap { cache[$0] }
        failure = nil
        refreshing = false
        retrySeconds = 300
    }

    func applyConfirmedTags(_ changes: [Resource.ID: [String: String]], account: String) {
        guard current == account, let snapshot, !changes.isEmpty else { return }
        var rows = snapshot.resources
        for index in rows.indices {
            if let tags = changes[rows[index].id] { rows[index].tags = tags }
        }
        let confirmed = InventorySnapshot(resources: rows, issues: snapshot.issues, updated: snapshot.updated)
        cache[account] = confirmed
        self.snapshot = confirmed
    }

    func refresh(_ load: (String) async throws -> InventorySnapshot) async {
        guard let account = current, !Task.isCancelled else { return }
        let id = UUID()
        request = id
        refreshing = true
        defer { if request == id { refreshing = false } }
        do {
            let result = try await load(account)
            guard request == id, !Task.isCancelled else { return }
            cache[account] = result
            snapshot = result
            failure = nil
            retrySeconds = result.issues.isEmpty ? 300 : min(retrySeconds * 2, 3600)
        } catch {
            guard request == id, !Task.isCancelled, !(error is CancellationError) else { return }
            retrySeconds = min(retrySeconds * 2, 3600)
            switch error {
            case URLError.notConnectedToInternet: failure = "Offline"
            case CloudflareAPIError.httpStatus(429): failure = "Rate limit reached"
            case CloudflareAPIError.httpStatus(let status): failure = "Refresh failed (HTTP \(status))"
            default: failure = "Refresh failed"
            }
        }
    }
}
