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
    var focus: ((Resource.ID) -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var selected: MapEndpoint?
    @State private var hovered: MapEndpoint?
    @State private var camera: DiagramCamera?
    @State private var offsets: [DiagramNode: CGSize] = [:]
    @GestureState private var drag: Drag?
    @Namespace private var canvas

    private struct Drag {
        let node: DiagramNode?
        let delta: CGSize
    }

    @GestureState private var pinch: MagnifyGesture.Value?
    private var active: MapEndpoint? { selected ?? hovered }

    var body: some View {
        GeometryReader { proxy in
            let rows = max(map.inputs.count, map.outputs.count)
            let base = DiagramLayout(size: proxy.size, rows: rows, camera: camera, offsets: offsets)
            let layout = preview(base)
            let columns = [true, false].map { DiagramColumn(map, input: $0, layout: layout) }
            drawing(layout, columns: columns, base: base)
                .coordinateSpace(name: canvas)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
                .contentShape(Rectangle())
                .overlay {
                    DiagramWheel(dragging: drag != nil) { delta, point, command in
                        var next = camera ?? base.camera
                        if command {
                            next.scale(to: next.zoom * exp(delta.height / 300),
                                       around: relative(point, in: base), minimum: base.minimum)
                        } else {
                            next.move(by: delta)
                        }
                        camera = next
                    }
                }
                .diagramPointer(dragging: drag != nil)
                .simultaneousGesture(MagnifyGesture()
                    .updating($pinch) { value, state, _ in state = value }
                    .onEnded { camera = magnified(base, $0) })
                .overlay(alignment: .bottomTrailing) { controls(layout, columns: columns).padding(14) }
                .overlay(alignment: .bottomLeading) {
                    if let selected {
                        selectionInfo(selected).padding(14).padding(.trailing, offsets.isEmpty ? 170 : 208)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if !map.unavailable.isEmpty {
                        Text("Partial Coverage").foregroundStyle(.secondary).padding(12)
                            .help(map.unavailable.joined(separator: ", "))
                    }
                }
        }
        .onChange(of: map) { selected = nil; hovered = nil; resetLayout() }
    }

    private func resetLayout() {
        offsets.removeAll()
        camera = nil
    }

    private func relative(_ point: CGPoint, in layout: DiagramLayout) -> CGPoint {
        CGPoint(x: point.x - layout.origin.x, y: point.y - layout.origin.y)
    }

    private func magnified(_ layout: DiagramLayout, _ gesture: MagnifyGesture.Value) -> DiagramCamera {
        var next = layout.camera
        next.scale(to: next.zoom * gesture.magnification, around: relative(gesture.startLocation, in: layout), minimum: layout.minimum)
        return next
    }

    private func preview(_ layout: DiagramLayout) -> DiagramLayout {
        var next = layout
        if let pinch { next.camera = magnified(layout, pinch) }
        if let drag { next.move(drag.node, by: drag.delta) }
        return next
    }

    private func controls(_ layout: DiagramLayout, columns: [DiagramColumn]) -> some View {
        func step(_ factor: CGFloat) {
            var next = layout.camera
            let target = factor > 1 ? max(0.25, next.zoom * factor) : next.zoom * factor
            next.scale(to: target, around: .zero, minimum: layout.minimum)
            camera = next
        }
        return HStack(spacing: 10) {
            Button("Zoom Out", systemImage: "minus") { step(0.8) }
                .disabled(layout.zoom <= layout.minimum).help("Zoom Out")
            Button { camera = DiagramCamera(zoom: 1) } label: {
                Text(layout.zoom < 0.01 ? "<1%" : Double(layout.zoom).formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }.help("Actual Size")
            Button("Zoom In", systemImage: "plus") { step(1.25) }
                .disabled(layout.zoom >= 3).help("Zoom In")
            Divider().frame(height: 16)
            Button("Fit to View", systemImage: "arrow.up.left.and.arrow.down.right") {
                camera = layout.fitted(to: columns)
            }.help("Fit to View")
            if !offsets.isEmpty {
                Button("Reset Layout", systemImage: "arrow.counterclockwise", action: resetLayout)
                    .help("Reset Layout")
            }
        }
        .buttonStyle(.borderless).labelStyle(.iconOnly)
        .padding(.horizontal, 14).frame(height: 34)
        .diagramSurface(Capsule(), opaque: opaque)
    }

    private func selectionInfo(_ item: MapEndpoint) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectionTitle(item)).lineLimit(1).truncationMode(.middle)
                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let id = item.resource, let focus {
                Button("Focus") { focus(id) }
            }
            Button("Clear Selection", systemImage: "xmark") { selected = nil }
                .buttonStyle(.borderless).labelStyle(.iconOnly)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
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
        ZStack {
            DiagramWires(layout: layout, columns: columns, active: active)
                .contentShape(Rectangle())
                .gesture(interaction(nil, base: base) { selected = nil })
                .contextMenu { Button("Reset Layout", action: resetLayout) }
            if !layout.overview {
                let ports = DiagramPort.sources(columns, layout: layout, active: active)
                ZStack {
                    card(map.center, id: .center, layout: layout, base: base)
                        .position(layout.center)
                    ForEach(columns, id: \.input) { column in
                        ForEach(column.indices, id: \.self) { index in
                            card(column.items[index], id: .branch(input: column.input, index: index), layout: layout, base: base)
                                .position(layout.position(index, rows: column.rows, input: column.input))
                        }
                    }
                    layout.outline(columns: columns, ports: ports, active: active, reflection: true)
                        .fill(DiagramStroke.selection).allowsHitTesting(false)
                }.diagramGroup()
                // Keep the clear ports above the cards, in a separate glass container
                // so the two shapes never merge. Pointer events pass through to the map.
                ZStack {
                    ForEach(ports) { port in
                        let stroke = DiagramStroke(scale: layout.zoom, highlighted: port.highlighted, dimmed: active != nil)
                        // The glass ends at the inner edge of the outline. Only the outline touches the wire.
                        Circle().fill(.clear)
                            .portSurface(opaque: opaque)
                            .frame(width: port.diameter - 2 * stroke.weight, height: port.diameter - 2 * stroke.weight)
                            .clipShape(Circle())
                            .position(port.point)
                    }
                }
                .diagramGroup()
                .overlay {
                    if active != nil {
                        layout.outline(columns: columns, ports: ports, active: active).fill(DiagramStroke.selection)
                    }
                    ForEach(ports) { port in
                        let stroke = DiagramStroke(scale: layout.zoom, highlighted: port.highlighted, dimmed: active != nil)
                        Circle().strokeBorder(stroke.color, lineWidth: stroke.weight)
                            .frame(width: port.diameter, height: port.diameter)
                            .position(port.point)
                    }
                }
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

    private func interaction(_ node: DiagramNode?, base: DiagramLayout, click: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(canvas))
            .updating($drag) { value, state, _ in state = Drag(node: node, delta: value.translation) }
            .onEnded { value in
                var result = base
                result.move(node, by: value.translation)
                offsets = result.offsets
                camera = result.camera
            }
            .exclusively(before: TapGesture().onEnded(click))
    }

    private func card(_ item: MapEndpoint, id: DiagramNode, layout: DiagramLayout, base: DiagramLayout) -> some View {
        let center = id == .center
        let highlighted = center || item.linked(to: active)
        let zoom = layout.zoom
        let shape = layout.cardShape
        let size = layout.cardSize(center: center)
        let shortDetail = item.detail.components(separatedBy: " · ").first ?? item.detail
        let detail = center && map.status?.isEmpty == false ? item.detail + " · " + (map.status ?? "") : item.detail
        func choose() { selected = center || selected == item ? nil : item }
        return HStack(spacing: 8 * zoom) {
            Image(systemName: item.symbol)
                .font(.system(size: (center ? 19 : 15) * zoom, weight: .medium))
                .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
                .frame(width: 22 * zoom)
            VStack(alignment: .leading, spacing: 3 * zoom) {
                Text(item.title)
                    .font(.system(size: 13 * zoom, weight: .semibold))
                    .foregroundStyle(.primary).lineLimit(2).truncationMode(.middle).minimumScaleFactor(0.85)
                if zoom >= 0.65 {
                    Text(zoom >= 1 ? detail : shortDetail)
                        .font(.system(size: 11 * zoom)).foregroundStyle(.secondary)
                        .lineLimit(center ? 2 : 1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11 * zoom).frame(width: size.width, height: size.height)
        .diagramSurface(shape, opaque: opaque)
        .contentShape(shape)
        .gesture(interaction(id, base: base, click: choose))
        // A pointer click should not add the macOS focus halo across the glass port.
        .focusable(interactions: .activate)
        .focusEffectDisabled(selected == item)
        .onKeyPress(.return) { choose(); return .handled }
        .onHover { inside in
            if inside, !center { hovered = item }
            else if hovered == item { hovered = nil }
        }
        .onDisappear { if hovered == item { hovered = nil } }
        .help(item.title + " · " + detail)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.title + ", " + detail)
        .accessibilityAddTraits(selected == item ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose() }
        .zIndex(drag?.node == id ? 1 : 0)
    }
}

private extension View {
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

    @ViewBuilder func diagramSurface(_ shape: some InsettableShape, opaque: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), !opaque {
            glassEffect(.regular, in: shape)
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
