//
//  ResourceMap.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation

/// One hop from the focused resource. A pair joins one ingress rule to its own origin.
struct MapEndpoint: Hashable, Sendable {
    let title: String
    let detail: String
    let symbol: String
    var resource: Resource.ID?
    var pair: Int?
    var lastChanged: Date?

    init(_ title: String, _ detail: String, _ symbol: String, resource: Resource.ID? = nil, pair: Int? = nil, lastChanged: Date? = nil) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.resource = resource
        self.pair = pair
        self.lastChanged = lastChanged
    }

    init(_ row: Resource, detail: String? = nil) {
        self.init(row.name, detail ?? Resource.title(row.id.type), row.symbol, resource: row.id, lastChanged: row.lastChanged)
    }
}

struct ResourceMap: Equatable, Sendable {
    let center: MapEndpoint
    var inputs = [MapEndpoint]()
    var outputs = [MapEndpoint]()
    var status: String?
    var unavailable = [String]()
    var rateLimited = false

    func withKnownInputs(from maps: [Resource.ID: Self]) -> Self {
        guard let id = center.resource else { return self }
        var result = self
        let linked = maps.values.filter { parent in
            parent.center.resource != id && parent.outputs.contains { $0.resource == id }
        }
        for parent in linked.sorted(by: { $0.center.title.localizedStandardCompare($1.center.title) == .orderedAscending }) {
            if !inputs.contains(where: { $0.resource == parent.center.resource }) {
                result.inputs.append(parent.center)
            }
        }
        return result
    }

    /// Resolve only unambiguous relationships in this account's inventory.
    init(_ focus: Resource, rows: [Resource]) {
        center = MapEndpoint(focus)
        if let zone = focus.zone, focus.id.type != "zone",
           let parent = rows.first(where: { $0.id == Resource.ID(type: "zone", raw: zone) }) {
            inputs.append(MapEndpoint(parent))
        }
        if focus.id.type == "zone" {
            outputs = rows.filter { $0.zone == focus.id.raw && $0.id != focus.id }.map { MapEndpoint($0) }
        }
        if let script = focus.workerScript {
            let matches = rows.filter { $0.id.type == "worker" && $0.name == script }
            let target = matches.count == 1 ? matches.first : nil
            outputs.append(MapEndpoint(script, "Worker", "bolt", resource: target?.id, lastChanged: target?.lastChanged))
        }
        if focus.id.type == "worker", rows.lazy.filter({ $0.id.type == "worker" && $0.name == focus.name }).prefix(2).count == 1 {
            inputs += rows.filter { $0.workerScript == focus.name }.map { MapEndpoint($0) }
        }
        let parents = ["worker_version": "worker", "worker_deployment": "worker", "access_application_policy": "access_application",
                       "namespace_worker": "dispatch_namespace", "ai_search_instance": "ai_search_namespace"]
        if let parent = focus.id.parent, let kind = parents[focus.id.type],
           let row = rows.first(where: { $0.id == Resource.ID(type: kind, raw: parent) }) {
            inputs.append(MapEndpoint(row))
        }
        if focus.id.type != "worker" {
            outputs += rows.filter { $0.id.parent == focus.id.raw && parents[$0.id.type] == focus.id.type }.map { MapEndpoint($0) }
        }
    }

    init(tunnel: TunnelRow) {
        let quick = tunnel.quick != nil || tunnel.id.hasPrefix("quick-")
        center = MapEndpoint(tunnel.title, quick ? "Quick Tunnel" : "Cloudflare Tunnel", quick ? "bolt" : "network")
        status = [tunnel.named?.status?.capitalized, tunnel.local ? "This Mac · " + tunnel.state : nil]
            .compactMap { $0 }.joined(separator: "   ")
        if let url = tunnel.quick {
            inputs.append(MapEndpoint(url.host ?? url.absoluteString, "Temporary Hostname", "globe", pair: 0))
        }
        if quick, let origin = tunnel.running.first?.name {
            outputs.append(MapEndpoint(Self.origin(origin), "Local Service", "desktopcomputer", pair: 0))
        } else if quick {
            unavailable.append("Local Service")
        }
        for file in tunnel.files {
            if let config = try? TunnelYAML.decode(file.source) {
                addIngress(config, source: file.url.lastPathComponent)
            } else { unavailable.append("Local Configuration") }
        }
    }

    /// Never display embedded credentials, file paths, query strings, or fragments.
    static func origin(_ service: String) -> String {
        if service.hasPrefix("http_status:"), let status = Int(service.dropFirst(12)) { return "HTTP \(status)" }
        if ["hello_world", "hello-world", "bastion"].contains(service) { return service }
        guard let url = URLComponents(string: service), let host = url.host, !host.isEmpty,
              let scheme = url.scheme else { return "Local Service" }
        return scheme + "://" + host + (url.port.map { ":\($0)" } ?? "")
    }

    mutating func addIngress(_ config: TunnelValue, source: String) {
        for (index, rule) in config.routes.enumerated() {
            guard let service = rule["service"]?.text else { unavailable.append("Origin"); continue }
            let pair = inputs.count
            let name = rule["hostname"]?.text ?? (rule["path"] == nil ? "Catch-All" : "Any Hostname")
            let path = rule["path"]?.text.map { " · " + $0 } ?? ""
            inputs.append(MapEndpoint(name, "Rule \(index + 1)" + path, "globe", pair: pair))
            let fallback = service.hasPrefix("http_status:")
            outputs.append(MapEndpoint(Self.origin(service), "Rule \(index + 1) · " + source, fallback ? "arrowshape.turn.up.backward" : "server.rack", pair: pair))
        }
    }

    mutating func addPrivateRoutes(_ routes: [PrivateRoute]) {
        for route in routes {
            let kind = route.network == nil ? "Private Hostname" : "Private IP Range"
            let network = route.virtual_network_id.map { " · " + $0 } ?? ""
            inputs.append(MapEndpoint(route.target, kind + network, "lock.shield"))
        }
    }

    @MainActor static func tunnel(_ row: TunnelRow, api: TunnelAPI?, fixture: Bool) async -> Self {
        var result = Self(tunnel: row)
        guard let item = row.named else { return result }
        if fixture {
            if item.id == "sample" {
                var config = TunnelValue.emptyConfig
                config.routes = [
                    .object(["hostname": .string("api.example.test"), "service": .string("http://localhost:8080")]),
                    .object(["hostname": .string("docs.example.test"), "service": .string("http://localhost:3000")]),
                ] + config.routes
                result.addIngress(config, source: "Cloudflare")
                result.addPrivateRoutes([PrivateRoute(tunnel_id: item.id, network: "192.0.2.0/24")])
            }
            return result
        }
        guard let api else { result.unavailable.append("Account Routes"); return result }
        if item.remote {
            do { result.addIngress(try await api.config(item.id), source: "Cloudflare") }
            catch { result.unavailable.append("Cloudflare Configuration") }
        } else if row.files.isEmpty { result.unavailable.append("Local Configuration") }
        if !Task.isCancelled {
            do { result.addPrivateRoutes(try await api.routes(item.id)) }
            catch { result.unavailable.append("Private Routes") }
        }
        return result
    }
}
