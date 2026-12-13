// swift-tools-version: 6.2
import PackageDescription

// The speaker-label helper (#190). A separate executable, like whisper-cli:
// FluidAudio needs macOS 14 while Quill supports 13, and a crash in a model
// stays out of the app. Only the diarizer and speech parts are compiled.
let package = Package(
    name: "QuillSpeakers",
    platforms: [.macOS(.v14)],
    dependencies: [
        // v0.18.7, pinned by commit: a moved tag can't change the signed helper.
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            revision: "a4a2679591e9c9c2fa73c417f60c5cdc1930bdfb",
            traits: ["Diarizer"]
        )
    ],
    targets: [
        .executableTarget(
            name: "quill-speakers",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]
        )
    ]
)
