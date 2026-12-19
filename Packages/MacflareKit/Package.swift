// swift-tools-version: 6.0
// Created by Peter C. Allport
import PackageDescription

let package = Package(
    name: "MacflareKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [.library(name: "MacflareKit", targets: ["MacflareKit"])],
    dependencies: [
        .package(url: "https://github.com/krzysztofzablocki/Inject.git", exact: "1.5.2"),
    ],
    targets: [
        .target(name: "MacflareKit", dependencies: [.product(name: "Inject", package: "Inject")],
                resources: [.process("Resources")]),
        .testTarget(name: "MacflareKitTests", dependencies: ["MacflareKit"]),
    ]
)
