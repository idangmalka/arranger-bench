// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ArrangerBench",
    platforms: [.macOS(.v14)],
    products: [.library(name: "BenchCore", targets: ["BenchCore"])],
    targets: [
        .target(name: "BenchCore"),
        .executableTarget(name: "ArrangerBench", dependencies: ["BenchCore"]),
        .testTarget(name: "AppTests", dependencies: ["ArrangerBench", "BenchCore"]),
        .testTarget(name: "BenchCoreTests", dependencies: ["BenchCore"]),
    ]
)
