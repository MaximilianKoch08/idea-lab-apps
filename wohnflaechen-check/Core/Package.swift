// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WohnflaecheCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "WohnflaecheCore", targets: ["WohnflaecheCore"])],
    targets: [
        .target(name: "WohnflaecheCore"),
        .testTarget(name: "WohnflaecheCoreTests", dependencies: ["WohnflaecheCore"]),
    ]
)
