// swift-tools-version:5.9
// SPDX-License-Identifier: MIT
import PackageDescription

let package = Package(
    name: "NanoFlickCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "NanoFlickCore", targets: ["NanoFlickCore"])],
    targets: [
        .target(name: "NanoFlickCore"),
        .testTarget(name: "NanoFlickCoreTests", dependencies: ["NanoFlickCore"]),
    ]
)
