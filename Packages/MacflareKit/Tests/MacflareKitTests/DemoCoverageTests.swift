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
    @Test func visualReferences() throws {
        let report = try VisualReferenceReport()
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
                    try report.compare(actual, name: name)
                }
            }
        }
    }

    /// Collect unthresholded samples until each runner has enough history to set budgets.
    @Test func resourceTimings() throws {
        let clock = ContinuousClock()
        let report = try VisualReferenceReport()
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
        try encoder.encode(measurements).write(to: report.directory.appending(path: "demo-timings.json"), options: .atomic)
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }
}
