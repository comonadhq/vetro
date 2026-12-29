// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VetroLocalModel",
    platforms: [.macOS("27.0")],
    products: [.library(name: "VetroLocalModel", targets: ["VetroLocalModel"])],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13368/llama-b13368-xcframework.zip",
            checksum: "00ecc2c07b9f3c8fbbc428015e11757b431eec126ef8761b5f67dc18fa40fef6"
        ),
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-b5907-xcframework.zip",
            checksum: "2482ad38f3c8f25a0521d284c9ad3e5838aaa812f57c936f32624b9b7b1bc36c"
        ),
        .target(name: "SpeechRuntime", dependencies: ["whisper"]),
        .target(name: "VetroLocalModel", dependencies: ["llama", "SpeechRuntime"]),
        .testTarget(name: "VetroLocalModelTests", dependencies: ["VetroLocalModel"])
    ],
    swiftLanguageModes: [.v6]
)
