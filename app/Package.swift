// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LexiVoice",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "LexiVoice", targets: ["LexiVoice"]),
        .library(name: "LexiVoiceCore", targets: ["LexiVoiceCore"]),
    ],
    targets: [
        .target(
            name: "LexiVoiceCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "LexiVoice",
            dependencies: ["LexiVoiceCore"]
        ),
        .testTarget(
            name: "LexiVoiceCoreTests",
            dependencies: ["LexiVoiceCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
