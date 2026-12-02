// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioSpike",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../Packages/SpeakerCore"),
    ],
    targets: [
        .executableTarget(
            name: "AudioSpike",
            dependencies: [
                .product(name: "SpeakerCore", package: "SpeakerCore"),
                .product(name: "SpeakerAudio", package: "SpeakerCore"),
            ]
        ),
    ]
)
