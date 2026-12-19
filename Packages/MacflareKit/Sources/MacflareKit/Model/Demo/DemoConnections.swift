// Created by Peter C. Allport on 12/18/26.

extension DemoEnvironment {
    /// Simulate only declared sample bindings. A deleted destination disappears from the next map.
    static func connections(_ row: Resource, rows: [Resource]) -> ResourceMap {
        let tunnel = TunnelFixture.development
        if row.id == Resource.ID(type: "cloudflared_tunnel", raw: tunnel.id) {
            return TunnelFixture.map(for: tunnel)
        }
        var map = ResourceMap(row, rows: rows)
        if row.id == edgeWorker.id {
            let bindings: Set<Resource.ID> = [
                .init(type: "d1_database", raw: "sample-2"), .init(type: "kv_namespace", raw: "sample-3"),
                .init(type: "r2_bucket", raw: "sample-4"), .init(type: "queue", raw: "sample-5"),
            ]
            map.outputs = rows.filter { bindings.contains($0.id) }.map { MapEndpoint($0) }
        }
        return map
    }
}
