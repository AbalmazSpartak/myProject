// swift-tools-version: 6.0
import PackageDescription

// Копия FluidAudio 0.18.5 (https://github.com/FluidInference/FluidAudio, Apache 2.0) с правками LexiStream:
// Kokoro без видеоядра — читает и при заблокированном экране. Без CLI и тестов; правки помечены «LexiStream:»,
// список — в LEXISTREAM.md.
let package = Package(
    name: "FluidAudio",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
        .visionOS(.v2),
        .tvOS(.v17),
    ],
    products: [
        .library(name: "FluidAudio", targets: ["FluidAudio"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "FluidAudio",
            dependencies: [
                "FastClusterWrapper",
                "MachTaskSelfWrapper",
                .target(name: "NemoTextProcessing", condition: .when(platforms: [.macOS, .iOS, .macCatalyst])),
                "LuxTtsG2pResources",
            ],
            path: "Sources/FluidAudio",
            exclude: ["ASR/Parakeet/Unified/benchmark.md"],
            swiftSettings: [
                // В оригинале Package@swift-6.2.swift делает их отключаемыми; нам нужен TTS (Kokoro)
                .define("TTS"),
                .define("Diarizer"),
            ]
        ),
        .target(
            name: "LuxTtsG2pResources",
            path: "Sources/LuxTtsG2pResources",
            resources: [
                .process("Resources")
            ]
        ),
        .binaryTarget(
            name: "NemoTextProcessing",
            url:
                "https://github.com/FluidInference/text-processing-rs/releases/download/v0.3.4/NemoTextProcessing.xcframework.zip",
            checksum: "fdfebc5ce0938624435aa217d5425394f0b946cc0dd47bd01b66917e671be851"
        ),
        .target(name: "FastClusterWrapper", path: "Sources/FastClusterWrapper", publicHeadersPath: "include"),
        .target(name: "MachTaskSelfWrapper", path: "Sources/MachTaskSelfWrapper", publicHeadersPath: "include"),
    ],
    cxxLanguageStandard: .cxx17
)
