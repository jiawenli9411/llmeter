// swift-tools-version: 5.9
import PackageDescription

// Modular monolith with light layering. Target boundaries enforce the
// dependency direction: Presentation -> Domain <- Data, and the app
// executable is the composition root. See docs/ARCHITECTURE.md.
let package = Package(
    name: "LLMeter",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LLMeter", targets: ["LLMeter"]),
        .library(name: "LLMeterDomain", targets: ["LLMeterDomain"]),
        .library(name: "LLMeterData", targets: ["LLMeterData"]),
        .library(name: "LLMeterPresentation", targets: ["LLMeterPresentation"])
    ],
    targets: [
        // Pure models, rules and contracts. No I/O, no UI.
        .target(
            name: "LLMeterDomain"
        ),
        // The only I/O layer: provider slices, archive, settings.
        .target(
            name: "LLMeterData",
            dependencies: ["LLMeterDomain", "CSQLite3"],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        // SwiftUI views and view models. Depends on Domain only;
        // it cannot import the Data layer.
        .target(
            name: "LLMeterPresentation",
            dependencies: ["LLMeterDomain"]
        ),
        // Composition root.
        .executableTarget(
            name: "LLMeter",
            dependencies: ["LLMeterDomain", "LLMeterData", "LLMeterPresentation"]
        ),
        .systemLibrary(
            name: "CSQLite3",
            path: "Sources/CSQLite3"
        ),
        .testTarget(
            name: "LLMeterDomainTests",
            dependencies: ["LLMeterDomain"]
        ),
        .testTarget(
            name: "LLMeterDataTests",
            // CSQLite3 lets tests build fixture databases (e.g. a
            // CC Switch cc-switch.db) in temp directories.
            dependencies: ["LLMeterData", "LLMeterDomain", "CSQLite3"]
        )
    ]
)
