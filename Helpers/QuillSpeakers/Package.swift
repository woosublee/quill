// swift-tools-version: 6.2
import PackageDescription

// The speaker-label helper (#190). A separate executable, like whisper-cli:
// FluidAudio needs macOS 14 while Quill supports 13, and a crash in a model
// stays out of the app. The work is QuillSpeakerPipeline, in the root package.
let package = Package(
    name: "QuillSpeakers",
    platforms: [.macOS(.v14)],
    dependencies: [
        // The pipeline and FluidAudio's pin are in the root package, shared
        // with the iPhone app.
        .package(name: "QuillSparkleDependencies", path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "quill-speakers",
            dependencies: [
                .product(name: "QuillSpeakerPipeline", package: "QuillSparkleDependencies"),
                .product(name: "QuillNoteCore", package: "QuillSparkleDependencies"),
            ]
        )
    ]
)
