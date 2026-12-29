// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Vetro",
    platforms: [
        .macOS("27.0"),
        .iOS("27.0")
    ],
    products: [
        .library(name: "CryptoNoise", targets: ["CryptoNoise"]),
        .library(name: "CoreProtocol", targets: ["CoreProtocol"]),
        .library(name: "RateControl", targets: ["RateControl"]),
        .library(name: "TransportCore", targets: ["TransportCore"]),
        .library(name: "NetworkAdapters", targets: ["NetworkAdapters"]),
        .library(name: "CapturePipeline", targets: ["CapturePipeline"]),
        .library(name: "InputEngine", targets: ["InputEngine"]),
        .library(name: "AccessibilityReader", targets: ["AccessibilityReader"]),
        .library(name: "AgentHook", targets: ["AgentHook"]),
        .library(name: "AskEngine", targets: ["AskEngine"]),
        .library(name: "AskModelApple", targets: ["AskModelApple"]),
        .library(name: "Commander", targets: ["Commander"]),
        .library(name: "VirtualDisplayRuntime", targets: ["VirtualDisplayRuntime"]),
        .executable(name: "VetroFuzz", targets: ["VetroFuzz"])
    ],
    targets: [
        .target(
            name: "CryptoNoise",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "CoreProtocol",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "RateControl",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "TransportCore",
            dependencies: ["CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "NetworkAdapters",
            dependencies: ["CryptoNoise", "CoreProtocol", "TransportCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "CapturePipeline",
            dependencies: ["CoreProtocol", "RateControl", "InputEngine"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "InputEngine",
            dependencies: ["CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "AccessibilityReader",
            dependencies: ["CoreProtocol", "AskEngine"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "AskEngine",
            dependencies: ["CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "AskModelApple",
            dependencies: ["AskEngine"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "Commander",
            dependencies: ["CoreProtocol", "AskEngine"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "AgentHook",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "VirtualDisplaySPI",
            linkerSettings: [
                .linkedFramework("CoreGraphics", .when(platforms: [.macOS]))
            ]
        ),
        .target(
            name: "VirtualDisplayRuntime",
            dependencies: [
                "CoreProtocol",
                "CapturePipeline",
                .target(name: "VirtualDisplaySPI", condition: .when(platforms: [.macOS]))
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "VetroDisplayProbe",
            dependencies: ["VirtualDisplayRuntime", "CapturePipeline", "CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "VetroFuzz",
            dependencies: ["CryptoNoise", "CoreProtocol", "RateControl", "TransportCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CryptoNoiseTests",
            dependencies: ["CryptoNoise"],
            resources: [
                .copy("Resources/cacophony-ik-vectors.json")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CoreProtocolTests",
            dependencies: ["CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "RateControlTests",
            dependencies: ["RateControl"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "TransportCoreTests",
            dependencies: ["TransportCore", "CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "NetworkAdaptersTests",
            dependencies: [
                "NetworkAdapters",
                "CryptoNoise",
                "CoreProtocol",
                "TransportCore",
                "RateControl",
                "CapturePipeline",
                "InputEngine"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CapturePipelineTests",
            dependencies: ["CapturePipeline", "CoreProtocol", "RateControl", "InputEngine"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "InputEngineTests",
            dependencies: ["InputEngine", "CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "AccessibilityReaderTests",
            dependencies: ["AccessibilityReader", "AskEngine", "Commander", "CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "AskEngineTests",
            dependencies: ["AskEngine", "AskModelApple", "CoreProtocol"],
            resources: [
                .copy("Resources/ask-samples.txt"),
                .copy("Resources/ask-samples-unseen.txt"),
                .copy("Resources/ask-samples-desktop.txt"),
                .copy("Resources/ask-samples-spoken.txt")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CommanderTests",
            dependencies: ["Commander", "AskEngine", "AskModelApple", "CoreProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "AgentHookTests",
            dependencies: ["AgentHook"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "VirtualDisplayRuntimeTests",
            dependencies: ["VirtualDisplayRuntime", "CapturePipeline", "CoreProtocol", "VetroDisplayProbe"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
