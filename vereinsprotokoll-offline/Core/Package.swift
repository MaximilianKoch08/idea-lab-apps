// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VereinsprotokollCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "VereinsprotokollCore", targets: ["VereinsprotokollCore"])],
    targets: [
        .target(name: "VereinsprotokollCore"),
        .testTarget(name: "VereinsprotokollCoreTests", dependencies: ["VereinsprotokollCore"]),
    ]
)
