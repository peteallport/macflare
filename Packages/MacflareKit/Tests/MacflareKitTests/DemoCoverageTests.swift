//
//  DemoCoverageTests.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import AppKit
import SwiftUI
import Testing
@testable import MacflareKit

/// Render actual SwiftUI controls with deterministic inputs, without creating a window.
/// The baseline directory is read-only. Review generated PNGs before promoting references.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MACFLARE_FULL_COVERAGE"] == "1"))
struct DemoCoverageTests {
    private let environment = ProcessInfo.processInfo.environment

    private func directory() throws -> URL {
        let root = environment["MACFLARE_REPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appending(path: "Macflare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let baseline = environment["MACFLARE_BASELINE_DIR"] {
            let reference = URL(fileURLWithPath: baseline, isDirectory: true)
            try #require(reference.resolvingSymlinksInPath().standardizedFileURL.path != root.resolvingSymlinksInPath().standardizedFileURL.path,
                         "Visual reports and approved references require separate directories.")
        }
        return root
    }

    @Test func visualReferences() throws {
        let report = try directory()
        let rows = DemoEnvironment.sample().resources
        let system = ProcessInfo.processInfo.operatingSystemVersion
        for scheme in [ColorScheme.light, .dark] {
            for width in [155, 194, 360] {
                for selected in [false, true] {
                    let variation = selected ? "selected" : "all"
                    let name = "macOS\(system.majorVersion)-sidebar-\(width)-\(scheme)-\(variation).png"
                    let view = SidebarTags(rows: rows, tokens: .constant(selected ? [.value("staging")] : []))
                        .padding(8)
                        .frame(width: CGFloat(width), alignment: .topLeading)
                        .background(scheme == .light ? Color.white : Color.black)
                        .environment(\.colorScheme, scheme)
                        .environment(\.locale, Locale(identifier: "en_US"))
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 1
                    let actual = try #require(renderer.cgImage)
                    let image = NSBitmapImageRep(cgImage: actual)
                    let data = try #require(image.representation(using: .png, properties: [:]))
                    try data.write(to: report.appending(path: name), options: .atomic)
                    let pixels = try Self.pixels(actual)
                    let red = stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
                    #expect(Set(red).count > 4, "Blank or incomplete render: \(name)")
                    guard let path = environment["MACFLARE_BASELINE_DIR"] else { continue }
                    let url = URL(fileURLWithPath: path).appending(path: name)
                    guard FileManager.default.fileExists(atPath: url.path) else {
                        print("No approved visual reference for \(name)")
                        continue
                    }
                    let reference = try #require(NSBitmapImageRep(data: Data(contentsOf: url))?.cgImage)
                    try #require(reference.width == actual.width && reference.height == actual.height, "Size changed: \(name)")
                    let expected = try Self.pixels(reference)
                    let changes = stride(from: 0, to: pixels.count, by: 4).filter { offset in
                        (offset ..< offset + 3).contains { abs(Int(pixels[$0]) - Int(expected[$0])) > 32 }
                    }
                    if !changes.isEmpty {
                        var mask = pixels
                        for offset in changes {
                            mask[offset] = 255
                            mask[offset + 1] = 0
                            mask[offset + 2] = 128
                        }
                        let difference = try Self.context(image: actual, bytes: &mask) { context in
                            let output = try #require(context.makeImage())
                            return try #require(NSBitmapImageRep(cgImage: output).representation(using: .png, properties: [:]))
                        }
                        try difference.write(to: report.appending(path: "difference-" + name))
                    }
                    #expect(changes.count <= actual.width * actual.height / 1000, "Visual drift: \(name)")
                }
            }
        }
    }

    private static func context<Output>(image: CGImage, bytes: inout [UInt8],
                                        _ body: (CGContext) throws -> Output) throws -> Output {
        try bytes.withUnsafeMutableBytes { buffer in
            let color = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                                 bitsPerComponent: 8, bytesPerRow: 4 * image.width, space: color,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try body(context)
        }
    }

    private static func pixels(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4 * image.width * image.height)
        try context(image: image, bytes: &bytes) { context in
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    /// Collect unthresholded samples until each runner has enough history to set budgets.
    @Test func resourceTimings() throws {
        let clock = ContinuousClock()
        let report = try directory()
        var measurements = [[String: Double]]()
        for count in [100, 1_000, 10_000, 100_000, 500_000] {
            try autoreleasepool {
                let start = clock.now
                let sample = DemoEnvironment.sample(count: count)
                let generated = clock.now
                let query = ResourceQuery("", tokens: [.type("dns_record")])
                let matches = sample.resources.filter { query.matches($0, domain: "") }
                let filtered = clock.now
                let sorted = matches.sorted(by: Resource.ordered)
                let ordered = clock.now
                let edits = TagOperation(key: "project", value: "benchmark").changes(for: sorted)
                let prepared = clock.now
                try #require(sample.resources.count == count)
                #expect(!edits.isEmpty && edits.count == matches.count)
                measurements.append([
                    "count": Double(count),
                    "generateMS": Self.milliseconds(generated - start),
                    "filterMS": Self.milliseconds(filtered - generated),
                    "sortMS": Self.milliseconds(ordered - filtered),
                    "tagPreviewMS": Self.milliseconds(prepared - ordered),
                ])
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(measurements).write(to: report.appending(path: "demo-timings.json"), options: .atomic)
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }
}
