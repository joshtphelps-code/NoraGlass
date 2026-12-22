// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NoraNativeCore",
    products: [.library(name: "NoraNativeCore", targets: ["NoraNativeCore"])],
    targets: [
        .target(name: "NoraNativeCore"),
        .testTarget(name: "NoraNativeCoreTests", dependencies: ["NoraNativeCore"])
    ]
)
