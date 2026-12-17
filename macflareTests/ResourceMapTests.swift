//
//  ResourceMapTests.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI
import Testing
@testable import macflare

@MainActor
struct ResourceMapTests {
    @Test func workerMapUsesConfiguredTargetsOnly() async throws {
        let row = Resource(id: .init(type: "worker", raw: "one"), name: "gateway", zone: nil, tags: nil)
        let db = Resource(id: .init(type: "d1_database", raw: "db"), name: "orders", zone: nil, tags: nil)
        let inventory = ResourceInventory { path, _ in
            if path == "accounts/test/workers/domains" {
                return Data(#"{"success":true,"result":[{"id":"route","hostname":"app.example.test","service":"gateway"}]}"#.utf8)
            }
            #expect(path == "accounts/test/workers/scripts/gateway/settings")
            return Data(#"{"success":true,"result":{"bindings":[{"type":"d1","name":"DB","id":"db"},{"type":"queue","name":"JOBS","queue_name":"tasks"},{"type":"plain_text","name":"IGNORED","text":"hidden"}]}}"#.utf8)
        }
        let request = ProductRequest(source: ProductSource("worker_domain", "workers/domains"), root: "accounts/test")
        let domains = try await request.list(using: inventory, tagged: [])
        let rows = [row, db] + domains
        let map = try await ResourceMap.configured(row, rows: rows, account: "test", inventory: inventory)
        #expect(map.inputs.map(\.title) == ["app.example.test"])
        #expect(map.outputs.map(\.title) == ["orders", "tasks"])
        #expect(map.outputs.first?.resource == db.id)
        #expect(map.outputs.last?.resource == nil)
        let database = ResourceMap(db, rows: rows)
        #expect(database.withKnownInputs(from: [row.id: map]).inputs.first?.resource == row.id)
        let domain = try #require(domains.first)
        #expect(ResourceMap(domain, rows: rows).outputs.first?.resource == row.id)
        let duplicate = Resource(id: .init(type: "worker", raw: "two"), name: row.name, zone: nil, tags: nil)
        #expect(ResourceMap(domain, rows: rows + [duplicate]).outputs.first?.resource == nil)
    }

    @Test func pagesMapUsesProductionOnly() async throws {
        let row = Resource(id: .init(type: "pages_project", raw: "site"), name: "site", zone: nil, tags: nil)
        let inventory = ResourceInventory { path, _ in
            #expect(path == "accounts/test/pages/projects/site")
            return Data(#"{"success":true,"result":{"domains":["site.example.test"],"deployment_configs":{"preview":{"services":{"DEV":{"service":"dev"}}},"production":{"kv_namespaces":{"CACHE":{"namespace_id":"kv"}},"r2_buckets":{"IMAGES":{"name":"images"}}}}}}"#.utf8)
        }
        let map = try await ResourceMap.configured(row, rows: [row], account: "test", inventory: inventory)
        #expect(map.inputs.map(\.title) == ["site.example.test"])
        #expect(map.outputs.map(\.title) == ["images", "kv"])
    }

    @Test func localTunnelPairsRulesAndRedactsOrigins() async throws {
        let config = """
        tunnel: local
        ingress:
          - hostname: app.example.test
            service: https://localhost:8080/internal?ref=hidden
          - service: http_status:404
        """
        let file = TunnelFile(url: URL(filePath: "/tmp/config.yml"), tunnel: "local", source: config)
        let row = TunnelRow(id: "local", files: [file])
        var map = await ResourceMap.tunnel(row, api: nil, fixture: false)
        map.addPrivateRoutes([PrivateRoute(tunnel_id: row.id, network: "192.0.2.0/24")])
        #expect(map.inputs.map(\.title) == ["app.example.test", "Catch-All", "192.0.2.0/24"])
        #expect(map.outputs.map(\.title) == ["https://localhost:8080", "HTTP 404"])
        #expect(map.inputs.map(\.pair) == [0, 1, nil])
        #expect(map.outputs.map(\.pair) == [0, 1])
        #expect(ResourceMap.origin("unix:/private/local.sock") == "Local Service")
        #expect(ResourceMap.origin("https://name@internal.example.test/data") == "https://internal.example.test")
    }

    @Test func externalQuickTunnelDoesNotInventAnOrigin() async throws {
        let url = try #require(URL(string: "https://sample.trycloudflare.com"))
        let observation = ConnectorObservation(port: 20241, tunnel: nil, connector: nil, quick: url, ready: true)
        let row = TunnelRow(id: "quick-20241", observations: [observation])
        let map = await ResourceMap.tunnel(row, api: nil, fixture: false)
        #expect(map.inputs.map(\.title) == ["sample.trycloudflare.com"])
        #expect(map.outputs.isEmpty)
        #expect(map.unavailable == ["Local Service"])
    }

    @Test func tunnelMapPreservesIngressOrderAndUnknownPrivateTargets() async throws {
        let row = TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Development", status: "healthy"))
        let map = await ResourceMap.tunnel(row, api: nil, fixture: true)
        let focused = map.withKnownInputs(from: [:])
        #expect(focused.inputs.map(\.pair) == [0, 1, 2, nil])
        #expect(focused.outputs.map(\.pair) == [0, 1, 2])
        #expect(focused.status == "Healthy")
    }
}
