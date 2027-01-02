// swift-tools-version:5.9
import PackageDescription

// Nothing here imports SwiftUI, and iOS-only code sits behind `#if os(iOS)`, so the tests run on macOS.
let package = Package(
    name: "RhythMuseKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "RhythMuseCore", targets: ["RhythMuseCore"]),
        .library(name: "RhythMusePersistence", targets: ["RhythMusePersistence"]),
        .library(name: "RhythMuseModules", targets: ["RhythMuseModules"]),
        .library(name: "RhythMuseImport", targets: ["RhythMuseImport"]),
        .library(name: "RhythMuseLibrary", targets: ["RhythMuseLibrary"]),
        .library(name: "RhythMusePlayback", targets: ["RhythMusePlayback"])
    ],
    targets: [
        .target(name: "RhythMuseCore"),
        .target(name: "RhythMusePersistence", dependencies: ["RhythMuseCore"]),
        .target(name: "RhythMuseModules", dependencies: ["RhythMuseCore"]),
        .target(name: "RhythMuseImport", dependencies: ["RhythMuseCore"]),
        .target(name: "RhythMuseLibrary", dependencies: ["RhythMuseCore", "RhythMusePersistence"]),
        .target(name: "RhythMusePlayback"),
        .testTarget(name: "CoreTests", dependencies: ["RhythMuseCore"]),
        .testTarget(name: "PersistenceTests", dependencies: ["RhythMusePersistence", "RhythMuseCore"]),
        .testTarget(name: "ModulesTests", dependencies: ["RhythMuseModules", "RhythMuseCore"]),
        .testTarget(name: "ImportTests", dependencies: ["RhythMuseImport", "RhythMuseCore"]),
        .testTarget(name: "LibraryTests", dependencies: ["RhythMuseLibrary", "RhythMuseCore"]),
        .testTarget(name: "PlaybackTests", dependencies: ["RhythMusePlayback"])
    ]
)
