// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StrainCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "StrainCore", targets: ["StrainCore"]),
    ],
    targets: [
        .target(name: "StrainCore"),
        .testTarget(name: "StrainCoreTests", dependencies: ["StrainCore"]),
    ]
)
