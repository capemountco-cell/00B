// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BenterCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "BenterCore", targets: ["BenterCore"])],
    targets: [
        .target(name: "BenterCore"),
        .testTarget(name: "BenterCoreTests", dependencies: ["BenterCore"]),
    ]
)
