// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ArrangerBench",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "BenchCore"),
        .executableTarget(name: "ArrangerBench", dependencies: ["BenchCore"]),
        .testTarget(name: "BenchCoreTests", dependencies: ["BenchCore"]),
    ]
)
