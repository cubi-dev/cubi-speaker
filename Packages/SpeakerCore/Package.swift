// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpeakerCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SpeakerCore", targets: ["SpeakerCore"]),
        .library(name: "SpeakerAudio", targets: ["SpeakerAudio"]),
    ],
    targets: [
        // C: opaque int64 atomics. The render block may not take locks, and Swift's
        // `Synchronization.Atomic` needs macOS 15 while the app targets macOS 14.
        .target(name: "SpeakerCoreAtomics"),
        .target(name: "SpeakerCore", dependencies: ["SpeakerCoreAtomics"]),
        .target(name: "SpeakerAudio", dependencies: ["SpeakerCore"]),
        .testTarget(name: "SpeakerCoreTests", dependencies: ["SpeakerCore"]),
    ]
)
