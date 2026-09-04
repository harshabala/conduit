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
        .systemLibrary(
            name: "CSQLite",
            pkgConfig: "sqlite3",
            providers: [.brew(["sqlite3"])]
        ),
        .target(
            name: "ConduitCore",
            path: "Sources/ConduitCore"
        ),
        .executableTarget(
            name: "Conduit",
            dependencies: ["ConduitCore", "CSQLite"],
            path: "Sources/Conduit",
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "ConduitTests",
            dependencies: ["ConduitCore", "Conduit"],
            path: "Tests/ConduitTests"
        )
    ]
)
