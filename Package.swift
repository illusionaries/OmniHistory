// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WorkspaceSpotlight",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "WorkspaceSpotlightCore",
            targets: ["WorkspaceSpotlightCore"]
        ),
        .executable(
            name: "WorkspaceSpotlight",
            targets: ["WorkspaceSpotlightApp"]
        )
    ],
    targets: [
        .target(
            name: "WorkspaceSpotlightCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreSpotlight"),
                .linkedFramework("AppKit"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "WorkspaceSpotlightApp",
            dependencies: ["WorkspaceSpotlightCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreSpotlight"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "WorkspaceSpotlightCoreTests",
            dependencies: ["WorkspaceSpotlightCore"]
        )
    ]
)
