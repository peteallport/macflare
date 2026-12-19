//
//  SessionStorageMonitor.swift
//  MacflareKit
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation
import Observation

/// Observe actual session storage operations. Never probe, copy a token, or retain an error for diagnostics.
@MainActor
@Observable
final class SessionStorageMonitor: AuthTokenStoring {
    enum Status: String {
        case memory = "Memory Only"
        case unconfigured = "No Registration"
        case configured = "Configured, Untested"
        case available = "Last Access Succeeded"
        case failed = "Last Access Failed"
    }

    private let storage: any AuthTokenStoring
    private(set) var status = Status.configured

    init(_ storage: any AuthTokenStoring) { self.storage = storage }

    private func observe<Value>(_ action: () throws -> Value) rethrows -> Value {
        do {
            let value = try action()
            status = .available
            return value
        } catch {
            status = .failed
            throw error
        }
    }

    func save(_ token: AuthToken) throws { try observe { try storage.save(token) } }
    func load() throws -> AuthToken? { try observe { try storage.load() } }
    func delete() throws { try observe { try storage.delete() } }
}
