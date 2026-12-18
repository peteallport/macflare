//
//  DiagramLayout.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// The origin of the map is the center of the focused resource. Pan is in screen points.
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

    init(layout: DiagramLayout, center: MapEndpoint, columns: [DiagramColumn], dragging: DiagramNode?,
         hovered: MapEndpoint?, order: DiagramOrder) {
        guard !layout.overview else { cards = []; return }
        func card(_ id: DiagramNode, _ item: MapEndpoint, at point: CGPoint) -> Card {
            let priority = order.rank(id, item: item, dragging: dragging, hovered: hovered)
            return Card(id: id, item: item, frame: layout.cardRect(at: point), priority: priority)
        }
        var visible = [card(.center, center, at: layout.center)]
        for column in columns {
            for index in column.indices {
                let point = layout.position(index, rows: column.rows, input: column.input)
                visible.append(card(.branch(input: column.input, index: index), column.items[index], at: point))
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
    let viewport: CGSize
    let headerHeight: CGFloat
    let width: CGFloat
    let card: CGFloat
    let fit: CGFloat
    var camera: DiagramCamera
    var offsets: [DiagramNode: CGSize] = [:]
    var tilted: DiagramNode?
    var tilt = DiagramTilt()

    init(size: CGSize, rows: Int, camera: DiagramCamera?, offsets: [DiagramNode: CGSize] = [:], headerHeight: CGFloat = 0) {
        self.offsets = offsets
        viewport = size
        self.headerHeight = headerHeight
        // Leave clearance for the floating controls when fitting the diagram.
        let available = max(1, size.height - headerHeight - 60)
        width = min(860, max(650, size.width / DiagramCamera.actualSize.zoom))
        card = (width - 164) / 3
        let height = max(154, CGFloat(rows) * Self.pitch + 20)
        let fitWidth = max(1, size.width) / (rows == 0 ? card + 32 : width)
        fit = min(DiagramCamera.actualSize.zoom, fitWidth, available / height)
        // Start with up to four rows in view, including in the split workspace.
        // Larger maps can still zoom out to fit all of their connections.
        let readable = min(0.875, fitWidth, available / (4 * Self.pitch + 20))
        self.camera = camera ?? DiagramCamera(zoom: max(readable, fit))
    }

    var overview: Bool { zoom < 0.25 }
    var minimum: CGFloat { min(DiagramCamera.zoomStep, fit) }
    var zoom: CGFloat { camera.zoom }
    var origin: CGPoint { CGPoint(x: viewport.width / 2, y: (viewport.height + headerHeight - 60) / 2) }
    var gridOrigin: CGPoint { CGPoint(x: origin.x + camera.pan.width, y: origin.y + camera.pan.height) }
    var center: CGPoint { translated(gridOrigin, by: .center) }
    var gridSpacing: CGFloat { 20 * zoom }
    var column: CGFloat { (width / 2 - 16 - card / 2) * zoom }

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

    var cardSize: CGSize { CGSize(width: card * zoom, height: Self.cardHeight * zoom) }

    func cardRect(at point: CGPoint) -> CGRect {
        let size = cardSize
        return CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
    }

    func cardMask(columns: [DiagramColumn], excluding: Set<DiagramNode> = []) -> Path {
        var cards = Path()
        let inset = -DiagramStroke.weight(at: zoom) / 2
        if !excluding.contains(.center) { cards.addPath(edge(.center, in: cardRect(at: center), inset: inset)) }
        for column in columns {
            for index in column.indices where !excluding.contains(.branch(input: column.input, index: index)) {
                let point = position(index, rows: column.rows, input: column.input)
                cards.addPath(edge(.branch(input: column.input, index: index), in: cardRect(at: point), inset: inset))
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
        func addCard(at point: CGPoint, id: DiagramNode) {
            let center = id == .center
            let rect = cardRect(at: point)
            let strip = min(center ? 1.5 : 2, weight / 2)
            let edge = edge(id, in: rect, inset: reflection ? strip / 2 : 0)
            let stroke = border == .backdrop ? edge : edge.strokedPath(StrokeStyle(lineWidth: reflection ? strip : weight))
            path.addPath(covers[id].map { stroke.subtracting($0) } ?? stroke)
        }
        addCard(at: center, id: .center)
        for column in columns {
            for index in column.indices where border == .neutral || column.items[index].linked(to: active) {
                addCard(at: position(index, rows: column.rows, input: column.input), id: .branch(input: column.input, index: index))
            }
        }
        var cutouts = Path()
        for port in ports {
            cutouts.addPath(port.opening(inset: border != .neutral && port.highlighted ? weight / 2 : 0))
        }
        return path.subtracting(cutouts)
    }

    func position(_ index: Int, rows: Int, input: Bool) -> CGPoint {
        let offset = CGFloat(index) - CGFloat(rows - 1) / 2
        let point = CGPoint(x: gridOrigin.x + (input ? -column : column), y: gridOrigin.y + offset * Self.pitch * zoom)
        return translated(point, by: .branch(input: input, index: index))
    }

    private func translated(_ point: CGPoint, by node: DiagramNode) -> CGPoint {
        guard let delta = offsets[node] else { return point }
        return CGPoint(x: point.x + delta.width * zoom, y: point.y + delta.height * zoom)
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

    func fitted(to columns: [DiagramColumn]) -> DiagramCamera {
        guard !offsets.isEmpty else { return DiagramCamera(zoom: fit) }
        var bounds = CGRect(origin: center, size: .zero)
        for column in columns {
            // Only moved nodes and the two outermost untouched rows can extend the bounds.
            let indices = column.items.indices
            let fixed = { (i: Int) in offsets[.branch(input: column.input, index: i)] == nil }
            var extremes = [indices.first(where: fixed), indices.last(where: fixed)].compactMap { $0 }
            extremes += column.moved
            for index in extremes {
                let point = position(index, rows: column.rows, input: column.input)
                bounds = bounds.union(CGRect(origin: point, size: .zero))
            }
        }
        let w = bounds.width / zoom + card + 32
        let h = bounds.height / zoom + 106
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
