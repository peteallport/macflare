//
//  DiagramWires.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

struct DiagramColumn {
    let items: [MapEndpoint]
    let rows: Int
    let input: Bool
    let visible: Range<Int>
    let moved: [Int]

    var indices: [Int] { Array(visible) + moved.filter { !visible.contains($0) } }

    // Keep the shared spine continuous between distant rows while panning.
    var wireIndices: [Int] {
        var result = indices
        if visible.lowerBound > 0, let first = items.indices.first(where: { !moved.contains($0) }), !visible.contains(first) {
            result.append(first)
        }
        if visible.upperBound < items.count, let last = items.indices.last(where: { !moved.contains($0) }), !visible.contains(last) {
            result.append(last)
        }
        return result
    }

    func route(_ index: Int, in layout: DiagramLayout) -> DiagramRoute {
        let point = layout.position(index, rows: rows, input: input)
        return DiagramRoute(branch: point, center: layout.center, input: input, card: layout.card, scale: layout.zoom,
                            branchTilt: layout.tilt(for: .branch(input: input, index: index)), centerTilt: layout.tilt(for: .center))
    }

    init(_ map: ResourceMap, input: Bool, layout: DiagramLayout) {
        self.input = input
        items = input ? map.inputs : map.outputs
        // Tunnel ingress rules appear in order before any private routes.
        let paired = !input && map.outputs.first?.pair != nil && map.inputs.first?.pair == map.outputs.first?.pair
        rows = paired ? map.inputs.count : items.count
        let count = items.count
        visible = layout.visible(count: count, rows: rows)
        moved = layout.offsets.keys.compactMap { node in
            guard case let .branch(side, index) = node, side == input, index < count else { return nil }
            return index
        }.sorted()
    }
}

extension MapEndpoint {
    func linked(to active: MapEndpoint?) -> Bool {
        self == active || (pair != nil && pair == active?.pair)
    }
}

/// Clear glass picks up the canvas underneath. Keep labels above symbols and outlines in both appearances.
struct DiagramPalette {
    let scheme: ColorScheme
    var detail: Color { .primary.opacity(scheme == .light ? 0.74 : 0.68) }
    var icon: Color { .primary.opacity(scheme == .light ? 0.68 : 0.6) }

    var selection: Color {
        guard scheme == .light else { return .accentColor }
        if #available(macOS 15, *) { return .accentColor.mix(with: .black, by: 0.15) }
        return Color(red: 0.8, green: 0.4, blue: 0.08)
    }

    var neutral: Color {
        let gray = Color(nsColor: .systemGray)
        if #available(macOS 15, *), scheme == .light { return gray.mix(with: .black, by: 0.1) }
        return gray
    }

    var cardBorder: Color {
        if #available(macOS 15, *) {
            return neutral.mix(with: Color(nsColor: .windowBackgroundColor), by: scheme == .light ? 0.34 : 0.52)
        }
        return neutral
    }
}

/// Cards, wires, and source rings share one stroke at every zoom.
struct DiagramStroke {
    static let transition = Animation.easeInOut(duration: 0.13)
    let color: Color
    let weight: CGFloat

    init(scale: CGFloat, highlighted: Bool, palette: DiagramPalette) {
        color = highlighted ? palette.selection : palette.neutral
        weight = Self.weight(at: scale)
    }

    static func weight(at scale: CGFloat) -> CGFloat { max(0.8, 2.2 * scale) }
    static func portRadius(at scale: CGFloat) -> CGFloat { 5.5 * scale }
}

/// Fade live paths. A removal transition alone would leave a snapshot of the tilted
/// outline and its connectors behind while the card springs back.
struct DiagramHighlight<Layer: View>: View {
    let active: MapEndpoint?
    let layer: (MapEndpoint) -> Layer
    @State private var visible: [MapEndpoint] = []
    @State private var target: MapEndpoint?

    var body: some View {
        ZStack {
            ForEach(visible, id: \.self) { item in
                layer(item).opacity(item == target ? 1 : 0).transition(.opacity)
            }
        }
        .animation(DiagramStroke.transition, value: target)
        .onChange(of: active, initial: true) { _, next in
            let previous = target
            withAnimation(DiagramStroke.transition) {
                if let next, !visible.contains(next) { visible.append(next) }
                target = next
            } completion: {
                if let previous, previous != target { visible.removeAll { $0 == previous } }
            }
        }
    }
}

struct DiagramGrid: View {
    let layout: DiagramLayout
    let exclusions: Path

    var body: some View {
        Canvas { context, size in
            let spacing = layout.gridSpacing
            // Dots stay fixed in map coordinates. Fade them out once they are too dense to resolve.
            if spacing > 5 {
                let origin = layout.gridOrigin
                let radius = min(1.5, 0.8 * layout.zoom)
                var dots = Path()
                for x in stride(from: origin.x.truncatingRemainder(dividingBy: spacing), to: size.width, by: spacing) {
                    for y in stride(from: origin.y.truncatingRemainder(dividingBy: spacing), to: size.height, by: spacing) {
                        dots.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                    }
                }
                context.clip(to: exclusions, options: .inverse)
                context.fill(dots, with: .color(.primary.opacity(min(0.2, (spacing - 5) / 50))))
            }
        }
    }
}

struct DiagramWires: View {
    @Environment(\.colorScheme) private var colorScheme
    let layout: DiagramLayout
    let columns: [DiagramColumn]
    let active: MapEndpoint?
    let ports: [DiagramPort]
    let portBounds: Path
    let cardBounds: Path
    let stack: DiagramStack?

    var gridExclusions: Path {
        // Leave real canvas detail under the glass, but keep dots out of the rim and ports.
        var path = layout.rimMask(around: cardBounds)
        path.addPath(portBounds)
        return path
    }

    init(layout: DiagramLayout, columns: [DiagramColumn], active: MapEndpoint?, displayScale: CGFloat = 2,
         stack: DiagramStack? = nil) {
        self.stack = stack
        self.layout = layout
        self.columns = columns
        self.active = active
        cardBounds = layout.overview ? Path() : layout.cardMask(columns: columns)
        let sources = layout.overview ? [] : DiagramPort.sources(columns, layout: layout, active: active, displayScale: displayScale)
        ports = sources.compactMap { source in
            guard let cover = stack?.covers[source.owner], cover.boundingRect.intersects(source.bounds) else { return source }
            guard !cover.contains(source.point) else { return nil }
            var port = source
            port.cover = cover
            return port.opening().isEmpty ? nil : port
        }
        var bounds = Path()
        for port in ports { bounds.addPath(port.opening()) }
        portBounds = bounds
    }

    var body: some View {
        ZStack {
            // Fade the complete layer once, including shared stems and ring joins.
            layer(linkedTo: nil)
                .compositingGroup()
                .opacity(active == nil ? 1 : (colorScheme == .light ? 0.62 : 0.4))
                .animation(DiagramStroke.transition, value: active)
            DiagramHighlight(active: active) { item in
                layer(linkedTo: item)
            }
        }
    }

    private func layer(linkedTo item: MapEndpoint?) -> some View {
        Canvas { context, _ in
            let highlight = item != nil
            var connected = Set<DiagramPort.ID>()
            let palette = DiagramPalette(scheme: colorScheme)
            let stroke = DiagramStroke(scale: layout.zoom, highlighted: highlight, palette: palette)
            var lines = context
            if layout.overview {
                if !highlight { drawThumbnail(at: layout.center, color: palette.selection, in: &lines) }
            } else {
                // Clip only the lines. Clipping a circle to its own edge flattens its rim.
                lines.clip(to: cardBounds, options: .inverse)
            }
            let style = StrokeStyle(lineWidth: stroke.weight, lineCap: .butt, lineJoin: .round)
            var path = Path()
            for column in columns {
                for index in column.wireIndices where !highlight || column.items[index].linked(to: item) {
                    if layout.overview {
                        let point = layout.position(index, rows: column.rows, input: column.input)
                        drawThumbnail(at: point, color: highlight ? palette.selection : .secondary, in: &lines)
                    }
                    let route = column.route(index, in: layout)
                    if highlight, route.hasRoom {
                        connected.insert(column.input ? .input(index) : .center(route.sourceEdge))
                    }
                    let owner: DiagramNode = column.input ? .branch(input: true, index: index) : .center
                    // A stem starting over a lower card must reach the edge of that card.
                    if let lower = stack?.behind[owner], lower.values.contains(where: { $0.contains(route.source) }) {
                        let underneath = Set(lower.compactMap { $0.value.contains(route.source) ? $0.key : nil })
                        var foreground = context
                        foreground.clip(to: layout.cardMask(columns: columns, excluding: underneath), options: .inverse)
                        var connection = Path()
                        route.append(to: &connection)
                        foreground.stroke(connection, with: .color(stroke.color), style: style)
                    } else {
                        route.append(to: &path)
                    }
                }
            }
            lines.stroke(path, with: .color(stroke.color), style: style)
            for port in ports where !highlight || connected.contains(port.id) {
                var ring = context
                if let cover = port.cover { ring.clip(to: cover, options: .inverse) }
                ring.fill(port.ring(weight: stroke.weight), with: .color(stroke.color), style: FillStyle(eoFill: true))
            }
        }
        .allowsHitTesting(false)
    }

    // At a full-map scale, thousands of individual glass controls can be smaller than a pixel.
    private func drawThumbnail(at point: CGPoint, color: Color, in context: inout GraphicsContext) {
        let rect = layout.cardRect(at: point)
        context.fill(Path(roundedRect: rect, cornerRadius: rect.height / 5), with: .color(color))
    }
}

struct DiagramPort: Identifiable {
    enum ID: Hashable {
        case input(Int)
        case center(CGRectEdge)
    }

    let id: ID
    let point: CGPoint
    let diameter: CGFloat
    var highlighted: Bool
    var cover: Path?

    var owner: DiagramNode {
        switch id {
        case let .input(index): .branch(input: true, index: index)
        case .center: .center
        }
    }

    func opening(inset: CGFloat = 0) -> Path {
        let disk = Path(ellipseIn: bounds.insetBy(dx: inset, dy: inset))
        return cover.map { disk.subtracting($0) } ?? disk
    }

    var bounds: CGRect {
        CGRect(x: point.x - diameter / 2, y: point.y - diameter / 2, width: diameter, height: diameter)
    }

    func ringBounds(weight: CGFloat) -> CGRect {
        bounds.insetBy(dx: weight / 2, dy: weight / 2)
    }

    func ring(weight: CGFloat) -> Path {
        Path { path in
            path.addEllipse(in: bounds)
            path.addEllipse(in: bounds.insetBy(dx: weight, dy: weight))
        }
    }

    /// Leave room for the native glass rim and round inward on both sides.
    func glassDiameter(weight: CGFloat, displayScale: CGFloat) -> CGFloat {
        let radius = diameter / 2 - weight
        let inset = min(1.25, radius * 0.18)
        return 2 * max(0, floor((radius - inset) * displayScale)) / displayScale
    }

    static func sources(_ columns: [DiagramColumn], layout: DiagramLayout, active: MapEndpoint?, displayScale: CGFloat = 2) -> [Self] {
        // Preserve layer order while panning. Only the center can feed multiple routes.
        var ports = [Self]()
        var shared = [ID: Int]()
        for column in columns {
            for index in column.wireIndices {
                let route = column.route(index, in: layout)
                guard route.hasRoom else { continue }
                let id: ID = column.input ? .input(index) : .center(route.sourceEdge)
                let linked = column.items[index].linked(to: active)
                if let existing = shared[id] {
                    if linked { ports[existing].highlighted = true }
                    continue
                }
                if !column.input { shared[id] = ports.count }
                let point = CGPoint(x: (route.source.x * displayScale).rounded() / displayScale,
                                    y: (route.source.y * displayScale).rounded() / displayScale)
                ports.append(Self(id: id, point: point, diameter: 2 * route.portRadius, highlighted: linked))
            }
        }
        return ports
    }
}

/// Work in a local coordinate system along the flow, including reversed and vertical connections.
struct DiagramRoute {
    let vertical: Bool
    let direction: CGFloat
    let start: CGPoint
    let end: CGPoint
    let scale: CGFloat
    let spine: CGFloat

    init(branch: CGPoint, center: CGPoint, input: Bool, card: CGFloat, scale: CGFloat,
         branchTilt: DiagramTilt = DiagramTilt(), centerTilt: DiagramTilt = DiagramTilt()) {
        let source = input ? branch : center
        let target = input ? center : branch
        let vertical = abs(source.x - target.x) < (card + 28) * scale && abs(source.y - target.y) > 80 * scale
        let distance = vertical ? target.y - source.y : target.x - source.x
        let sign: CGFloat = distance < 0 ? -1 : 1
        let size = CGSize(width: card * scale, height: DiagramLayout.cardHeight * scale)
        func attachment(_ point: CGPoint, side: CGFloat, tilt: DiagramTilt) -> CGPoint {
            let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
            let anchor = vertical ? CGPoint(x: point.x, y: point.y + side * size.height / 2)
                : CGPoint(x: point.x + side * size.width / 2, y: point.y)
            return anchor.applying(tilt.projection(in: rect))
        }
        let from = attachment(source, side: sign, tilt: input ? branchTilt : centerTilt)
        let to = attachment(target, side: -sign, tilt: input ? centerTilt : branchTilt)
        let gap = 5 * scale
        self.vertical = vertical
        self.direction = sign
        self.scale = scale
        start = CGPoint(x: (vertical ? from.y : from.x) * sign, y: vertical ? from.x : from.y)
        end = CGPoint(x: (vertical ? to.y : to.x) * sign - gap, y: vertical ? to.x : to.y)
        // Keep shared elbows together even when just one branch tilts.
        let sum = vertical ? source.y + target.y : source.x + target.x
        spine = (sum * sign + DiagramStroke.portRadius(at: scale) - gap) / 2
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        vertical ? CGPoint(x: y, y: x * direction) : CGPoint(x: x * direction, y: y)
    }

    var sourceEdge: CGRectEdge {
        if vertical { return direction < 0 ? .minYEdge : .maxYEdge }
        return direction < 0 ? .minXEdge : .maxXEdge
    }

    var source: CGPoint { point(start.x, start.y) }
    var portRadius: CGFloat { DiagramStroke.portRadius(at: scale) }
    var hasRoom: Bool { end.x > start.x + portRadius }

    func append(to line: inout Path) {
        guard hasRoom else { return }
        let stem = start.x + portRadius
        let length = end.x - stem
        let radius = min(8 * scale, length / 3, abs(end.y - start.y) / 2)
        let mid = max(stem + radius, min(spine, end.x - radius))
        let turn = end.y >= start.y ? radius : -radius
        // Meet the ring within its stroke so antialiasing cannot open a seam.
        let overlap = min(portRadius, DiagramStroke.weight(at: scale) / 2)
        line.move(to: point(stem - overlap, start.y))
        if radius > 0 {
            line.addLine(to: point(mid - radius, start.y))
            line.addQuadCurve(to: point(mid, start.y + turn), control: point(mid, start.y))
            line.addLine(to: point(mid, end.y - turn))
            line.addQuadCurve(to: point(mid + radius, end.y), control: point(mid, end.y))
        }
        let head = min(5 * scale, length / 3)
        line.addLine(to: point(end.x, end.y))
        line.move(to: point(end.x - head, end.y - head * 0.85))
        line.addLine(to: point(end.x, end.y))
        line.addLine(to: point(end.x - head, end.y + head * 0.85))
    }
}
