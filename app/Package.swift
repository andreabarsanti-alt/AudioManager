// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AudioManager",
    platforms: [.macOS("13.3")],
    targets: [
        // Speech recognition (whisper.cpp, MIT): the project's own build, for Apple silicon and Intel.
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-b5907-xcframework.zip",
            checksum: "2482ad38f3c8f25a0521d284c9ad3e5838aaa812f57c936f32624b9b7b1bc36c"
        ),
        .executableTarget(
            name: "AudioManager",
            dependencies: ["whisper"],
            path: "Sources/AudioManager",
            linkerSettings: ["AppKit", "WebKit", "AVFoundation", "MediaPlayer", "Network", "CoreImage"].map { .linkedFramework($0) }
                + [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
