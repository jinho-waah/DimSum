// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DimSum",
    platforms: [.macOS(.v14)],
    products: [.library(name: "DisplayCore", targets: ["DisplayCore"])],
    targets: [
        .target(name: "VirtualDisplay", linkerSettings: [.linkedFramework("CoreGraphics")]),
        .target(name: "DisplayCore", dependencies: ["VirtualDisplay"]),
        .executableTarget(name: "DimSum", dependencies: ["DisplayCore"]),
        .testTarget(name: "DisplayCoreTests", dependencies: ["DisplayCore"]),
        .testTarget(name: "DimSumTests", dependencies: ["DimSum"]),
    ]
)
