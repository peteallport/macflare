//
//  DiagramLayout.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// The origin of the map is the center of the focused resource. Pan is in screen points.
struct DiagramCamera: Equatable {
    var zoom: CGFloat
    var pan: CGSize = .zero

    mutating func move(by delta: CGSize) {
        pan.width += delta.width
        pan.height += delta.height
    }

    mutating func scale(to value: CGFloat, around anchor: CGPoint, minimum: CGFloat) {
        let next = min(3, max(minimum, value))
        let ratio = next / zoom
        pan.width = anchor.x - (anchor.x - pan.width) * ratio
        pan.height = anchor.y - (anchor.y - pan.height) * ratio
        zoom = next
    }
}

struct DiagramLayout {
    static let pitch: CGFloat = 86
    let viewport: CGSize
    let width: CGFloat
    let card: CGFloat
    let fit: CGFloat
    let camera: DiagramCamera

    init(size: CGSize, rows: Int, camera: DiagramCamera?) {
        viewport = size
        // Leave clearance for the floating controls when fitting the diagram.
        let available = max(1, size.height - 60)
        width = max(590, size.width / 1.25)
        card = min(238, width * 0.265)
        let height = max(154, CGFloat(rows) * Self.pitch + 20)
        fit = min(max(1, size.width) / width, available / height)
        // Large maps open at a readable scale. Fit can still show the whole map.
        self.camera = camera ?? DiagramCamera(zoom: max(0.875, fit))
    }

    var overview: Bool { zoom < 0.25 }
    var minimum: CGFloat { min(0.5, fit) }
    var zoom: CGFloat { camera.zoom }
    var origin: CGPoint { CGPoint(x: viewport.width / 2, y: (viewport.height - 60) / 2) }
    var center: CGPoint { CGPoint(x: origin.x + camera.pan.width, y: origin.y + camera.pan.height) }
    var column: CGFloat { (width / 2 - 16 - card / 2) * zoom }

    func position(_ index: Int, rows: Int, input: Bool) -> CGPoint {
        let offset = CGFloat(index) - CGFloat(rows - 1) / 2
        return CGPoint(x: center.x + (input ? -column : column), y: center.y + offset * Self.pitch * zoom)
    }

    /// Only instantiate cards near the viewport, even for zones with thousands of records.
    func visible(count: Int, rows: Int) -> Range<Int> {
        let first = position(0, rows: rows, input: true).y
        let step = Self.pitch * zoom
        let start = Int(floor(-first / step))
        let end = Int(ceil((viewport.height - first) / step)) + 1
        return min(count, max(0, start)) ..< max(0, min(count, end))
    }

    var gridSpacing: CGFloat {
        var spacing = 19 * zoom
        while spacing < 14 { spacing *= 2 }
        while spacing > 28 { spacing /= 2 }
        return spacing
    }
}

/// Only wheel events are handled here. Clicks, drags, and magnification belong to SwiftUI.
struct DiagramWheel: NSViewRepresentable {
    var scroll: (CGSize, CGPoint, Bool) -> Void

    final class WheelView: NSView {
        var scroll: ((CGSize, CGPoint, Bool) -> Void)?
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }

        override func scrollWheel(with event: NSEvent) {
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 16
            let delta = CGSize(width: event.scrollingDeltaX * factor, height: event.scrollingDeltaY * factor)
            scroll?(delta, convert(event.locationInWindow, from: nil), event.modifierFlags.contains(.command))
        }
    }

    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ view: WheelView, context: Context) { view.scroll = scroll }
}
