// swift-tools-version:5.9
// SPDX-License-Identifier: MIT
import PackageDescription

let package = Package(
    name: "NanoEngine",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "NanoEngine", targets: ["NanoEngine"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        // エンジン本体は build.sh が作り、アプリをリンクするときに渡す
        .target(name: "CNano"),
        .target(name: "NanoEngine", dependencies: ["CNano", .product(name: "NanoFlickCore", package: "Core")]),
        // PC で本物のモデルを使って確かめる道具 (tools/try.sh)
        .executableTarget(name: "try-nano", dependencies: ["NanoEngine", .product(name: "NanoFlickCore", package: "Core")]),
    ]
)
