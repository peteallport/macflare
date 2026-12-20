// swift-tools-version: 6.0
// Created by Peter C. Allport
import PackageDescription

let package = Package(
    name: "MacflareKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [.library(name: "MacflareKit", targets: ["MacflareKit"])],
    targets: [
        .target(name: "MacflareKit", resources: [.process("Resources")]),
        .testTarget(name: "MacflareKitTests", dependencies: ["MacflareKit"]),
    ]
)
