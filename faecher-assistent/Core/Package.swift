// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FaecherCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "FaecherCore", targets: ["FaecherCore"])],
    targets: [
        .target(name: "FaecherCore"),
        .testTarget(name: "FaecherCoreTests", dependencies: ["FaecherCore"]),
    ]
)
