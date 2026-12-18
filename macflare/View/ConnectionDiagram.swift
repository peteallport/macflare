//
//  ConnectionDiagram.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// The diagram represents configuration. Lines have no activity animation or traffic weight.
struct ConnectionDiagram: View {
    let map: ResourceMap
    var headerHeight: CGFloat = 0
    var focus: ((Resource.ID) -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var order = DiagramOrder()
    @State private var hovered: MapEndpoint?
    @State private var camera: DiagramCamera?
    @State private var wheelZoom: WheelZoom?
    @State private var offsets: [DiagramNode: CGSize] = [:]
    @GestureState private var drag: Drag?
    @Namespace private var canvas

    private struct Drag {
        let node: DiagramNode?
        let delta: CGSize
    }

    private struct WheelZoom: Equatable {
        let requested: CGFloat
        let bounded: DiagramCamera
        let preview: DiagramCamera
        let continuous: Bool
    }

    @GestureState private var pinch: MagnifyGesture.Value?
    private var opaque: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return reduceTransparency }
        #endif
        return true
    }

    private var selected: MapEndpoint? { order.selected }
    private var active: MapEndpoint? { hovered ?? selected }

    var body: some View {
        GeometryReader { proxy in
            let rows = max(map.inputs.count, map.outputs.count)
            let base = DiagramLayout(size: proxy.size, rows: rows, camera: camera, offsets: offsets, headerHeight: headerHeight)
            let layout = preview(base)
            DiagramViewport(camera: layout.camera) { frame in
                var current = layout
                current.applyAnimationFrame(frame)
                let columns = [true, false].map { DiagramColumn(map, input: $0, layout: current) }
                return drawing(current, columns: columns, base: base)
            }
            .animation(pinch == nil ? returnAnimation : nil, value: pinch != nil)
            .coordinateSpace(name: canvas)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .overlay {
                DiagramWheel(dragging: drag != nil) { scroll($0, in: base) }
            }
            .diagramPointer(dragging: drag != nil)
            .simultaneousGesture(MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { gesture in
                    let anchor = relative(gesture.startLocation, in: base)
                    let end = magnified(base, gesture)
                    withAnimation(returnAnimation) {
                        camera = end.snapped(.nearest, around: anchor, minimum: base.minimum)
                    }
                })
            .overlay(alignment: .bottom) {
                HStack(spacing: 8) {
                    if let selected { selectionInfo(selected, compact: proxy.size.width < 440) }
                    Spacer(minLength: 0)
                    controls(base).fixedSize()
                }
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                if !map.unavailable.isEmpty {
                    Text("Partial Coverage").foregroundStyle(.secondary).padding(12).padding(.top, headerHeight)
                        .help(map.unavailable.joined(separator: ", "))
                }
            }
        }
        .task(id: wheelZoom?.continuous == false ? wheelZoom : nil) {
            // Mouse wheels without gesture phases need an idle cutoff.
            guard wheelZoom?.continuous == false else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            releaseWheel()
        }
        .onChange(of: pinch != nil || drag != nil) { _, interacting in
            if interacting { wheelZoom = nil }
        }
        .onDisappear { wheelZoom = nil }
        .onChange(of: map) { order.selected = nil; hovered = nil; resetLayout(animated: false) }
    }

    private func resetLayout(animated: Bool) {
        offsets.removeAll()
        order.resetMoves()
        change(to: nil, animated: animated)
    }

    private func relative(_ point: CGPoint, in layout: DiagramLayout) -> CGPoint {
        CGPoint(x: point.x - layout.origin.x, y: point.y - layout.origin.y)
    }

    private var returnAnimation: Animation? {
        reduceMotion ? nil : .spring(duration: 0.3, bounce: 0)
    }

    private func releaseWheel() {
        withAnimation(returnAnimation) { wheelZoom = nil }
    }

    private func scroll(_ action: DiagramWheel.Action, in layout: DiagramLayout) {
        var next = camera ?? layout.camera
        switch action {
        case .endZoom:
            releaseWheel()
        case let .pan(delta):
            wheelZoom = nil
            next.move(by: delta)
            camera = next
        case let .zoom(delta, point, continuous):
            guard delta != 0, pinch == nil else { return }
            let anchor = relative(point, in: layout)
            // Accumulate from the live scale so a gesture can pass through every zoom level.
            var start = next.zoom
            if let wheelZoom {
                next = wheelZoom.bounded
                // On reversal unwind only the visible stretch, not the full gesture distance.
                start = (wheelZoom.requested - next.zoom) * delta > 0 ? wheelZoom.requested : wheelZoom.preview.zoom
            }
            let target = start * exp(delta / 300)
            var preview = next
            next.scale(to: target, around: anchor, minimum: layout.minimum)
            preview.scale(to: target, around: anchor, minimum: layout.minimum, elastic: !reduceMotion)
            withAnimation(continuous || reduceMotion ? nil : .smooth(duration: 0.12)) {
                // The live preview stays in front until the gesture ends or the wheel goes idle.
                camera = next.snapped(.nearest, around: anchor, minimum: layout.minimum)
                wheelZoom = WheelZoom(requested: target, bounded: next, preview: preview, continuous: continuous)
            }
        }
    }

    private func magnified(_ layout: DiagramLayout, _ gesture: MagnifyGesture.Value, elastic: Bool = false) -> DiagramCamera {
        var next = layout.camera
        next.scale(to: next.zoom * gesture.magnification, around: relative(gesture.startLocation, in: layout),
                   minimum: layout.minimum, elastic: elastic)
        return next
    }

    private func preview(_ layout: DiagramLayout) -> DiagramLayout {
        var next = layout
        if let pinch { next.camera = magnified(layout, pinch, elastic: !reduceMotion) }
        else if let wheelZoom { next.camera = wheelZoom.preview }
        if let drag { next.move(drag.node, by: drag.delta) }
        return next
    }

    private func change(to target: DiagramCamera?, animated: Bool = true) {
        withAnimation(animated && !reduceMotion ? .smooth(duration: 0.24) : nil) {
            wheelZoom = nil
            camera = target
        }
    }

    private func controls(_ layout: DiagramLayout) -> some View {
        let bounded = pinch.map { magnified(layout, $0) } ?? wheelZoom?.bounded ?? layout.camera
        let displayedZoom = Double(bounded.displayedZoom)
        func step(_ stop: DiagramCamera.Stop) {
            change(to: bounded.snapped(stop, around: .zero, minimum: layout.minimum))
        }
        return HStack(spacing: 0) {
            control("Zoom Out", symbol: "minus") { step(.lower) }
                .disabled(bounded.zoom <= layout.minimum)
            Button { change(to: .actualSize) } label: {
                Text(displayedZoom < 0.01 ? "<1%" : displayedZoom.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().frame(minWidth: 48, minHeight: 36).contentShape(Rectangle())
            }
            .help("Actual Size")
            control("Zoom In", symbol: "plus") { step(.higher) }
                .disabled(bounded.zoom >= DiagramCamera.maximumZoom)
            Divider().frame(height: 16)
            control("Fit to View", symbol: "viewfinder") {
                let columns = [true, false].map { DiagramColumn(map, input: $0, layout: layout) }
                change(to: layout.fitted(to: columns))
            }
            if !offsets.isEmpty {
                control("Reset Layout", symbol: "arrow.counterclockwise") { resetLayout(animated: true) }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .diagramSurface(Capsule(), opaque: opaque)
    }

    private func control(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).fontWeight(.medium)
                .frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .help(Text(title))
    }

    private func selectionInfo(_ item: MapEndpoint, compact: Bool) -> some View {
        HStack(spacing: 0) {
            if !compact {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectionTitle(item)).lineLimit(1).truncationMode(.middle)
                    Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.leading, 12).padding(.trailing, 6)
            }
            if let id = item.resource, let focus {
                if compact { control("Focus", symbol: "scope") { focus(id) } }
                else { Button("Focus") { focus(id) }.buttonStyle(.bordered) }
            }
            control("Clear Selection", symbol: "xmark") { order.selected = nil }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
        .diagramSurface(RoundedRectangle(cornerRadius: 16), opaque: opaque)
        .help(selectionTitle(item) + " · " + item.detail)
    }

    private func selectionTitle(_ item: MapEndpoint) -> String {
        guard let pair = item.pair,
              let input = map.inputs.first(where: { $0.pair == pair }),
              let output = map.outputs.first(where: { $0.pair == pair }) else { return item.title }
        return input.title + " → " + output.title
    }

    private func drawing(_ layout: DiagramLayout, columns: [DiagramColumn], base: DiagramLayout) -> some View {
        let stack = DiagramStack(layout: layout, center: map.center, columns: columns, dragging: drag?.node,
                                 hovered: hovered, order: order)
        let wires = DiagramWires(layout: layout, columns: columns, active: active == map.center ? nil : active,
                                 displayScale: displayScale, stack: stack)
        let ports = wires.ports
        return ZStack {
            DiagramGrid(layout: layout, exclusions: wires.gridExclusions)
                .contentShape(Rectangle())
                .gesture(interaction(nil, base: base) { order.selected = nil })
                .contextMenu { Button("Reset Layout") { resetLayout(animated: true) } }
            if !layout.overview {
                ZStack {
                    ForEach(stack.cards.reversed()) { entry in
                        card(entry, layout: layout, base: base, cover: stack.covers[entry.id])
                            .position(x: entry.frame.midX, y: entry.frame.midY)
                    }
                    accent(layout, columns: columns, ports: ports, border: .reflection, stack: stack)
                }
                .background {
                    // Let the native glass refract the selection color across the card.
                    if !opaque {
                        accent(layout, columns: columns, ports: ports, border: .backdrop, stack: stack)
                            .opacity(colorScheme == .light ? 0.11 : 0.07)
                    }
                }
                // The native card edge must not show through the transparent lens.
                .mask {
                    Path(CGRect(origin: .zero, size: layout.viewport)).subtracting(wires.portBounds).fill(.white)
                }
                layout.outline(columns: columns, ports: ports, active: nil, border: .neutral, covers: stack.covers)
                    .fill(DiagramStroke.cardBorder).allowsHitTesting(false)
                accent(layout, columns: columns, ports: ports, border: .accent, stack: stack)
            }
            wires
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if !layout.overview {
                // Keep native glass above the stroke, with its own unclipped circular edge.
                ZStack {
                    ForEach(ports) { port in
                        let diameter = port.glassDiameter(weight: DiagramStroke.weight(at: layout.zoom), displayScale: displayScale)
                        if diameter > 0 {
                            Color.clear.frame(width: diameter, height: diameter)
                                .portSurface(opaque: opaque)
                                .uncovered(in: CGRect(x: port.point.x - diameter / 2, y: port.point.y - diameter / 2,
                                                      width: diameter, height: diameter), by: port.cover)
                                .position(port.point)
                        }
                    }
                }
                .diagramGroup()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            if map.inputs.isEmpty && map.outputs.isEmpty {
                Text(map.unavailable.isEmpty ? "No Known Connections" : "Connection Details Unavailable")
                    .foregroundStyle(.secondary).position(x: layout.center.x, y: layout.center.y + 66 * layout.zoom)
                    .allowsHitTesting(false)
            }
        }
    }

    private func accent(_ layout: DiagramLayout, columns: [DiagramColumn], ports: [DiagramPort],
                        border: DiagramLayout.Border, stack: DiagramStack) -> some View {
        ZStack {
            if let active {
                layout.outline(columns: columns, ports: ports, active: active, border: border, covers: stack.covers)
                    .fill(DiagramStroke.selection).id(active).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(DiagramStroke.transition, value: active)
    }

    private func interaction(_ node: DiagramNode?, base: DiagramLayout, click: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(canvas))
            .updating($drag) { value, state, _ in state = Drag(node: node, delta: value.translation) }
            .onEnded { value in
                var result = base
                result.move(node, by: value.translation)
                if let node { order.didMove(node) }
                offsets = result.offsets
                camera = result.camera
            }
            .exclusively(before: TapGesture().onEnded(click))
    }

    private func card(_ entry: DiagramStack.Card, layout: DiagramLayout, base: DiagramLayout, cover: Path?) -> some View {
        let item = entry.item
        let id = entry.id
        let center = id == .center
        let highlighted = center ? active != nil : item.linked(to: active)
        let zoom = layout.zoom
        let inset = layout.glassInset
        let shape = layout.glassShape
        let size = entry.frame.insetBy(dx: inset, dy: inset).size
        let detail = center && map.status?.isEmpty == false ? item.detail + " · " + (map.status ?? "") : item.detail
        func choose() { order.selected = center || selected == item ? nil : item }
        // Use one high-resolution layout so glyphs stay sharp at 300% and never
        // change their metrics or line breaks between adjacent zoom frames.
        let labelScale = DiagramCamera.maximumZoom
        return HStack(spacing: 8 * labelScale) {
            Image(systemName: item.symbol)
                .resizable().scaledToFit().fontWeight(.medium)
                .frame(width: 27 * labelScale, height: 27 * labelScale)
                .foregroundStyle(highlighted ? Color.accentColor : Color.primary.opacity(0.6))
                .animation(DiagramStroke.transition, value: highlighted)
            VStack(alignment: .leading, spacing: 3 * labelScale) {
                Text(item.title)
                    .font(.system(size: 14 * labelScale, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 11 * labelScale))
                    .foregroundStyle(.primary.opacity(0.68))
            }
            .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11 * labelScale)
        .frame(width: layout.card * labelScale, height: DiagramLayout.cardHeight * labelScale)
        .scaleEffect(zoom / labelScale)
        .frame(width: size.width, height: size.height)
        .modifier(DiagramCardMotion(size: size, shape: shape, enabled: !opaque && drag == nil && pinch == nil && wheelZoom == nil))
        // Size native glass at the final resolution, independently of label rendering.
        .background { Color.clear.diagramSurface(shape, opaque: opaque, clear: true) }
        .padding(inset)
        // Let the front glass sample the rear card, except along the exposed rim.
        .uncovered(in: entry.frame, by: cover.map { opaque ? $0 : layout.rimMask(around: $0) })
        .contentShape(layout.cardShape)
        .gesture(interaction(id, base: base, click: choose))
        // A pointer click should not add the macOS focus halo across the glass port.
        .focusable(interactions: .activate)
        .focusEffectDisabled(selected == item)
        .onKeyPress(.return) { choose(); return .handled }
        .onHover { inside in
            if inside { hovered = item }
            else if hovered == item { hovered = nil }
        }
        .onDisappear { if hovered == item { hovered = nil } }
        .help(item.title + " · " + detail)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.title + ", " + detail)
        .accessibilityAddTraits(selected == item ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose() }
    }
}

/// Interpolate a single camera so the canvas, glass, and hit targets use the same geometry every frame.
private struct DiagramViewport<Content: View>: View, Animatable {
    var camera: DiagramCamera
    let content: (DiagramCamera) -> Content

    nonisolated var animatableData: AnimatablePair<CGFloat, CGSize.AnimatableData> {
        get { AnimatablePair(camera.zoom, camera.pan.animatableData) }
        set {
            camera.zoom = newValue.first
            camera.pan.animatableData = newValue.second
        }
    }

    var body: some View {
        content(camera).transaction { $0.animation = nil }
    }
}

/// Tilt the face while the card frame, hit target, and connector anchors stay fixed.
private struct DiagramCardMotion: ViewModifier {
    let size: CGSize
    let shape: RoundedRectangle
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointer: UnitPoint?

    func body(content: Content) -> some View {
        let location = enabled && !reduceMotion ? pointer : nil
        let light = location ?? .center
        let x = (light.x - 0.5) * 2
        let y = (light.y - 0.5) * 2
        return content
            .rotation3DEffect(.degrees(-2.5 * y), axis: (1, 0, 0), perspective: 0.45)
            .rotation3DEffect(.degrees(2.5 * x), axis: (0, 1, 0), perspective: 0.45)
            .offset(x: x * size.width * 0.009, y: y * size.height * 0.018)
            .overlay {
                shape.fill(RadialGradient(colors: [.white.opacity(0.11), .clear], center: light,
                                          startRadius: 0, endRadius: size.width * 0.56))
                    .opacity(location == nil ? 0 : 1).allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: location)
            .contentShape(shape)
            .onContinuousHover { phase in
                if case let .active(point) = phase, enabled, !reduceMotion {
                    pointer = UnitPoint(x: min(1, max(0, point.x / size.width)), y: min(1, max(0, point.y / size.height)))
                } else { pointer = nil }
            }
    }
}

private extension View {
    func uncovered(in frame: CGRect, by cover: Path?) -> some View {
        // Preserve the gesture and hover state as another card crosses this one.
        mask {
            if let cover {
                Path(frame).subtracting(cover).offsetBy(dx: -frame.minX, dy: -frame.minY).fill(.white)
            } else {
                Rectangle().inset(by: -32)
            }
        }
    }

    @ViewBuilder func diagramPointer(dragging: Bool) -> some View {
        if #available(macOS 15, *) {
            pointerStyle(dragging ? .grabActive : .grabIdle)
        } else {
            self
        }
    }

    @ViewBuilder func portSurface(opaque: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), !opaque {
            glassEffect(.clear, in: Circle())
        } else { background(Color(nsColor: .controlBackgroundColor), in: Circle()) }
        #else
        background(Color(nsColor: .controlBackgroundColor), in: Circle())
        #endif
    }

    @ViewBuilder func diagramGroup() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 0) { self }
        } else { self }
        #else
        self
        #endif
    }

    @ViewBuilder func diagramSurface(_ shape: some InsettableShape, opaque: Bool, clear: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), !opaque {
            glassEffect(clear ? .clear : .regular, in: shape)
        } else { diagramFallback(shape) }
        #else
        diagramFallback(shape)
        #endif
    }

    func diagramFallback(_ shape: some InsettableShape) -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.16)))
    }
}
