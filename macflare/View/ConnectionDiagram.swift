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
    @State private var selected: MapEndpoint?
    @State private var hovered: MapEndpoint?
    @State private var zoom = 1.0
    @State private var page = 0
    private let limit = 8
    private var active: MapEndpoint? { hovered ?? selected }
    private var pages: Int { max(1, (max(map.inputs.count, map.outputs.count) + limit - 1) / limit) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(map.center.title).font(.headline).lineLimit(1).truncationMode(.middle)
                if let status = map.status, !status.isEmpty { Text(status).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                if !map.unavailable.isEmpty {
                    Text("Partial Coverage").foregroundStyle(.secondary).help(map.unavailable.joined(separator: ", "))
                }
                if pages > 1 {
                    Button("Previous", systemImage: "chevron.left") { page -= 1 }.disabled(page == 0)
                    Text("\(page + 1) / \(pages)").monospacedDigit()
                    Button("Next", systemImage: "chevron.right") { page += 1 }.disabled(page + 1 >= pages)
                }
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom -= 0.125 }.disabled(zoom <= 0.75)
                Button("Actual Size", systemImage: "scope") { zoom = 1 }.help("Actual Size")
                Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom += 0.125 }.disabled(zoom >= 1.5)
            }
            .buttonStyle(.borderless).labelStyle(.iconOnly).padding(.horizontal, 14).frame(height: 44)
            Divider()
            GeometryReader { proxy in
                let left = Array(map.inputs.dropFirst(page * limit).prefix(limit))
                let right = Array(map.outputs.dropFirst(page * limit).prefix(limit))
                let width = max(590, proxy.size.width / zoom)
                let height = max(220, proxy.size.height / zoom, CGFloat(max(left.count, right.count)) * 86 + 50)
                ScrollView([.horizontal, .vertical]) {
                    drawing(left, right, width: width, height: height)
                        .frame(width: width, height: height)
                        .scaleEffect(zoom, anchor: .topLeading)
                        .frame(width: width * zoom, height: height * zoom, alignment: .topLeading)
                }
            }
            Divider()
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
        .onChange(of: page) { selected = nil; hovered = nil }
        .onChange(of: map) { selected = nil; hovered = nil; page = 0 }
    }

    private func selectionTitle(_ item: MapEndpoint) -> String {
        guard let pair = item.pair,
              let input = map.inputs.first(where: { $0.pair == pair }),
              let output = map.outputs.first(where: { $0.pair == pair }) else { return item.title }
        return input.title + " → " + output.title
    }

    private func linked(_ endpoint: MapEndpoint) -> Bool {
        guard let active else { return false }
        return endpoint == active || (endpoint.pair != nil && endpoint.pair == active.pair)
    }

    private func drawing(_ left: [MapEndpoint], _ right: [MapEndpoint], width: CGFloat, height: CGFloat) -> some View {
        let card = min(238, width * 0.265)
        let center = CGPoint(x: width / 2, y: height / 2)
        let margin: CGFloat = 16
        func y(_ index: Int, _ count: Int) -> CGFloat {
            center.y + (CGFloat(index) - CGFloat(count - 1) / 2) * 86
        }
        return ZStack {
            Canvas { context, size in
                var dots = Path()
                for x in stride(from: CGFloat(9), to: size.width, by: 19) {
                    for y in stride(from: CGFloat(9), to: size.height, by: 19) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.4, height: 1.4))
                    }
                }
                context.fill(dots, with: .color(.primary.opacity(0.11)))
                for (side, items) in [left, right].enumerated() {
                    for (i, endpoint) in items.enumerated() {
                        let source = CGPoint(x: margin + card, y: y(i, items.count))
                        let port = CGFloat(i) - CGFloat(items.count - 1) / 2
                        let gap = min(15, 54 / CGFloat(max(1, items.count - 1)))
                        let target = CGPoint(x: center.x - card / 2, y: center.y + port * gap)
                        let start = side == 0 ? source : CGPoint(x: width - target.x, y: target.y)
                        let end = side == 0 ? target : CGPoint(x: width - source.x, y: source.y)
                        let mid = (start.x + end.x) / 2
                        let highlight = linked(endpoint)
                        let color = highlight ? Color.accentColor : Color.secondary.opacity(active == nil ? 0.62 : 0.18)
                        var wire = Path()
                        wire.move(to: start)
                        wire.addCurve(to: end, control1: CGPoint(x: mid, y: start.y), control2: CGPoint(x: mid, y: end.y))
                        context.stroke(wire, with: .color(color), lineWidth: highlight ? 2.5 : 1.5)
                        var arrow = Path()
                        arrow.move(to: end)
                        arrow.addLine(to: CGPoint(x: end.x - 7, y: end.y - 4))
                        arrow.addLine(to: CGPoint(x: end.x - 7, y: end.y + 4))
                        arrow.closeSubpath()
                        context.fill(arrow, with: .color(color))
                    }
                }
            }.allowsHitTesting(false)
            node(map.center, width: card, center: true).position(center)
            if left.isEmpty && right.isEmpty {
                Text(map.unavailable.isEmpty ? "No Known Connections" : "Connection Details Unavailable")
                    .foregroundStyle(.secondary).position(x: center.x, y: center.y + 66)
            }
            ForEach(left.indices, id: \.self) { i in
                branch(left[i], width: card).position(x: margin + card / 2, y: y(i, left.count))
            }
            ForEach(right.indices, id: \.self) { i in
                branch(right[i], width: card).position(x: width - margin - card / 2, y: y(i, right.count))
            }
        }
    }

    private func branch(_ item: MapEndpoint, width: CGFloat) -> some View {
        Button {
            selected = selected == item ? nil : item
        } label: {
            node(item, width: width, center: false)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = item }
            else if hovered == item { hovered = nil }
        }
        .opacity(active == nil || linked(item) ? 1 : 0.55)
        .accessibilityAddTraits(selected == item ? .isSelected : [])
    }

    private func node(_ item: MapEndpoint, width: CGFloat, center: Bool) -> some View {
        let highlighted = center || linked(item)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(spacing: 8) {
            Image(systemName: item.symbol)
                .font(.system(size: center ? 19 : 15, weight: .medium))
                .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
                .frame(width: 30, height: 32)
                .background((highlighted ? Color.accentColor : Color.secondary).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).frame(width: width, height: center ? 76 : 62)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(highlighted ? Color.accentColor : Color.primary.opacity(0.16), lineWidth: highlighted ? 2 : 1))
        .shadow(color: .black.opacity(0.06), radius: 3, y: 2)
        .contentShape(shape)
        .help(item.title + " · " + item.detail)
        .accessibilityElement(children: .combine)
    }
}
