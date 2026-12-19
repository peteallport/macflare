//
//  ResourceMapTests.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI
import Testing
@testable import MacflareKit

@MainActor
struct ResourceMapTests {
    private func symmetricMap(rows: Int) -> DiagramMetrics {
        let worker = Resource(id: .init(type: "worker", raw: "edge"), name: "edge", zone: nil, tags: nil)
        var map = ResourceMap(worker, rows: [])
        map.inputs = Array(repeating: MapEndpoint("example.test", "Domain", "globe"), count: rows)
        map.outputs = map.inputs
        return DiagramMetrics(map)
    }

    @Test func demoConnectionsFollowTheSharedInventory() throws {
        let demo = DemoEnvironment(profile: .enterprise)
        let original = demo.snapshot
        let worker = DemoEnvironment.edgeWorker
        let map = DemoEnvironment.connections(worker, rows: original.resources)
        #expect(map.inputs.map(\.title) == ["api.example.test", "example.test/v1/*"])
        #expect(map.outputs.map(\.title) == ["orders", "sessions", "product-images", "fulfillment"])
        #expect(map.outputs.compactMap(\.resource) == original.resources[2 ... 5].map(\.id))
        let tunnel = try #require(original.resources.first { $0.id.type == "cloudflared_tunnel" })
        #expect(DemoEnvironment.connections(tunnel, rows: original.resources) == TunnelFixture.map(for: TunnelFixture.development))
        try demo.commit([ResourcePreview(original: original.resources[2], updated: nil)])
        #expect(demo.snapshot.updated > original.updated)
        let changed = DemoEnvironment.connections(worker, rows: demo.snapshot.resources)
        #expect(changed.outputs == Array(map.outputs.dropFirst()))
    }

    @Test func mapScanStopsAtRateLimitAndKeepsCompletedRelationships() async {
        let rows = DemoEnvironment.sample(count: 11).resources
        let controller = ResourceMapController()
        await controller.scan([rows[1], rows[2], rows[3]]) { row in
            var result = DemoEnvironment.connections(row, rows: rows)
            if row.id == rows[2].id {
                result.unavailable = ["Bindings"]
                result.rateLimited = true
            }
            return result
        }
        #expect(controller.completed == 2)
        #expect(controller.failed == 1)
        #expect(controller.limited)
        #expect(controller.map(for: rows[2].id)?.inputs.first?.resource == rows[1].id)
        #expect(controller.map(for: rows[3].id) == nil)
    }

    @Test func cancelledMapLoadCanBeRetried() async {
        let worker = DemoEnvironment.edgeWorker
        let controller = ResourceMapController()
        let task = Task {
            await controller.load(worker) { row in
                withUnsafeCurrentTask { $0?.cancel() }
                return ResourceMap(row, rows: [])
            }
        }
        await task.value
        #expect(controller.map(for: worker.id) == nil)
        await controller.load(worker) { ResourceMap($0, rows: []) }
        #expect(controller.map(for: worker.id)?.center.resource == worker.id)
    }

    @Test func mapUsesLatestAvailableResourceDates() async throws {
        let inventory = ResourceInventory { path, _ in
            if path == "accounts/test/workers/workers" {
                return Data(#"{"success":true,"result":[{"id":"w","name":"edge","created_on":"1970-01-01T00:00:10Z","updated_on":"1970-01-01T00:00:20Z"}]}"#.utf8)
            }
            if path == "accounts/test/workers/domains" {
                return Data(#"""
                {"success":true,"result":[
                  {"id":"d","hostname":"api.example.test","service":"edge","created_at":"1970-01-01T00:00:12Z","modified_on":"1970-01-01T00:01:40.250Z"},
                  {"id":"e","hostname":"docs.example.test","service":"edge","created_at":"1970-01-01T00:00:30Z","modified_on":"unknown"}
                ]}
                """#.utf8)
            }
            return Data(#"{"success":true,"result":[],"result_info":{"count":0}}"#.utf8)
        }
        let rows = try await inventory.load(account: "test").resources
        let worker = try #require(rows.first)
        let request = ProductRequest(source: ProductSource("worker_domain", "workers/domains"), root: "accounts/test")
        let domains = try await request.list(using: inventory, tagged: [])
        let map = ResourceMap(worker, rows: rows + domains)
        #expect(map.center.lastChanged == Date(timeIntervalSince1970: 20))
        #expect(map.inputs.compactMap(\.lastChanged) == [Date(timeIntervalSince1970: 100.25), Date(timeIntervalSince1970: 30)])
    }

    @Test func overlappingCardsKeepTheirLabelsOutlinesAndPortsTogether() {
        let worker = Resource(id: .init(type: "worker", raw: "edge"), name: "edge", zone: nil, tags: nil)
        var map = ResourceMap(worker, rows: [])
        let older = DiagramNode.branch(input: true, index: 0)
        let newer = DiagramNode.branch(input: true, index: 1)
        map.inputs = [MapEndpoint("api.example.test", "Domain", "globe", lastChanged: Date(timeIntervalSince1970: 10)),
                      MapEndpoint("example.test/*", "Route", "arrow.triangle.branch", lastChanged: Date(timeIntervalSince1970: 20))]
        var layout = DiagramLayout(size: CGSize(width: 1080, height: 660), metrics: DiagramMetrics(map), camera: DiagramCamera(zoom: 1.25))
        layout.move(newer, by: CGSize(width: -40, height: -DiagramLayout.pitch * layout.zoom))
        let columns = [true, false].map { DiagramColumn(input: $0, layout: layout) }
        var order = DiagramOrder()
        func stack(dragging: DiagramNode? = nil, hovered: MapEndpoint? = nil) -> DiagramStack {
            DiagramStack(layout: layout, columns: columns, dragging: dragging,
                         hovered: hovered, order: order)
        }
        #expect(stack().cards.first?.id == newer)
        order.selected = map.inputs[1]
        #expect(stack(hovered: map.inputs[0]).cards.first?.id == older)
        #expect(stack(dragging: older, hovered: map.inputs[1]).cards.first?.id == older)
        order.didMove(older)
        #expect(stack(hovered: map.inputs[1]).cards.first?.id == newer)
        #expect(stack().cards.first?.id == older)
        order.selected = nil
        #expect(stack().cards.first?.id == older)
        order.didMove(.center)
        #expect(stack().cards.map(\.id) == [.center, older, newer])
        order.didMove(newer)
        #expect(stack().cards.map(\.id) == [newer, .center, older])
        order.selected = map.inputs[0]
        let selected = stack()
        #expect(selected.cards.first?.id == older)
        let wires = DiagramWires(layout: layout, columns: columns, active: map.inputs[0], stack: selected)
        #expect(!wires.ports.contains { $0.id == .input(1) })
        let source = columns[0].route(1, in: layout).source
        let point = CGPoint(x: source.x, y: source.y + 12)
        #expect(selected.covers[newer]?.contains(point) == true)
        let border = layout.outline(columns: columns, ports: wires.ports, active: nil, border: .neutral, covers: selected.covers)
        #expect(!border.contains(point))

        order.selected = nil
        order.resetMoves()
        #expect(stack().cards.first?.id == newer)
        order.didMove(newer)
        map.inputs[0].lastChanged = nil
        map.inputs[1].lastChanged = nil
        layout = DiagramLayout(size: layout.viewport, metrics: DiagramMetrics(map), camera: layout.camera, offsets: layout.offsets)
        let undated = DiagramStack(layout: layout, columns: [DiagramColumn(input: true, layout: layout)],
                                   dragging: nil, hovered: nil, order: order)
        #expect(undated.cards.map(\.id) == [newer, .center, older])
    }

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

    #if DEBUG
    @Test func shortZoneAndLongDNSRecordFitTheirFullLabels() {
        let metrics = DiagramMetrics(.dnsSample)
        let size = CGSize(width: 946, height: 298)
        var layout = DiagramLayout(size: size, metrics: metrics, camera: nil)
        let input = DiagramNode.branch(input: true, index: 0)
        let zone = layout.frame(input)
        let record = layout.frame(.center)
        #expect(layout.camera == .actualSize)
        #expect(zone.width < record.width / 2)
        #expect(zone.height == record.height)
        #expect(zone.union(record).midX == size.width / 2)
        #expect(record.minX - zone.maxX == 66 * layout.zoom)
        for (id, title) in [(input, metrics.map.inputs[0].title), (.center, metrics.map.center.title)] {
            let label = NSHostingView(rootView: Text(title).font(Font(DiagramMetrics.titleFont)).fixedSize())
            let chrome = DiagramMetrics.padding * 2 + DiagramMetrics.icon + DiagramMetrics.spacing
            let slack = layout.cardWidth(id) * DiagramMetrics.scale - chrome - label.fittingSize.width
            #expect(slack >= 0 && slack < 4 * DiagramMetrics.scale)
        }
        layout.camera.zoom = DiagramCamera.maximumZoom
        #expect(layout.frame(input).width == zone.width * 3)
        #expect(layout.frame(.center).width == record.width * 3)
    }
    #endif

    @Test func widthsFollowGlyphsAndIncludeTunnelStatus() {
        var map = ResourceMap(tunnel: TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Dev")))
        map.inputs = [MapEndpoint("iiiii", "IP", "globe"), MapEndpoint("WWWWW", "IP", "globe"),
                      MapEndpoint("x", "Private Hostname", "globe")]
        let metrics = DiagramMetrics(map)
        #expect(metrics.inputs[0] < metrics.inputs[1])
        #expect(metrics.inputs[1] < metrics.inputs[2])
        map.status = "Healthy · This Mac"
        let layout = DiagramLayout(size: CGSize(width: 900, height: 580), metrics: DiagramMetrics(map), camera: nil)
        #expect(layout.cardWidth(.center) > metrics.center)
        let column = DiagramColumn(input: true, layout: layout)
        let routes = column.indices.map { column.route($0, in: layout) }
        #expect(Set(routes.map(\.spine)).count == 1)
        #expect(Set(routes.map(\.source.x)).count == 1)
    }

    @Test func longInteriorRowsBorrowUnusedSpaceAndStayInTheFittedMap() {
        var map = symmetricMap(rows: 3).map
        map.outputs[1] = MapEndpoint(String(repeating: "long-name-", count: 20), "DNS Record", "globe")
        let metrics = DiagramMetrics(map)
        let widest = DiagramNode.branch(input: false, index: 1)
        var layout = DiagramLayout(size: CGSize(width: 780, height: 450), metrics: metrics, camera: nil)
        #expect(layout.cardWidth(.center) == metrics.center)
        #expect(layout.cardWidth(widest) > 2 * metrics.outputs[0])
        #expect(layout.cardWidth(widest) < metrics.outputs[1])
        let wide = DiagramLayout(size: CGSize(width: 1600, height: 450), metrics: metrics, camera: nil)
        #expect(wide.cardWidth(widest) > layout.cardWidth(widest))
        let shallow = DiagramLayout(size: CGSize(width: 780, height: 220), metrics: metrics, camera: nil)
        #expect(shallow.cardWidth(widest) > layout.cardWidth(widest))
        #expect(shallow.frame(widest).maxX <= shallow.viewport.width)
        layout.move(.center, by: CGSize(width: -600, height: 45))
        layout.camera = layout.fitted()
        let bounds = layout.frame(.center).union(layout.frame(widest))
        #expect(bounds.minX >= 0 && bounds.maxX <= layout.viewport.width)
        #expect(abs(bounds.midX - layout.origin.x) < 0.001)
    }

    @Test func tunnelStatusAndOriginsFitWithTheInspectorOpen() {
        let metrics = DiagramMetrics(TunnelFixture.map(for: TunnelFixture.development))
        let layout = DiagramLayout(size: CGSize(width: 655, height: 502), metrics: metrics, camera: nil, headerHeight: 52)
        #expect(layout.cardWidth(.center) == metrics.center)
        for index in metrics.outputs.indices {
            let node = DiagramNode.branch(input: false, index: index)
            #expect(layout.cardWidth(node) == metrics.outputs[index])
            #expect(layout.frame(node).maxX <= layout.viewport.width)
        }
    }

    @Test func embeddedMapFitsBetweenToolbarAndControls() {
        for size in [CGSize(width: 316, height: 271), CGSize(width: 636, height: 361), CGSize(width: 900, height: 580)] {
            let layout = DiagramLayout(size: size, metrics: symmetricMap(rows: 4), camera: nil, headerHeight: 52)
            let first = layout.frame(.branch(input: true, index: 0))
            let last = layout.frame(.branch(input: false, index: 3))
            #expect(first.minX >= 0)
            #expect(first.minY >= layout.headerHeight)
            #expect(last.maxX <= size.width)
            #expect(last.maxY <= size.height - 60)
            #expect(layout.center.y == (size.height + layout.headerHeight - 60) / 2)
        }
    }

    @Test func adaptiveMapZoomAndContinuousRows() {
        let size = CGSize(width: 900, height: 600)
        let small = DiagramLayout(size: size, metrics: symmetricMap(rows: 4), camera: nil)
        #expect(small.zoom == 1.25)
        #expect(small.camera == .actualSize)
        #expect(small.camera.displayedZoom == 1)
        #expect(DiagramCamera(zoom: 1).displayedZoom == 0.8)
        #expect(DiagramCamera(zoom: 3).displayedZoom == 2.4)
        let crowded = DiagramLayout(size: size, metrics: symmetricMap(rows: 6), camera: nil)
        #expect(crowded.zoom < small.zoom)
        #expect(crowded.zoom == crowded.fit)
        let large = DiagramLayout(size: size, metrics: symmetricMap(rows: 1000), camera: nil)
        #expect(large.zoom == 0.875)
        #expect(large.camera.displayedZoom == 0.7)
        #expect(large.visible(count: 1000, rows: 1000).count < 12)
        var moved = large.camera
        let last = large.position(.branch(input: false, index: 999))
        moved.move(by: CGSize(width: 0, height: large.origin.y - last.y))
        let bottom = DiagramLayout(size: size, metrics: large.metrics, camera: moved)
        #expect(bottom.visible(count: 1000, rows: 1000).contains(999))
        #expect(bottom.visible(count: 0, rows: 0).isEmpty)
        let overview = DiagramLayout(size: size, metrics: large.metrics, camera: DiagramCamera(zoom: large.fit))
        #expect(overview.overview)
        #expect(overview.visible(count: 1000, rows: 1000) == 0 ..< 1000)
        #expect(overview.gridSpacing == overview.zoom * 20)
        #expect(small.gridSpacing == 25)
    }

    @Test func interruptedZoomKeepsAnimationFramesInsideElasticLimits() {
        let layout = DiagramLayout(size: CGSize(width: 880, height: 480), metrics: symmetricMap(rows: 4), camera: .actualSize)
        let lower = layout.minimum * (1 - DiagramCamera.stretch)
        let upper = DiagramCamera.maximumZoom * (1 + DiagramCamera.stretch)
        for scale: CGFloat in [-0.25, 0, 0.3, 1.74, 4, 5] {
            var frame = layout
            frame.applyAnimationFrame(DiagramCamera(zoom: scale))
            #expect(frame.zoom == min(upper, max(lower, scale)))
            #expect(frame.visible(count: 3, rows: 4).contains(1))
        }
        var frame = layout
        frame.applyAnimationFrame(DiagramCamera(zoom: .nan))
        frame.applyAnimationFrame(DiagramCamera(zoom: 2, pan: CGSize(width: CGFloat.infinity, height: 0)))
        #expect(frame.camera == layout.camera)
        let fitted = DiagramCamera(zoom: 0.01)
        frame.camera = fitted
        frame.applyAnimationFrame(fitted)
        #expect(frame.camera == fitted)
    }

    @Test func visibleRowsAreBoundedForInvalidScalesAndDistantColumns() {
        var layout = DiagramLayout(size: CGSize(width: 880, height: 480), metrics: symmetricMap(rows: 4), camera: .actualSize)
        for scale: CGFloat in [-0.25, 0, .nan, .infinity] {
            layout.camera.zoom = scale
            #expect(layout.visible(count: 3, rows: 4).isEmpty)
        }
        layout.camera = .actualSize
        layout.camera.pan.height = .greatestFiniteMagnitude
        #expect(layout.visible(count: 3, rows: 4) == 0 ..< 0)
        layout.camera.pan.height = -.greatestFiniteMagnitude
        #expect(layout.visible(count: 3, rows: 4) == 3 ..< 3)
    }

    @Test func draggingRespectsZoomAndKeepsTheGridFixed() {
        let size = CGSize(width: 920, height: 600)
        var layout = DiagramLayout(size: size, metrics: symmetricMap(rows: 3), camera: DiagramCamera(zoom: 2))
        let origin = layout.gridOrigin
        let start = layout.position(.branch(input: true, index: 1))
        layout.move(.branch(input: true, index: 1), by: CGSize(width: 32, height: -64))
        #expect(layout.position(.branch(input: true, index: 1)) == CGPoint(x: start.x + 32, y: start.y - 64))
        #expect(layout.center == origin)
        layout.move(.center, by: CGSize(width: 20, height: 60))
        #expect(layout.gridOrigin == origin)
        #expect(layout.center == CGPoint(x: origin.x + 20, y: origin.y + 60))
        layout.camera.scale(to: 1, around: .zero, minimum: layout.minimum)
        #expect(layout.center == CGPoint(x: origin.x + 10, y: origin.y + 30))
        #expect(layout.gridSpacing == 20)
        layout.move(nil, by: CGSize(width: -10, height: -30))
        #expect(layout.center == origin)
        #expect(layout.gridOrigin != origin)
        for zoom: CGFloat in [0.5, 0.875, 1, 1.5, 2, 3] {
            layout.camera.scale(to: zoom, around: .zero, minimum: 0.5)
            #expect(layout.gridSpacing == 20 * zoom)
        }
    }

    @Test func connectorEndpointsFollowReversedAndVerticalCards() {
        let center = CGRect(x: 300, y: 269, width: 200, height: 62)
        let branch = CGRect(x: 600, y: 179, width: 120, height: 62)
        let top = CGRect(x: 340, y: 69, width: 120, height: 62)
        let route = DiagramRoute(branch: branch, center: center, input: true, scale: 1)
        #expect(!route.vertical)
        #expect(route.source == CGPoint(x: 600, y: 210))
        #expect(route.point(route.end.x, route.end.y) == CGPoint(x: 505, y: 300))
        let above = DiagramRoute(branch: top, center: center, input: false, scale: 1)
        #expect(above.vertical)
        #expect(above.source == CGPoint(x: 400, y: 269))
        #expect(above.point(above.end.x, above.end.y) == CGPoint(x: 400, y: 136))
        let incoming = DiagramRoute(branch: top, center: center, input: true, scale: 1)
        #expect(incoming.source == CGPoint(x: 400, y: 131))
        #expect(incoming.point(incoming.end.x, incoming.end.y) == CGPoint(x: 400, y: 264))
    }

    @Test(arguments: [DiagramCamera.zoomStep, DiagramCamera.actualSize.zoom, DiagramCamera.maximumZoom])
    func glassAndOutlineMoveTogetherAcrossTheCard(scale: CGFloat) {
        var layout = DiagramLayout(size: CGSize(width: 1080, height: 660), metrics: symmetricMap(rows: 1), camera: DiagramCamera(zoom: scale))
        let frame = layout.frame(.center)
        let size = frame.size
        let local = CGRect(origin: .zero, size: size)
        let rest = layout.edge(.center, in: frame)
        layout.tilted = .center
        layout.tilt = .at(CGPoint(x: local.midX, y: local.midY), in: size)
        #expect(layout.tilt.direction == .zero)
        #expect(layout.edge(.center, in: frame).boundingRect.width > frame.width)

        for side: CGFloat in [-1, 1] {
            let cursor = CGPoint(x: local.midX * (1 + side), y: local.midY * (1 - side))
            layout.tilt = .at(cursor, in: size)
            let edge = layout.edge(.center, in: frame)
            let glass = layout.glassFace(.center, in: local).offsetBy(dx: frame.minX, dy: frame.minY)
            let rim = edge.strokedPath(StrokeStyle(lineWidth: DiagramStroke.weight(at: scale)))
            #expect(glass.contains(layout.center))
            #expect(glass.intersection(rim).cgPath.isEmpty)
            #expect((edge.boundingRect.midX - frame.midX) * side > 0)
            #expect((edge.boundingRect.midY - frame.midY) * side < 0)
            #expect(layout.edge(.branch(input: true, index: 0), in: frame) == rest)
        }
        layout.tilt = DiagramTilt()
        #expect(layout.edge(.center, in: frame) == rest)
    }

    @Test func hoverKeepsSourceRingsAndArrowGapsOnProjectedEdges() {
        let worker = Resource(id: .init(type: "worker", raw: "edge"), name: "edge", zone: nil, tags: nil)
        var map = ResourceMap(worker, rows: [])
        map.inputs = [MapEndpoint("example.test", "Domain", "globe"), MapEndpoint("api.example.test", "Domain", "globe")]
        var layout = DiagramLayout(size: CGSize(width: 1080, height: 660), metrics: DiagramMetrics(map), camera: .actualSize)
        let inputs = DiagramColumn(input: true, layout: layout)
        let branch = DiagramNode.branch(input: true, index: 0)
        let spine = inputs.route(1, in: layout).spine
        layout.tilt = .at(.zero, in: layout.frame(branch).size)
        layout.tilted = branch
        let incoming = inputs.route(0, in: layout)
        let frame = layout.frame(branch)
        let anchor = CGPoint(x: frame.maxX, y: frame.midY)
        #expect(incoming.source == anchor.applying(layout.tilt.projection(in: frame)))
        #expect(incoming.spine == spine)
        #expect(layout.cardMask(columns: [inputs]).contains(incoming.source))

        layout.move(branch, by: CGSize(width: layout.center.x - frame.midX, height: -200))
        layout.tilted = .center
        let above = inputs.route(0, in: layout)
        let target = layout.frame(.center)
        let top = CGPoint(x: target.midX, y: target.minY).applying(layout.tilt.projection(in: target))
        let tip = above.point(above.end.x, above.end.y)
        #expect(above.vertical)
        #expect(tip.x == top.x)
        #expect(abs(top.y - tip.y - 5 * layout.zoom) < 0.001)
    }

    @Test func wireMeetsTheRingWithoutEnteringTheGlass() {
        for scale: CGFloat in [0.25, 1, 1.25, 3] {
            let center = CGRect(x: 0, y: 0, width: 200 * scale, height: 62 * scale)
            let route = DiagramRoute(branch: center.offsetBy(dx: 400 * scale, dy: 0), center: center, input: false, scale: scale)
            var path = Path()
            route.append(to: &path)
            let palette = DiagramPalette(scheme: .dark)
            let normal = DiagramStroke(scale: scale, highlighted: false, palette: palette)
            let selected = DiagramStroke(scale: scale, highlighted: true, palette: palette)
            let join = path.boundingRect.minX - route.source.x
            #expect(join > route.portRadius - selected.weight)
            #expect(join < route.portRadius)
            #expect(normal.weight == max(0.8, 2.2 * scale))
            #expect(normal.weight == selected.weight)
            #expect(selected.color == Color.accentColor)
            let light = DiagramPalette(scheme: .light)
            #expect(DiagramStroke(scale: scale, highlighted: true, palette: light).color == light.selection)
            #expect(route.portRadius > normal.weight)
        }
    }

    @Test func dimmedRingAndWireHaveUniformOpacity() async throws {
        let row = TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Test"))
        let map = await ResourceMap.tunnel(row, api: nil, fixture: true)
        let size = CGSize(width: 1080, height: 660)
        // Bring the second source ring into view at high zoom.
        let camera = DiagramCamera(zoom: 3, pan: CGSize(width: 348, height: 129))
        let layout = DiagramLayout(size: size, metrics: DiagramMetrics(map), camera: camera)
        let columns = [true, false].map { DiagramColumn(input: $0, layout: layout) }
        let wires = DiagramWires(layout: layout, columns: columns, active: map.inputs[0])
        let port = try #require(wires.ports.first { $0.id == .input(1) })
        let weight = DiagramStroke.weight(at: layout.zoom)
        let ring = port.bounds.insetBy(dx: weight / 2, dy: weight / 2)
        #expect(port.glassDiameter(weight: weight, displayScale: 2) < ring.width - weight)

        let renderer = ImageRenderer(content: wires.frame(width: size.width, height: size.height))
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        func alpha(_ x: CGFloat) throws -> CGFloat {
            try #require(bitmap.colorAt(x: Int(x), y: Int(port.point.y))).alphaComponent
        }
        let wire = try alpha(port.bounds.maxX + weight)
        #expect(wire > 0 && wire < 1)
        #expect(try alpha(port.bounds.maxX - 1) == wire)
        #expect(try alpha(ring.minX) == wire)
        #expect(try alpha(port.point.x) == 0)
    }

    @Test(arguments: [0.25, 1.25, 3] as [CGFloat])
    func glassSamplesTheCanvasInsideTheRim(scale: CGFloat) throws {
        let worker = Resource(id: .init(type: "worker", raw: "edge"), name: "edge", zone: nil, tags: nil)
        var map = ResourceMap(worker, rows: [])
        map.inputs = [MapEndpoint("api.example.test", "Domain", "globe")]
        let layout = DiagramLayout(size: CGSize(width: 1080, height: 660), metrics: DiagramMetrics(map), camera: DiagramCamera(zoom: scale))
        let columns = [DiagramColumn(input: true, layout: layout)]
        let wires = DiagramWires(layout: layout, columns: columns, active: nil)
        let grid = wires.gridExclusions
        let top = layout.frame(.center).minY
        let half = DiagramStroke.weight(at: scale) / 2
        #expect(wires.cardBounds.contains(layout.center))
        #expect(!grid.contains(layout.center))
        #expect(grid.contains(CGPoint(x: layout.center.x, y: top + (half + layout.glassInset) / 2)))
        #expect(!grid.contains(CGPoint(x: layout.center.x, y: top - half - 0.1)))
        let port = try #require(wires.ports.first)
        #expect(grid.contains(port.point))
    }

    @Test func idleCardsHaveNeutralBordersAndNoOrangeReflection() async {
        let row = TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Test"))
        let map = await ResourceMap.tunnel(row, api: nil, fixture: true)
        let layout = DiagramLayout(size: CGSize(width: 1080, height: 660), metrics: DiagramMetrics(map), camera: DiagramCamera(zoom: 1.25))
        let columns = [true, false].map { DiagramColumn(input: $0, layout: layout) }
        let ports = DiagramPort.sources(columns, layout: layout, active: nil)
        let neutral = layout.outline(columns: columns, ports: ports, active: nil, border: .neutral)
        #expect(layout.outline(columns: columns, ports: ports, active: nil).isEmpty)
        #expect(layout.outline(columns: columns, ports: ports, active: nil, border: .reflection).isEmpty)
        #expect(neutral.contains(CGPoint(x: layout.center.x, y: layout.center.y - 31 * layout.zoom)))
        for column in columns {
            for index in column.indices {
                let point = layout.position(.branch(input: column.input, index: index))
                #expect(neutral.contains(CGPoint(x: point.x, y: point.y - 31 * layout.zoom)))
            }
        }
        for port in ports { #expect(!neutral.contains(port.point)) }
    }

    @Test(arguments: [1, 2] as [CGFloat])
    func glassAndRingStayConcentricAtFractionalPositions(displayScale: CGFloat) async throws {
        let row = TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Test"))
        let map = await ResourceMap.tunnel(row, api: nil, fixture: true)
        for zoom: CGFloat in [1, 1.25, 2.35, 3, DiagramCamera.maximumZoom] {
            let camera = DiagramCamera(zoom: zoom, pan: CGSize(width: 0.41, height: 0.73))
            let layout = DiagramLayout(size: CGSize(width: 961, height: 660), metrics: DiagramMetrics(map), camera: camera)
            let columns = [true, false].map { DiagramColumn(input: $0, layout: layout) }
            let ports = DiagramPort.sources(columns, layout: layout, active: nil, displayScale: displayScale)
            let port = try #require(ports.first { $0.id == .center(.maxXEdge) })
            let weight = DiagramStroke.weight(at: zoom)
            let radius = port.glassDiameter(weight: weight, displayScale: displayScale) / 2
            #expect(radius > 0 && radius < port.diameter / 2 - weight)
            for value in [port.point.x, port.point.y, radius] {
                #expect((value * displayScale).rounded() == value * displayScale)
            }
            let ring = port.ring(weight: weight)
            for degree in stride(from: 0, to: 360, by: 15) {
                let angle = CGFloat(degree) * .pi / 180
                func inside(_ distance: CGFloat) -> Bool {
                    let point = CGPoint(x: port.point.x + cos(angle) * distance, y: port.point.y + sin(angle) * distance)
                    return ring.contains(point, eoFill: true)
                }
                #expect(!inside(radius))
                #expect(inside((port.diameter - weight) / 2))
                #expect(!inside(port.diameter / 2 + 0.1))
            }
        }
    }

    @Test func glassPortsStraddleCardEdgesAndShareOneOriginPerSide() async throws {
        let map = await ResourceMap.tunnel(TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Test")), api: nil, fixture: true)
        var layout = DiagramLayout(size: CGSize(width: 920, height: 650), metrics: DiagramMetrics(map), camera: DiagramCamera(zoom: 1.25))
        func ports() -> [DiagramPort] {
            let columns = [true, false].map { DiagramColumn(input: $0, layout: layout) }
            return DiagramPort.sources(columns, layout: layout, active: map.outputs[1])
        }
        let initial = ports()
        #expect(initial.count == map.inputs.count + 1)
        let shared = try #require(initial.first { $0.id == .center(.maxXEdge) })
        #expect(shared.highlighted)
        #expect(abs(shared.point.x - layout.frame(.center).maxX) <= 0.25)
        let input = try #require(initial.first { $0.id == .input(1) })
        #expect(input.highlighted)
        #expect(abs(input.point.x - layout.frame(.branch(input: true, index: 1)).maxX) <= 0.25)
        let output = DiagramNode.branch(input: false, index: 1)
        layout.move(output, by: CGSize(width: layout.center.x - layout.position(output).x, height: -200))
        let moved = ports()
        #expect(moved.count == map.inputs.count + 2)
        let top = try #require(moved.first { $0.id == .center(.minYEdge) })
        #expect(top.highlighted)
        #expect(top.point.x == layout.center.x)
        #expect(abs(top.point.y - layout.frame(.center).minY) <= 0.25)
    }

    @Test(arguments: [0.25, 1.25, 2.35, 3] as [CGFloat])
    func selectedOutlineStopsAtHorizontalAndVerticalRings(scale: CGFloat) async throws {
        let row = TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Test"))
        let map = await ResourceMap.tunnel(row, api: nil, fixture: true)
        var layout = DiagramLayout(size: CGSize(width: 920, height: 650), metrics: DiagramMetrics(map), camera: DiagramCamera(zoom: scale))
        let active = map.inputs[0]
        let output = DiagramNode.branch(input: false, index: 0)
        layout.move(output, by: CGSize(width: layout.center.x - layout.position(output).x, height: 0))
        let columns = [true, false].map { DiagramColumn(input: $0, layout: layout) }
        let ports = DiagramPort.sources(columns, layout: layout, active: active)
        let outline = layout.outline(columns: columns, ports: ports, active: active)
        let input = try #require(ports.first { $0.id == .input(0) })
        let top = try #require(ports.first { $0.id == .center(.minYEdge) })
        let reflection = layout.outline(columns: columns, ports: ports, active: active, border: .reflection)
        for port in [input, top] {
            #expect(!outline.contains(port.point))
            #expect(!reflection.contains(port.point))
        }
        let half = DiagramStroke.weight(at: scale) / 2
        let frame = CGRect(origin: .zero, size: layout.frame(.center).size)
        let face = layout.glassFace(.center, in: frame)
        #expect(face.boundingRect.minY > half)
        #expect(face.boundingRect.maxX < frame.maxX - half)
        for side: CGFloat in [-1, 1] {
            let x = columns[0].route(0, in: layout).source.x + side * half
            let y = columns[1].route(0, in: layout).source.y + side * half
            #expect(outline.contains(CGPoint(x: x - side * 0.1, y: input.bounds.maxY + 1)))
            #expect(!outline.contains(CGPoint(x: x + side * 0.1, y: input.bounds.maxY + 1)))
            #expect(outline.contains(CGPoint(x: top.bounds.maxX + 1, y: y - side * 0.1)))
            #expect(!outline.contains(CGPoint(x: top.bounds.maxX + 1, y: y + side * 0.1)))
        }
    }

    @Test func fitIncludesCardsMovedOutsideTheViewport() async {
        let map = await ResourceMap.tunnel(TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Test")), api: nil, fixture: true)
        var layout = DiagramLayout(size: CGSize(width: 920, height: 600), metrics: DiagramMetrics(map), camera: nil)
        layout.move(.branch(input: false, index: 1), by: CGSize(width: 1800, height: -930))
        layout.move(.center, by: CGSize(width: -830, height: 1400))
        let columns = [true, false].map { DiagramColumn(input: $0, layout: layout) }
        layout.camera = layout.fitted()
        #expect(layout.viewport.width > layout.center.x && layout.center.x > 0)
        #expect(layout.viewport.height - 60 > layout.center.y && layout.center.y > 0)
        for column in columns {
            for i in column.items.indices {
                let frame = layout.frame(.branch(input: column.input, index: i))
                #expect(frame.minX >= 0 && frame.maxX <= layout.viewport.width)
                #expect(frame.minY >= 0 && frame.maxY <= layout.viewport.height - 60)
            }
        }
    }

    @Test func zoomButtonsUseAdjacentQuarterStepsFromAnyScale() {
        let minimum = DiagramCamera.zoomStep
        var camera = DiagramCamera.actualSize
        for stop in 5 ... 12 {
            camera = camera.snapped(.higher, around: .zero, minimum: minimum)
            #expect(camera.displayedZoom == CGFloat(stop) / 4)
        }
        #expect(camera.snapped(.higher, around: .zero, minimum: minimum) == camera)
        for stop in (1 ... 11).reversed() {
            camera = camera.snapped(.lower, around: .zero, minimum: minimum)
            #expect(camera.displayedZoom == CGFloat(stop) / 4)
        }
        #expect(camera.snapped(.lower, around: .zero, minimum: minimum) == camera)
        let fitted = DiagramCamera(zoom: 0.93 * DiagramCamera.actualSize.zoom)
        #expect(fitted.snapped(.lower, around: .zero, minimum: minimum).displayedZoom == 0.75)
        #expect(fitted.snapped(.higher, around: .zero, minimum: minimum).displayedZoom == 1)
    }

    @Test func continuousZoomSettlesAtTheNearestQuarterAroundThePointer() {
        let minimum = DiagramCamera.zoomStep
        let anchor = CGPoint(x: 150, y: -90)
        var camera = DiagramCamera(zoom: 1.25, pan: CGSize(width: 40, height: -25))
        for percent in [138, 152, 167, 174] {
            camera.scale(to: CGFloat(percent) / 100 * DiagramCamera.actualSize.zoom, around: anchor, minimum: minimum)
            #expect(abs(camera.displayedZoom * 100 - CGFloat(percent)) < 0.001)
        }
        let settled = camera.snapped(.nearest, around: anchor, minimum: minimum)
        #expect(settled.displayedZoom == 1.75)
        #expect(abs((anchor.x - settled.pan.width) / settled.zoom - 88) < 0.001)
        #expect(abs((anchor.y - settled.pan.height) / settled.zoom + 52) < 0.001)
        let overview = DiagramCamera(zoom: 0.12)
        #expect(overview.snapped(.nearest, around: .zero, minimum: 0.1).zoom == 0.1)
        #expect(overview.snapped(.higher, around: .zero, minimum: 0.1).displayedZoom == 0.25)
    }

    @Test func zoomKeepsThePointerOverTheSamePointAfterPanning() {
        var camera = DiagramCamera(zoom: 1)
        camera.move(by: CGSize(width: 30, height: -12))
        let anchor = CGPoint(x: -90, y: 100)
        camera.scale(to: 2, around: anchor, minimum: 0.5)
        #expect(camera.pan == CGSize(width: 150, height: -124))
        camera.scale(to: 10, around: anchor, minimum: 0.5)
        #expect(camera.zoom == 3.75)
        #expect(camera.displayedZoom == 3)
        camera.scale(to: 0, around: anchor, minimum: 0.5)
        #expect(camera.zoom == 0.5)
        #expect(camera.pan == CGSize(width: -30, height: 44))
    }

    @Test func elasticZoomResistsBothLimitsAndReturnsToTheSameAnchor() {
        let anchor = CGPoint(x: 150, y: -90)
        let start = DiagramCamera(zoom: 1.25, pan: CGSize(width: 40, height: -25))
        func scaled(_ target: CGFloat, elastic: Bool = true) -> DiagramCamera {
            var result = start
            result.scale(to: target, around: anchor, minimum: 0.5, elastic: elastic)
            return result
        }
        #expect(scaled(2) == scaled(2, elastic: false))
        #expect(scaled(4).zoom > 3.75 && scaled(4).zoom < scaled(5).zoom)
        #expect(scaled(0.45).zoom < 0.5 && scaled(0.45).zoom > scaled(0.2).zoom)
        #expect(scaled(100).zoom < 3.75 * 1.14)
        #expect(scaled(0).zoom > 0.5 * 0.86)
        for target: CGFloat in [0.1, 8] {
            var preview = scaled(target)
            let settled = scaled(target, elastic: false)
            #expect(abs((anchor.x - preview.pan.width) / preview.zoom - 88) < 0.001)
            #expect(abs((anchor.y - preview.pan.height) / preview.zoom + 52) < 0.001)
            preview.scale(to: preview.zoom, around: anchor, minimum: 0.5)
            #expect(preview.zoom == settled.zoom)
            #expect(abs(preview.pan.width - settled.pan.width) < 0.001)
            #expect(abs(preview.pan.height - settled.pan.height) < 0.001)
        }
    }

    @Test func tunnelBranchesAlignAndHighlightOnlyTheirMatchingOrigin() async {
        let row = TunnelRow(id: "sample", named: NamedTunnel(id: "sample", name: "Development"))
        let map = await ResourceMap.tunnel(row, api: nil, fixture: true)
        let layout = DiagramLayout(size: CGSize(width: 800, height: 530), metrics: DiagramMetrics(map), camera: nil)
        let left = DiagramColumn(input: true, layout: layout)
        let right = DiagramColumn(input: false, layout: layout)
        #expect(left.visible.count == 4)
        #expect(right.visible.count == 3)
        for i in right.visible {
            #expect(layout.position(.branch(input: true, index: i)).y == layout.position(.branch(input: false, index: i)).y)
            #expect(right.items[i].linked(to: left.items[i]))
            #expect(!right.items[i].linked(to: left.items.last))
            #expect(!right.items[i].linked(to: nil))
        }
    }
}
