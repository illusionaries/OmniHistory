// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OmniHistory",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "OmniHistoryCore",
            targets: ["OmniHistoryCore"]
        ),
        .executable(
            name: "OmniHistory",
            targets: ["OmniHistoryApp"]
        )
    ],
    targets: [
        .target(
            name: "OmniHistoryCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreSpotlight"),
                .linkedFramework("AppKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "OmniHistoryApp",
            dependencies: ["OmniHistoryCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreSpotlight"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "OmniHistoryCoreTests",
            dependencies: ["OmniHistoryCore"]
        )
    ]
)
