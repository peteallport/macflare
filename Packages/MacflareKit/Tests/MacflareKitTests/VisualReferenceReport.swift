//
//  VisualReferenceReport.swift
//  macflareTests
//
//  Created by Peter C. Allport on 12/17/26.
//

import AppKit
import Testing

/// Only approved images are read from the baseline tree. Every test emits reviewable candidates separately.
@MainActor
struct VisualReferenceReport {
    let directory: URL
    private let baseline: URL?
    private let requireBaselines: Bool

    init(destination: URL? = nil) throws {
        let environment = ProcessInfo.processInfo.environment
        directory = destination ?? environment["MACFLARE_REPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appending(path: "Macflare-\(UUID().uuidString)")
        baseline = environment["MACFLARE_BASELINE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        requireBaselines = environment["MACFLARE_REQUIRE_BASELINES"] == "1"
        if let baseline {
            try #require(Self.separateTrees(directory, baseline), "Use separate directories for approved references and reports.")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func separateTrees(_ lhs: URL, _ rhs: URL) -> Bool {
        let first = lhs.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let second = rhs.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return !first.starts(with: second) && !second.starts(with: first)
    }

    func compare(_ actual: CGImage, name: String) throws {
        try #require(!name.contains("/") && name.hasSuffix(".png"))
        let image = NSBitmapImageRep(cgImage: actual)
        let data = try #require(image.representation(using: .png, properties: [:]))
        try data.write(to: directory.appending(path: name), options: .atomic)
        let pixels = try Self.pixels(actual)
        var colors = Set<UInt8>()
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            colors.insert(pixels[offset])
            if colors.count > 4 { break }
        }
        #expect(colors.count > 4, "Blank or incomplete render: \(name)")
        guard let url = baseline?.appending(path: name), FileManager.default.fileExists(atPath: url.path) else {
            if requireBaselines { Issue.record("Missing approved reference: \(name)") }
            print("No approved visual reference for \(name)")
            return
        }
        let reference = try #require(NSBitmapImageRep(data: Data(contentsOf: url))?.cgImage)
        try #require(reference.width == actual.width && reference.height == actual.height, "Size changed: \(name)")
        let expected = try Self.pixels(reference)
        if pixels == expected { return }
        var changes = [Int]()
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            if abs(Int(pixels[offset]) - Int(expected[offset])) > 32 ||
                abs(Int(pixels[offset + 1]) - Int(expected[offset + 1])) > 32 ||
                abs(Int(pixels[offset + 2]) - Int(expected[offset + 2])) > 32 {
                changes.append(offset)
            }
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
            try difference.write(to: directory.appending(path: "difference-" + name))
        }
        #expect(changes.count <= actual.width * actual.height / 1000, "Visual drift: \(name)")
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
}
