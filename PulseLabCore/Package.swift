// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PulseLabCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v15),
        .watchOS(.v10)
    ],
    products: [
        .library(
            name: "PulseLabCore",
            targets: ["PulseLabCore"]
        ),
        .executable(
            name: "pulselab-mcp",
            targets: ["PulseLabMCP"]
        )
    ],
    targets: [
        .target(
            name: "PulseLabCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "PulseLabMCP",
            dependencies: ["PulseLabCore"]
        ),
        .testTarget(
            name: "PulseLabCoreTests",
            dependencies: ["PulseLabCore"]
        )
    ]
)
