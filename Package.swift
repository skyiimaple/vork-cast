// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vorkcast",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "VorkcastCore",
            targets: ["VorkcastCore"]
        ),
        .executable(
            name: "Vorkcast",
            targets: ["Vorkcast"]
        )
    ],
    targets: [
        .target(
            name: "VorkcastCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "Vorkcast",
            dependencies: ["VorkcastCore"]
        ),
        .testTarget(
            name: "VorkcastCoreTests",
            dependencies: ["VorkcastCore"]
        )
    ],
    swiftLanguageModes: [.v5]
)
