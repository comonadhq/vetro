// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "VetroTailnet",
    platforms: [
        .macOS(.v26),
        .iOS(.v26)
    ],
    products: [
        .library(name: "VetroTailnet", targets: ["VetroTailnet"])
    ],
    targets: [
        .binaryTarget(
            name: "VetroTailnetGo",
            path: "build/VetroTailnetGo.xcframework"
        ),
        .target(
            name: "VetroTailnet",
            dependencies: ["VetroTailnetGo"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "VetroTailnetTests",
            dependencies: ["VetroTailnet"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
