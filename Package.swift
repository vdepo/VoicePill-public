// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VoicePill",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "VoicePill", targets: ["VoicePill"])
    ],
    dependencies: [
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            from: "0.18.5",
            traits: []
        ),
        .package(
            url: "https://github.com/argmaxinc/WhisperKit.git",
            from: "0.9.0"
        )
    ],
    targets: [
        .target(
            name: "VoicePillObjC",
            path: "Sources/VoicePillObjC",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "VoicePill",
            dependencies: [
                "VoicePillObjC",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "WhisperKit", package: "WhisperKit")
            ],
            path: "Sources/VoicePill",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "VoicePillTests",
            dependencies: [
                "VoicePill",
                "VoicePillObjC"
            ],
            path: "Tests/VoicePillTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
