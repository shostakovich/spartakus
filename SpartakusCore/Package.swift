// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpartakusCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "SpartakusCore", targets: ["SpartakusCore"]),
    ],
    targets: [
        .target(name: "SpartakusCore"),
        .testTarget(name: "SpartakusCoreTests", dependencies: ["SpartakusCore"]),
    ]
)
