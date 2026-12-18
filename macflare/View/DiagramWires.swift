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

    init(_ map: ResourceMap, input: Bool, layout: DiagramLayout) {
        self.input = input
        items = input ? map.inputs : map.outputs
        // Tunnel ingress rules appear in order before any private routes.
        let paired = !input && map.outputs.first?.pair != nil && map.inputs.first?.pair == map.outputs.first?.pair
        rows = paired ? map.inputs.count : items.count
        visible = layout.visible(count: items.count, rows: rows)
    }
}

extension MapEndpoint {
    func linked(to active: MapEndpoint?) -> Bool {
        self == active || (pair != nil && pair == active?.pair)
    }
}

struct DiagramWires: View {
    let layout: DiagramLayout
    let columns: [DiagramColumn]
    let active: MapEndpoint?

    var body: some View {
        Canvas { context, size in
            let spacing = layout.gridSpacing
            let center = layout.center
            var dots = Path()
            for x in stride(from: center.x.truncatingRemainder(dividingBy: spacing), to: size.width, by: spacing) {
                for y in stride(from: center.y.truncatingRemainder(dividingBy: spacing), to: size.height, by: spacing) {
                    dots.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6))
                }
            }
            context.fill(dots, with: .color(.primary.opacity(0.17)))
            if layout.overview {
                drawThumbnail(at: center, color: .accentColor, in: &context)
            }
            for column in columns where !column.items.isEmpty {
                draw(column, in: &context, highlight: false)
                if active != nil { draw(column, in: &context, highlight: true) }
            }
        }
    }

    // At a full-map scale, thousands of individual glass controls can be smaller than a pixel.
    private func drawThumbnail(at point: CGPoint, color: Color, in context: inout GraphicsContext) {
        let width = layout.card * layout.zoom
        let height = 62 * layout.zoom
        let rect = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        context.fill(Path(roundedRect: rect, cornerRadius: height / 5), with: .color(color))
    }

    private func draw(_ column: DiagramColumn, in context: inout GraphicsContext, highlight: Bool) {
        let scale = layout.zoom
        let half = layout.card / 2 * scale
        let ink = GraphicsContext.Shading.color(highlight ? .accentColor : .secondary.opacity(active == nil ? 0.72 : 0.21))
        var line = Path()
        var markers = Path()
        func connect(from source: CGPoint, to target: CGPoint) {
            let start = CGPoint(x: source.x + half, y: source.y)
            let end = CGPoint(x: target.x - half - 5 * scale, y: target.y)
            let mid = (source.x + target.x) / 2
            let radius = min(10 * scale, abs(end.y - start.y) / 2)
            line.move(to: CGPoint(x: start.x + 5 * scale, y: start.y))
            if radius > 0 {
                let a = CGPoint(x: mid, y: start.y)
                let b = CGPoint(x: mid, y: end.y)
                line.addArc(tangent1End: a, tangent2End: b, radius: radius)
                line.addArc(tangent1End: b, tangent2End: end, radius: radius)
            }
            line.addLine(to: CGPoint(x: end.x - 5 * scale, y: end.y))
            let r = 3 * scale
            // Draw the port just outside the glass so it stays fully visible.
            markers.addEllipse(in: CGRect(x: start.x, y: start.y - r, width: 2 * r, height: 2 * r))
            markers.move(to: end)
            markers.addLine(to: CGPoint(x: end.x - 7 * scale, y: end.y - 4 * scale))
            markers.addLine(to: CGPoint(x: end.x - 7 * scale, y: end.y + 4 * scale))
            markers.closeSubpath()
        }
        func branch(_ index: Int) {
            let point = layout.position(index, rows: column.rows, input: column.input)
            if layout.overview {
                drawThumbnail(at: point, color: highlight ? .accentColor : .secondary, in: &context)
            }
            if column.input { connect(from: point, to: layout.center) }
            else { connect(from: layout.center, to: point) }
        }
        for index in column.visible where !highlight || column.items[index].linked(to: active) {
            branch(index)
        }
        // Continue the shared trunk beyond the viewport without drawing every hidden branch.
        if !highlight {
            if column.visible.lowerBound > 0 { branch(0) }
            if column.visible.upperBound < column.items.count { branch(column.items.count - 1) }
        }
        context.stroke(line, with: ink, style: StrokeStyle(lineWidth: max(1, (highlight ? 2.3 : 1.4) * scale), lineCap: .round))
        context.fill(markers, with: ink)
    }
}
