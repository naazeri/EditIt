// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "EditItCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "EditItCore", targets: ["EditItCore"]),
    ],
    targets: [
        .target(name: "EditItCore"),
        .testTarget(
            name: "EditItCoreTests",
            dependencies: ["EditItCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
