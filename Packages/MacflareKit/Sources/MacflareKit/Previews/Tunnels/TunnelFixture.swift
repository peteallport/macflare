// Created by Peter C. Allport on 12/18/26.

import SwiftUI

/// Shared by the offline demo, catalog, and previews. No account or local discovery is needed.
enum TunnelFixture {
    static let development = TunnelRow(
        id: "sample",
        named: NamedTunnel(id: "sample", name: "Development", status: "healthy", config_src: "cloudflare"),
        observations: [.init(port: 20241, tunnel: "sample", connector: "demo-west", quick: nil, ready: true)]
    )

    @MainActor static func controller(browser: TunnelBrowserState = .init()) -> TunnelsController {
        let named = [development.named].compactMap { $0 } + [
            NamedTunnel(id: "docs", name: "Documentation", status: "healthy", config_src: "cloudflare"),
            NamedTunnel(id: "preview", name: "Preview", status: "inactive", config_src: "local"),
            NamedTunnel(id: "staging", name: "Staging", status: "degraded", config_src: "cloudflare"),
        ]
        let quick = ConnectorObservation(port: 20242, tunnel: nil, connector: nil,
                                         quick: URL(string: "https://sample.trycloudflare.com"), ready: true)
        let controller = TunnelsController(sample: named, observations: development.observations + [quick])
        controller.browser = browser
        return controller
    }

    static func connectors(for id: String) -> [TunnelConnector] {
        id == development.id ? [.init(id: "demo-west", conns: [.init(colo_name: "SFO")])] : []
    }

    static func map(for row: TunnelRow) -> ResourceMap {
        var result = ResourceMap(tunnel: row)
        guard row.named?.id == development.id else { return result }
        var config = TunnelValue.emptyConfig
        config.routes = [
            .object(["hostname": .string("api.example.test"), "service": .string("http://localhost:8080")]),
            .object(["hostname": .string("docs.example.test"), "service": .string("http://localhost:3000")]),
        ] + config.routes
        result.addIngress(config, source: "Cloudflare")
        result.addPrivateRoutes([PrivateRoute(tunnel_id: development.id, network: "192.0.2.0/24")])
        return result
    }
}

struct TunnelDemoView: View {
    var showingMap = false

    var body: some View {
        let browser = TunnelBrowserState(selected: showingMap ? TunnelFixture.development.id : nil, showingMap: showingMap)
        TunnelsWorkspace(controller: TunnelFixture.controller(browser: browser))
    }
}

#if DEBUG
#Preview("Tunnels") { TunnelDemoView().frame(width: 1024, height: 520) }
#Preview("Tunnel Map") { TunnelDemoView(showingMap: true).frame(width: 1100, height: 660) }
#endif
