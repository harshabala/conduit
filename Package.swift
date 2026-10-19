// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Conduit",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Conduit", targets: ["Conduit"]),
        .library(name: "ConduitCore", targets: ["ConduitCore"])
    ],
    targets: [
        .target(
            name: "ConduitCore",
            path: "Sources/ConduitCore"
        ),
        .executableTarget(
            name: "Conduit",
            dependencies: ["ConduitCore"],
            path: "Sources/Conduit",
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "ConduitTests",
            dependencies: ["Conduit", "ConduitCore"],
            path: "Tests/ConduitTests"
        )
    ]
)
