// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PrueferCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PrueferCore", targets: ["PrueferCore"])],
    targets: [
        .target(name: "PrueferCore", resources: [.copy("Cases")]),
        .testTarget(name: "PrueferCoreTests", dependencies: ["PrueferCore"], resources: [.copy("Fixtures")]),
    ]
)
