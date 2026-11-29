// swift-tools-version: 6.0
import PackageDescription

/// The app's local database: SQLite through GRDB. Kept apart from SpartakusCore, which stays free of dependencies.
let package = Package(
    name: "SpartakusStore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "SpartakusStore", targets: ["SpartakusStore"]),
    ],
    dependencies: [
        .package(path: "../SpartakusCore"),
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
    ],
    targets: [
        .target(name: "SpartakusStore", dependencies: [
            "SpartakusCore",
            .product(name: "GRDB", package: "GRDB.swift"),
        ]),
        .testTarget(name: "SpartakusStoreTests", dependencies: ["SpartakusStore"]),
    ]
)
