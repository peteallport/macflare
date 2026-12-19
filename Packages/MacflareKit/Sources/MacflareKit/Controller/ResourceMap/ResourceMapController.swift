// Created by Peter C. Allport on 12/18/26.

import Observation

/// A map cache belongs to one inventory revision. Cancelled reads cannot populate a new selection.
@MainActor
@Observable
final class ResourceMapController {
    private var maps = [Resource.ID: ResourceMap]()
    private(set) var completed = 0
    private(set) var failed = 0
    private(set) var limited = false

    func map(for id: Resource.ID) -> ResourceMap? {
        maps[id]?.withKnownInputs(from: maps)
    }

    func load(_ row: Resource, using connections: (Resource) async -> ResourceMap) async {
        guard maps[row.id] == nil, !Task.isCancelled else { return }
        let result = await connections(row)
        guard !Task.isCancelled else { return }
        maps[row.id] = result
    }

    func scan(_ services: [Resource], using connections: (Resource) async -> ResourceMap) async {
        completed = 0
        failed = 0
        limited = false
        for service in services {
            guard !Task.isCancelled else { return }
            let result = await connections(service)
            guard !Task.isCancelled else { return }
            maps[service.id] = result
            completed += 1
            if !result.unavailable.isEmpty { failed += 1 }
            if result.rateLimited { limited = true; return }
        }
    }
}
