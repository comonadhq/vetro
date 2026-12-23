// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "VetroTailnet",
    platforms: [
        .macOS("27.0"),
        .iOS("27.0")
    ],
    products: [
        .library(name: "VetroTailnet", targets: ["VetroTailnet"])
    ],
    dependencies: [
        .package(name: "Vetro", path: "../..")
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
        .target(
            name: "TailnetLive",
            dependencies: [
                "VetroTailnet",
                .product(name: "NetworkAdapters", package: "Vetro"),
                .product(name: "TransportCore", package: "Vetro")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "VetroTailnetTests",
            dependencies: [
                "VetroTailnet",
                "TailnetLive",
                .product(name: "CoreProtocol", package: "Vetro"),
                .product(name: "CryptoNoise", package: "Vetro"),
                .product(name: "NetworkAdapters", package: "Vetro"),
                .product(name: "TransportCore", package: "Vetro")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
