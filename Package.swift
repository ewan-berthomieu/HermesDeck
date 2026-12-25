// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HermesDeck",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "HermesDeckCore", targets: ["HermesDeckCore"]),
        .executable(name: "HermesDeck", targets: ["HermesDeck"]),
    ],
    targets: [
        .target(
            name: "HermesDeckCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .executableTarget(
            name: "HermesDeck",
            dependencies: ["HermesDeckCore"],
            resources: [
                .process("Resources"),
            ],
            linkerSettings: [
                .linkedFramework("Cocoa"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "HermesDeckCoreTests",
            dependencies: ["HermesDeckCore"]
        ),
    ]
)
