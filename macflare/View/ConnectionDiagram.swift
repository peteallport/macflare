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
    @GestureState private var drag: CGSize = .zero
    @GestureState private var pinch: MagnifyGesture.Value?
    private var active: MapEndpoint? { selected ?? hovered }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(map.center.title).font(.headline).lineLimit(1).truncationMode(.middle)
                if let status = map.status, !status.isEmpty { Text(status).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                if !map.unavailable.isEmpty {
                    Text("Partial Coverage").foregroundStyle(.secondary).help(map.unavailable.joined(separator: ", "))
                }
            }.padding(.horizontal, 14).frame(height: 44)
            Divider()
            GeometryReader { proxy in
                let rows = max(map.inputs.count, map.outputs.count)
                let base = DiagramLayout(size: proxy.size, rows: rows, camera: camera)
                let layout = DiagramLayout(size: proxy.size, rows: rows, camera: preview(base))
                drawing(layout, base: base.camera)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .contentShape(Rectangle())
                    .overlay {
                        DiagramWheel { delta, point, command in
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
                    .simultaneousGesture(MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value }
                        .onEnded { camera = magnified(base, $0) })
                    .overlay(alignment: .bottomTrailing) { controls(layout).padding(14) }
            }
            Divider()
            footer
        }
        .onChange(of: map) { selected = nil; hovered = nil; camera = nil }
    }

    private func relative(_ point: CGPoint, in layout: DiagramLayout) -> CGPoint {
        CGPoint(x: point.x - layout.origin.x, y: point.y - layout.origin.y)
    }

    private func magnified(_ layout: DiagramLayout, _ gesture: MagnifyGesture.Value) -> DiagramCamera {
        var next = layout.camera
        next.scale(to: next.zoom * gesture.magnification, around: relative(gesture.startLocation, in: layout), minimum: layout.minimum)
        return next
    }

    private func preview(_ layout: DiagramLayout) -> DiagramCamera {
        var next = pinch.map { magnified(layout, $0) } ?? layout.camera
        next.move(by: drag)
        return next
    }

    private func controls(_ layout: DiagramLayout) -> some View {
        func step(_ factor: CGFloat) {
            var next = layout.camera
            let target = factor > 1 ? max(0.25, next.zoom * factor) : next.zoom * factor
            next.scale(to: target, around: .zero, minimum: layout.minimum)
            camera = next
        }
        return HStack(spacing: 9) {
            Button("Zoom Out", systemImage: "minus") { step(0.8) }
                .disabled(layout.zoom <= layout.minimum).help("Zoom Out")
            Button { camera = DiagramCamera(zoom: 1) } label: {
                Text(layout.zoom < 0.01 ? "<1%" : Double(layout.zoom).formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }.help("Actual Size")
            Button("Zoom In", systemImage: "plus") { step(1.25) }
                .disabled(layout.zoom >= 3).help("Zoom In")
            Divider().frame(height: 16)
            Button("Fit to View", systemImage: "arrow.up.left.and.arrow.down.right") {
                camera = DiagramCamera(zoom: layout.fit)
            }.help("Fit to View")
        }
        .buttonStyle(.borderless).labelStyle(.iconOnly)
        .padding(.horizontal, 14).frame(height: 34)
        .diagramSurface(Capsule(), opaque: opaque)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let selected {
                Image(systemName: selected.symbol).foregroundStyle(.secondary)
                Text(selectionTitle(selected)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                Text(selected.detail).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1)
                Spacer()
                if let id = selected.resource, let focus {
                    Button("Focus") { focus(id) }
                }
                Button("Clear Selection", systemImage: "xmark.circle.fill") { self.selected = nil }
                    .buttonStyle(.plain).labelStyle(.iconOnly)
            } else {
                Text("Configured Connections").foregroundStyle(.secondary)
                Spacer()
                Text("\(map.inputs.count) In · \(map.outputs.count) Out").monospacedDigit().foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 14).frame(height: 38)
    }

    private func selectionTitle(_ item: MapEndpoint) -> String {
        guard let pair = item.pair,
              let input = map.inputs.first(where: { $0.pair == pair }),
              let output = map.outputs.first(where: { $0.pair == pair }) else { return item.title }
        return input.title + " → " + output.title
    }

    private func drawing(_ layout: DiagramLayout, base: DiagramCamera) -> some View {
        let columns = [true, false].map { DiagramColumn(map, input: $0, layout: layout) }
        return ZStack {
            DiagramWires(layout: layout, columns: columns, active: active)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 3)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        var next = base
                        next.move(by: value.translation)
                        camera = next
                    })
                .onTapGesture { selected = nil }
            ZStack {
                if !layout.overview {
                    node(map.center, layout: layout, center: true).position(layout.center)
                }
                ForEach(columns, id: \.input) { column in
                    if !layout.overview {
                        ForEach(column.visible, id: \.self) { index in
                            branch(column.items[index], layout: layout)
                                .position(layout.position(index, rows: column.rows, input: column.input))
                        }
                    }
                }
            }.diagramGroup()
            if map.inputs.isEmpty && map.outputs.isEmpty {
                Text(map.unavailable.isEmpty ? "No Known Connections" : "Connection Details Unavailable")
                    .foregroundStyle(.secondary).position(x: layout.center.x, y: layout.center.y + 66 * layout.zoom)
            }
        }
    }

    private func branch(_ item: MapEndpoint, layout: DiagramLayout) -> some View {
        Button {
            selected = selected == item ? nil : item
        } label: {
            node(item, layout: layout, center: false)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = item }
            else if hovered == item { hovered = nil }
        }
        .onDisappear { if hovered == item { hovered = nil } }
        .opacity(active == nil || item.linked(to: active) ? 1 : 0.55)
        .accessibilityAddTraits(selected == item ? .isSelected : [])
    }

    private func node(_ item: MapEndpoint, layout: DiagramLayout, center: Bool) -> some View {
        let highlighted = center || item.linked(to: active)
        let zoom = layout.zoom
        let shape = RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous)
        let height: CGFloat = center ? 76 : 62
        let shortDetail = item.detail.components(separatedBy: " · ").first ?? item.detail
        return HStack(spacing: 8 * zoom) {
            Image(systemName: item.symbol)
                .font(.system(size: (center ? 19 : 15) * zoom, weight: .medium))
                .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
                .frame(width: 24 * zoom)
            VStack(alignment: .leading, spacing: 2 * zoom) {
                Text(item.title).font(.system(size: 13 * zoom, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                if zoom >= 0.8 {
                    Text(zoom >= 1.125 ? item.detail : shortDetail)
                        .font(.system(size: 11 * zoom)).foregroundStyle(.secondary).lineLimit(zoom >= 1.125 ? 2 : 1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10 * zoom).frame(width: layout.card * zoom, height: height * zoom)
        .diagramSurface(shape, opaque: opaque)
        .overlay(shape.strokeBorder(highlighted ? Color.accentColor : Color.clear, lineWidth: center ? 1.5 : 2))
        .contentShape(shape)
        .help(item.title + " · " + item.detail)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.title + ", " + item.detail)
    }
}

private extension View {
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
            background { Color.clear.glassEffect(.regular, in: shape) }
                .overlay(shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.75).allowsHitTesting(false))
        } else { diagramFallback(shape) }
        #else
        diagramFallback(shape)
        #endif
    }

    func diagramFallback(_ shape: some InsettableShape) -> some View {
        background(Color(nsColor: .windowBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.16)))
    }
}
