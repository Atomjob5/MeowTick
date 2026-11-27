// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeowTickShared",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(
            name: "MeowTickShared",
            targets: ["MeowTickShared"]
        )
    ],
    targets: [
        .target(
            name: "MeowTickShared",
            path: "Shared",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "MeowTickSharedTests",
            dependencies: ["MeowTickShared"],
            path: "Tests/MeowTickSharedTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
