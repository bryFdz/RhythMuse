// swift-tools-version:5.9
import PackageDescription

// Pure logic only: nothing here may import SwiftUI or UIKit, so the tests run on macOS.
let package = Package(
    name: "RhythMuseKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "RhythMuseCore", targets: ["RhythMuseCore"]),
        .library(name: "RhythMusePersistence", targets: ["RhythMusePersistence"]),
        .library(name: "RhythMuseModules", targets: ["RhythMuseModules"])
    ],
    targets: [
        .target(name: "RhythMuseCore"),
        .target(name: "RhythMusePersistence", dependencies: ["RhythMuseCore"]),
        .target(name: "RhythMuseModules", dependencies: ["RhythMuseCore"]),
        .testTarget(name: "CoreTests", dependencies: ["RhythMuseCore"]),
        .testTarget(name: "PersistenceTests", dependencies: ["RhythMusePersistence", "RhythMuseCore"]),
        .testTarget(name: "ModulesTests", dependencies: ["RhythMuseModules", "RhythMuseCore"])
    ]
)
