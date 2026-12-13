// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NoraGlassCore",
    products: [.library(name: "NoraGlassCore", targets: ["NoraGlassCore"])],
    targets: [
        .target(name: "NoraGlassCore"),
        .testTarget(name: "NoraGlassCoreTests", dependencies: ["NoraGlassCore"])
    ]
)
