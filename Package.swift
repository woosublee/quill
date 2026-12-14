// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuillSparkleDependencies",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .executable(name: "SparkleResolver", targets: ["SparkleResolver"]),
        // Shared with the iPhone app, which depends on this repository for it
        // (#634). The Mac app builds it from the Makefile instead.
        .library(name: "QuillNoteSyncCore", targets: ["QuillNoteSyncCore"]),
        .library(name: "QuillAITextCore", targets: ["QuillAITextCore"]),
        .library(name: "QuillUserIssueCore", targets: ["QuillUserIssueCore"]),
        .library(name: "QuillSummaryFormatCore", targets: ["QuillSummaryFormatCore"]),
        .library(name: "QuillSummaryGenerationCore", targets: ["QuillSummaryGenerationCore"]),
        .library(name: "QuillProviderCore", targets: ["QuillProviderCore"]),
        .library(name: "QuillAudioLevelCore", targets: ["QuillAudioLevelCore"]),
        .library(name: "QuillAudioFormatCore", targets: ["QuillAudioFormatCore"]),
        .library(name: "QuillNoteCore", targets: ["QuillNoteCore"]),
        .library(name: "QuillNoteUI", targets: ["QuillNoteUI"]),
        .library(name: "QuillDesignTokens", targets: ["QuillDesignTokens"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.2")
    ],
    targets: [
        .executableTarget(
            name: "SparkleResolver",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "BuildSupport/SparkleResolver"
        ),
        .target(
            name: "QuillNoteSyncCore",
            dependencies: ["QuillNoteCore"],
            path: "Packages/QuillNoteSyncCore/Sources",
            // The Makefile builds it with -swift-version 6 too.
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuillAITextCore",
            dependencies: ["QuillUserIssueCore"],
            path: "Packages/QuillAITextCore/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuillUserIssueCore",
            path: "Packages/QuillUserIssueCore/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuillSummaryFormatCore",
            dependencies: ["QuillAITextCore", "QuillUserIssueCore", "QuillNoteCore"],
            path: "Packages/QuillSummaryFormatCore/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuillSummaryGenerationCore",
            dependencies: ["QuillAITextCore", "QuillUserIssueCore", "QuillSummaryFormatCore", "QuillNoteCore"],
            path: "Packages/QuillSummaryGenerationCore/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuillProviderCore",
            path: "Packages/QuillProviderCore/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuillAudioLevelCore",
            path: "Packages/QuillAudioLevelCore/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuillAudioFormatCore",
            path: "Packages/QuillAudioFormatCore/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuillNoteCore",
            dependencies: ["QuillUserIssueCore"],
            path: "Packages/QuillNoteCore/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // SwiftUI views for both apps (#697). The iPhone app targets iOS 17.
        .target(
            name: "QuillNoteUI",
            dependencies: ["QuillDesignTokens", "QuillAudioLevelCore"],
            path: "Packages/QuillNoteUI/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Design tokens for both apps (#623), checked against
        // docs/design-system/tokens.json.
        .target(
            name: "QuillDesignTokens",
            path: "Packages/QuillDesignTokens/Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ],
    swiftLanguageModes: [.v5]
)
