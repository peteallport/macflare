//
//  DiagramLayout.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// The origin is the midpoint of the resting diagram. Pan is in screen points.
struct DiagramCamera: Equatable {
    /// The full-size map uses 1.25 screen points per layout point.
    static let actualSize = DiagramCamera(zoom: 1.25)
    static let maximumZoom = actualSize.zoom * 3
    static let zoomStep = actualSize.zoom / 4
    static let stretch: CGFloat = 0.14

    enum Stop { case lower, nearest, higher }

    var zoom: CGFloat
    var pan: CGSize = .zero

    var displayedZoom: CGFloat { zoom / Self.actualSize.zoom }

    /// A fitted map may start between stops or need a whole-map overview below 25%.
    func snapped(_ stop: Stop, around anchor: CGPoint, minimum: CGFloat) -> Self {
        let step = Self.zoomStep
        let position = zoom / step
        let target: CGFloat
        switch stop {
        case .lower: target = (position.rounded(.up) - 1) * step
        case .higher: target = (position.rounded(.down) + 1) * step
        case .nearest:
            let nearest = position.rounded() * step
            target = abs(zoom - minimum) < abs(zoom - nearest) ? minimum : nearest
        }
        var result = self
        result.scale(to: target, around: anchor, minimum: minimum)
        return result
    }

    mutating func move(by delta: CGSize) {
        pan.width += delta.width
        pan.height += delta.height
    }

    mutating func scale(to value: CGFloat, around anchor: CGPoint, minimum: CGFloat, elastic: Bool = false) {
        var next = min(Self.maximumZoom, max(minimum, value))
        if elastic, value != next {
            // Match the gesture at the limit, then progressively resist up to 14% extra travel.
            let excess = value - next
            let range = next * Self.stretch
            let travel = range - range / (1 + abs(excess) / range)
            next += excess < 0 ? -travel : travel
        }
        let ratio = next / zoom
        pan.width = anchor.x - (anchor.x - pan.width) * ratio
        pan.height = anchor.y - (anchor.y - pan.height) * ratio
        zoom = next
    }
}

enum DiagramNode: Hashable {
    case center
    case branch(input: Bool, index: Int)
}

/// Measure at the same resolution as the labels, outside the camera and hover animations.
struct DiagramMetrics {
    static let scale = DiagramCamera.maximumZoom
    static let padding: CGFloat = 11 * scale
    static let icon: CGFloat = 27 * scale
    static let spacing: CGFloat = 8 * scale
    @MainActor static let titleFont = NSFont.systemFont(ofSize: 14 * scale, weight: .semibold)
    @MainActor static let detailFont = NSFont.systemFont(ofSize: 11 * scale)

    let map: ResourceMap
    let centerDetail: String
    let center: CGFloat
    let inputs: [CGFloat]
    let outputs: [CGFloat]
    let widestInput: CGFloat
    let widestOutput: CGFloat

    @MainActor init(_ map: ResourceMap) {
        self.map = map
        centerDetail = [map.center.detail, map.status ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        center = Self.width(map.center.title, centerDetail)
        inputs = map.inputs.map { Self.width($0.title, $0.detail) }
        outputs = map.outputs.map { Self.width($0.title, $0.detail) }
        widestInput = inputs.max() ?? 0
        widestOutput = outputs.max() ?? 0
    }

    @MainActor private static func width(_ title: String, _ detail: String) -> CGFloat {
        let name = (title as NSString).size(withAttributes: [.font: titleFont]).width
        let subtitle = (detail as NSString).size(withAttributes: [.font: detailFont]).width
        // Leave a little room for glyph overhang and pixel rounding.
        return ceil((2 * padding + icon + spacing + max(name, subtitle)) / scale) + 2
    }

    func rows(input: Bool) -> Int {
        // Keep tunnel origins aligned with their ingress rules above any private routes.
        let paired = map.outputs.first?.pair != nil && map.inputs.first?.pair == map.outputs.first?.pair
        return input || paired ? inputs.count : outputs.count
    }
}

/// Pointer travel is relative to the resting card so its own motion can't move the target.
struct DiagramTilt: Equatable {
    var lift: CGFloat = 0
    var direction: CGSize = .zero

    static func at(_ point: CGPoint, in size: CGSize) -> Self {
        guard size.width > 0, size.height > 0 else { return Self() }
        let x = min(1, max(-1, 2 * point.x / size.width - 1))
        let y = min(1, max(-1, 2 * point.y / size.height - 1))
        return Self(lift: 1, direction: CGSize(width: x, height: y))
    }

    /// Use the same projected plane for the native glass, its outline, and the wire anchors.
    func projection(in rect: CGRect) -> ProjectionTransform {
        guard lift > 0, rect.width > 0 else { return ProjectionTransform() }
        let x = direction.width
        let y = direction.height
        let scale = 1 + 0.045 * lift
        var plane = CATransform3DIdentity
        plane.m34 = -1 / (rect.width * 1.6)
        plane = CATransform3DRotate(plane, y * 0.15, 1, 0, 0)
        plane = CATransform3DRotate(plane, -x * 0.11, 0, 1, 0)
        plane = CATransform3DScale(plane, scale, scale, 1)
        let dx = x * rect.width * 0.012
        let dy = y * rect.height * 0.035
        return ProjectionTransform(CGAffineTransform(translationX: -rect.midX, y: -rect.midY))
            .concatenating(ProjectionTransform(plane))
            .concatenating(ProjectionTransform(CGAffineTransform(translationX: rect.midX + dx, y: rect.midY + dy)))
    }
}

private extension Path {
    func projected(by transform: ProjectionTransform) -> Path {
        guard !transform.isIdentity else { return self }
        var path = Path()
        forEach { element in
            switch element {
            case let .move(to): path.move(to: to.applying(transform))
            case let .line(to): path.addLine(to: to.applying(transform))
            case let .quadCurve(to, control):
                path.addQuadCurve(to: to.applying(transform), control: control.applying(transform))
            case let .curve(to, first, second):
                path.addCurve(to: to.applying(transform), control1: first.applying(transform), control2: second.applying(transform))
            case .closeSubpath: path.closeSubpath()
            }
        }
        return path
    }
}

/// Only explicit interactions change the resting stack. Hover and drag previews are temporary.
struct DiagramOrder {
    private var moves: [DiagramNode: Int] = [:]
    private var sequence = 0
    private var selectionOnTop = false
    var selected: MapEndpoint? {
        didSet { selectionOnTop = selected != nil }
    }

    mutating func didMove(_ node: DiagramNode) {
        sequence += 1
        moves[node] = sequence
        selectionOnTop = false
    }

    mutating func resetMoves() {
        moves.removeAll()
        sequence = 0
        selectionOnTop = selected != nil
    }

    func rank(_ node: DiagramNode, item: MapEndpoint, dragging: DiagramNode?, hovered: MapEndpoint?) -> Int {
        if node == dragging { return sequence + 3 }
        if item == hovered { return sequence + 2 }
        if selectionOnTop, item == selected { return sequence + 1 }
        return moves[node, default: 0]
    }
}

/// The same front-to-back order controls hit testing, glass, outlines, and ports.
struct DiagramStack {
    struct Card: Identifiable {
        let id: DiagramNode
        let item: MapEndpoint
        let frame: CGRect
        let priority: Int
    }

    let cards: [Card]
    var covers = [DiagramNode: Path]()
    var behind = [DiagramNode: [DiagramNode: CGRect]]()

    init(layout: DiagramLayout, columns: [DiagramColumn], dragging: DiagramNode?,
         hovered: MapEndpoint?, order: DiagramOrder) {
        guard !layout.overview else { cards = []; return }
        func card(_ id: DiagramNode, _ item: MapEndpoint) -> Card {
            let priority = order.rank(id, item: item, dragging: dragging, hovered: hovered)
            return Card(id: id, item: item, frame: layout.frame(id), priority: priority)
        }
        var visible = [card(.center, layout.metrics.map.center)]
        for column in columns {
            for index in column.indices {
                visible.append(card(.branch(input: column.input, index: index), column.items[index]))
            }
        }
        // Sort only the visible cards. The original indices still define the route order.
        cards = visible.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return (lhs.item.lastChanged ?? .distantPast) > (rhs.item.lastChanged ?? .distantPast)
        }
        guard !layout.offsets.isEmpty else { return }
        let half = DiagramStroke.weight(at: layout.zoom) / 2
        let radius = DiagramStroke.portRadius(at: layout.zoom)
        for (index, lower) in cards.enumerated() {
            let bounds = lower.frame.insetBy(dx: -radius, dy: -radius)
            for upper in cards.prefix(index) where upper.id == layout.tilted || upper.frame.intersects(bounds) {
                let shape = layout.edge(upper.id, in: upper.frame, inset: -half)
                guard shape.boundingRect.intersects(bounds) else { continue }
                covers[lower.id, default: Path()].addPath(shape)
                behind[upper.id, default: [:]][lower.id] = lower.frame
            }
        }
    }
}

struct DiagramLayout {
    static let cardHeight: CGFloat = 62
    static let pitch: CGFloat = 86
    private static let gap: CGFloat = 66
    let viewport: CGSize
    let headerHeight: CGFloat
    let metrics: DiagramMetrics
    private let widthLimit: CGFloat
    private let centerOffset: CGFloat
    let fit: CGFloat
    var camera: DiagramCamera
    var offsets: [DiagramNode: CGSize] = [:]
    var tilted: DiagramNode?
    var tilt = DiagramTilt()

    init(size: CGSize, metrics: DiagramMetrics, camera: DiagramCamera?, offsets: [DiagramNode: CGSize] = [:], headerHeight: CGFloat = 0) {
        self.metrics = metrics
        self.offsets = offsets
        viewport = size
        self.headerHeight = headerHeight
        // Leave clearance for the floating controls. Start with up to four readable rows.
        let available = max(1, size.height - headerHeight - 60)
        let rows = max(metrics.inputs.count, metrics.outputs.count)
        let height = max(154, CGFloat(rows) * Self.pitch + 20)
        let fitHeight = min(DiagramCamera.actualSize.zoom, available / height)
        let initialZoom = max(fitHeight, min(0.875, available / (4 * Self.pitch + 20)))

        let leftGap = metrics.inputs.isEmpty ? 0 : Self.gap
        let rightGap = metrics.outputs.isEmpty ? 0 : Self.gap
        // Fit a normal three-column diagram even with the inspector open. Shallow panes have
        // more space at their initial scale. Manual zoom never reflows the labels.
        let budget = max(860, size.width, size.width / max(initialZoom, DiagramCamera.zoomStep))
        var remaining = budget - 32 - leftGap - rightGap
        // Satisfy the shortest columns first, sharing the rest between longer labels.
        let widths = [metrics.widestInput, metrics.center, metrics.widestOutput].sorted()
        var limit = remaining
        for (index, width) in widths.enumerated() {
            limit = remaining / CGFloat(widths.count - index)
            if width >= limit { break }
            remaining -= width
        }
        widthLimit = limit
        let left = min(limit, metrics.widestInput) + leftGap
        let right = min(limit, metrics.widestOutput) + rightGap
        centerOffset = (left - right) / 2
        let width = left + min(limit, metrics.center) + right + 32
        let fitWidth = max(1, size.width) / width
        fit = min(fitWidth, fitHeight)
        self.camera = camera ?? DiagramCamera(zoom: min(initialZoom, fitWidth))
    }

    var overview: Bool { zoom < 0.25 }
    var minimum: CGFloat { min(DiagramCamera.zoomStep, fit) }
    var zoom: CGFloat { camera.zoom }
    var origin: CGPoint { CGPoint(x: viewport.width / 2, y: (viewport.height + headerHeight - 60) / 2) }
    var gridOrigin: CGPoint { CGPoint(x: origin.x + camera.pan.width, y: origin.y + camera.pan.height) }
    var center: CGPoint { position(.center) }
    var gridSpacing: CGFloat { 20 * zoom }

    var cardShape: RoundedRectangle { RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous) }

    // Keep the native glass rim just inside the line shared by the card and its port.
    var glassInset: CGFloat { DiagramStroke.weight(at: zoom) / 2 + min(0.75, 0.5 * zoom) }

    func tilt(for node: DiagramNode) -> DiagramTilt {
        node == tilted ? tilt : DiagramTilt()
    }

    func edge(_ node: DiagramNode, in rect: CGRect, inset: CGFloat = 0) -> Path {
        let path = cardShape.inset(by: inset).path(in: rect)
        return node == tilted ? path.projected(by: tilt.projection(in: rect)) : path
    }

    /// Offset after projection to keep the glass rim parallel to the stroke, even on the near corners.
    func glassFace(_ node: DiagramNode, in rect: CGRect) -> Path {
        let boundary = edge(node, in: rect)
        return boundary.subtracting(boundary.strokedPath(StrokeStyle(lineWidth: 2 * glassInset)))
    }

    /// Outer bounds include half the stroke. Keep the gap up to the glass free of sharp detail.
    func rimMask(around bounds: Path) -> Path {
        let width = DiagramStroke.weight(at: zoom) / 2 + glassInset
        let stroke = bounds.strokedPath(StrokeStyle(lineWidth: 2 * width + 1))
        return bounds.intersection(stroke)
    }

    func cardWidth(_ node: DiagramNode) -> CGFloat {
        switch node {
        case .center: min(metrics.center, widthLimit)
        case let .branch(input, index): min(input ? metrics.inputs[index] : metrics.outputs[index], widthLimit)
        }
    }

    func frame(_ node: DiagramNode) -> CGRect {
        let point = position(node)
        let size = CGSize(width: cardWidth(node) * zoom, height: Self.cardHeight * zoom)
        return CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
    }

    func cardMask(columns: [DiagramColumn], excluding: Set<DiagramNode> = []) -> Path {
        var cards = Path()
        let inset = -DiagramStroke.weight(at: zoom) / 2
        if !excluding.contains(.center) { cards.addPath(edge(.center, in: frame(.center), inset: inset)) }
        for column in columns {
            for index in column.indices where !excluding.contains(.branch(input: column.input, index: index)) {
                let id = DiagramNode.branch(input: column.input, index: index)
                cards.addPath(edge(id, in: frame(id), inset: inset))
            }
        }
        return cards
    }

    enum Border { case neutral, accent, reflection, backdrop }

    func outline(columns: [DiagramColumn], ports: [DiagramPort], active: MapEndpoint?, border: Border = .accent,
                 covers: [DiagramNode: Path] = [:]) -> Path {
        guard border == .neutral || active != nil else { return Path() }
        let reflection = border == .reflection
        var path = Path()
        let weight = DiagramStroke.weight(at: zoom)
        func addCard(_ id: DiagramNode) {
            let center = id == .center
            let rect = frame(id)
            let strip = min(center ? 1.5 : 2, weight / 2)
            let edge = edge(id, in: rect, inset: reflection ? strip / 2 : 0)
            let stroke = border == .backdrop ? edge : edge.strokedPath(StrokeStyle(lineWidth: reflection ? strip : weight))
            path.addPath(covers[id].map { stroke.subtracting($0) } ?? stroke)
        }
        addCard(.center)
        for column in columns {
            for index in column.indices where border == .neutral || column.items[index].linked(to: active) {
                addCard(.branch(input: column.input, index: index))
            }
        }
        var cutouts = Path()
        for port in ports {
            cutouts.addPath(port.opening(inset: border != .neutral && port.highlighted ? weight / 2 : 0))
        }
        return path.subtracting(cutouts)
    }

    func position(_ node: DiagramNode) -> CGPoint {
        var offset = offsets[node, default: .zero]
        offset.width += centerOffset
        if case let .branch(input, index) = node {
            // Align the edges facing the center. Moving one card never displaces its neighbors.
            let distance = Self.gap + (cardWidth(.center) + cardWidth(node)) / 2
            offset.width += input ? -distance : distance
            offset.height += (CGFloat(index) - CGFloat(metrics.rows(input: input) - 1) / 2) * Self.pitch
        }
        return CGPoint(x: gridOrigin.x + offset.width * zoom, y: gridOrigin.y + offset.height * zoom)
    }

    mutating func move(_ node: DiagramNode?, by delta: CGSize) {
        if let node {
            offsets[node, default: .zero].width += delta.width / zoom
            offsets[node, default: .zero].height += delta.height / zoom
        } else {
            camera.move(by: delta)
        }
    }

    /// Interrupted springs can overshoot even when both endpoints are valid.
    /// Keep the elastic range and allow Fit to View to include distant, moved cards.
    mutating func applyAnimationFrame(_ frame: DiagramCamera) {
        guard frame.zoom.isFinite, frame.pan.width.isFinite, frame.pan.height.isFinite else { return }
        let lower = min(minimum, zoom) * (1 - DiagramCamera.stretch)
        let upper = DiagramCamera.maximumZoom * (1 + DiagramCamera.stretch)
        camera = DiagramCamera(zoom: min(upper, max(lower, frame.zoom)), pan: frame.pan)
    }

    /// Only instantiate cards near the viewport, even for zones with thousands of records.
    func visible(count: Int, rows: Int) -> Range<Int> {
        let step = Self.pitch * zoom
        guard count > 0, step.isFinite, step > 0, viewport.height > 0 else { return 0 ..< 0 }
        let first = gridOrigin.y - CGFloat(rows - 1) / 2 * step
        // Clamp before integer conversion, even for a column far outside the viewport.
        func bound(_ index: CGFloat) -> Int {
            guard index > 0 else { return 0 }
            return index < CGFloat(count) ? Int(index) : count
        }
        let start = bound(floor(-first / step))
        let end = bound(ceil((viewport.height - first) / step) + 1)
        return start ..< max(start, end)
    }

    func fitted() -> DiagramCamera {
        guard !offsets.isEmpty else { return DiagramCamera(zoom: fit) }
        var bounds = frame(.center)
        // An interior row can be the widest. Walk cached widths only on an explicit fit.
        for input in [true, false] {
            for index in (input ? metrics.inputs : metrics.outputs).indices {
                bounds = bounds.union(frame(.branch(input: input, index: index)))
            }
        }
        let w = bounds.width / zoom + 32
        let h = bounds.height / zoom + 44
        let next = min(DiagramCamera.actualSize.zoom, max(1, viewport.width) / w, max(1, viewport.height - headerHeight - 60) / h)
        return DiagramCamera(zoom: next, pan: CGSize(width: (gridOrigin.x - bounds.midX) * next / zoom,
                                                     height: (gridOrigin.y - bounds.midY) * next / zoom))
    }
}

/// SwiftUI handles gestures and, on macOS 15 and later, the grab cursor.
struct DiagramWheel: NSViewRepresentable {
    enum Action {
        case pan(CGSize)
        case zoom(delta: CGFloat, point: CGPoint, continuous: Bool)
        case endZoom
    }

    let dragging: Bool
    var scroll: (Action) -> Void

    final class WheelView: NSView {
        var scroll: ((Action) -> Void)?
        private var zooming = false
        override var isFlipped: Bool { true }
        var dragging = false

        override func resetCursorRects() {
            super.resetCursorRects()
            if #unavailable(macOS 15) {
                addCursorRect(visibleRect, cursor: dragging ? .closedHand : .openHand)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }

        override func scrollWheel(with event: NSEvent) {
            // Momentum after a Command-scroll must not turn into a pan when Command is released.
            if !event.momentumPhase.isEmpty, zooming { return }
            if event.phase == .ended || event.phase == .cancelled {
                if zooming { scroll?(.endZoom) }
                return
            }
            zooming = event.modifierFlags.contains(.command)
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 16
            let delta = CGSize(width: event.scrollingDeltaX * factor, height: event.scrollingDeltaY * factor)
            if zooming {
                scroll?(.zoom(delta: delta.height, point: convert(event.locationInWindow, from: nil),
                              continuous: !event.phase.isEmpty))
            } else {
                scroll?(.pan(delta))
            }
        }
    }

    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ view: WheelView, context: Context) {
        view.scroll = scroll
        if #unavailable(macOS 15), view.dragging != dragging {
            view.dragging = dragging
            view.window?.invalidateCursorRects(for: view)
        }
    }
}
