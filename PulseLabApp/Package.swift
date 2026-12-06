// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PulseLabApp",
    platforms: [
        .macOS(.v15),
        .iOS(.v17)
    ],
    dependencies: [
        .package(path: "../PulseLabCore")
    ],
    targets: [
        .executableTarget(
            name: "PulseLabApp",
            dependencies: [
                .product(name: "PulseLabCore", package: "PulseLabCore")
            ],
            path: "Sources"
        )
    ]
)
