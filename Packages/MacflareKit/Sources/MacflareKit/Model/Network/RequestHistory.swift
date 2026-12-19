//
//  RequestHistory.swift
//  MacflareKit
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation
import Observation

/// One bounded, memory-only stream per authentication manager. No request or response content escapes.
@MainActor
@Observable
final class RequestHistory {
    struct Entry: Equatable {
        enum Outcome: Equatable {
            case http(Int), cancelled, offline, timedOut, invalid, failed

            var title: String {
                switch self {
                case .http(let code): "HTTP \(code)"
                case .cancelled: "Cancelled"
                case .offline: "Offline"
                case .timedOut: "Timed Out"
                case .invalid: "Invalid Response"
                case .failed: "Transport Failed"
                }
            }
        }

        let outcome: Outcome
        let milliseconds: Int
        var text: String { "\(outcome.title) · \(milliseconds) ms" }
    }

    private(set) var entries: [Entry] = []

    func clear() { entries.removeAll() }

    func measure(_ operation: () async throws -> (Data, URLResponse)) async rethrows -> (Data, URLResponse) {
        let start = ContinuousClock.now
        var outcome = Entry.Outcome.failed
        defer {
            let elapsed = start.duration(to: .now).components
            let milliseconds = Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
            entries.append(Entry(outcome: outcome, milliseconds: milliseconds))
            if entries.count > 50 { entries.removeFirst() }
        }
        do {
            let response = try await operation()
            if let code = (response.1 as? HTTPURLResponse)?.statusCode, (100 ... 599).contains(code) {
                outcome = .http(code)
            } else {
                outcome = .invalid
            }
            return response
        } catch {
            if error is CancellationError {
                outcome = .cancelled
            } else if let failure = error as? URLError {
                switch failure.code {
                case .cancelled: outcome = .cancelled
                case .notConnectedToInternet: outcome = .offline
                case .timedOut: outcome = .timedOut
                default: break
                }
            }
            throw error
        }
    }
}
