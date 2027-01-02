import Foundation
import QuillProviderCore

@main
struct LocalAIModelTests {
    static func main() throws {
        try testQwen25ModelMetadata()
        try testQwen35ModelMetadata()
        try testQwen25IsReplacedByQwen35()
        try testQwenIsTextOnly()
        try testGemmaModelMetadata()
        try testGemmaSupportsTranscriptionAndQwenDoesNot()
        try testCapabilityLookupUsesStoredModelDescriptors()
        try testCatalogArtifactsAreCompleteAndValid()
        try testCatalogListsQwenThenGemma()
        try testQwen3ASRModelMetadata()
        try testQwen3ASR17BModelMetadata()
        try testCohereTranscribeNanoModelMetadata()
        try testCatalogDownloadsFromPinnedRevisions()
        try testPreviousVersionsKeepFileNames()
        try testRetiredModelDoesNotHaveProductStorageMetadata()
        try testDownloadProgressDisplayText()
        try testLocalizedModelMetadataAndDownloadProgress()
        print("LocalAIModelTests passed")
    }

    // #917: the cleanup and summary model, text only, with thinking off.
    private static func testQwen35ModelMetadata() throws {
        let model = LocalAIModelCatalog.quality
        assert(model.id == "qwen3.5-4b")
        assert(model.displayName == "Qwen3.5 4B")
        assert(model.artifacts.count == 1)
        assert(model.previousVersions.isEmpty)
        assert(model.replacedByModelID == nil)
        let weights = model.artifacts[0]
        assert(weights.downloadURL.absoluteString == "https://huggingface.co/ggml-org/Qwen3.5-4B-GGUF/resolve/8d43d974efc48399cb58957ad49c8b26bf5a109c/Qwen3.5-4B-Q4_K_M.gguf")
        assert(weights.expectedFileName == "Qwen3.5-4B-Q4_K_M.gguf")
        assert(weights.approximateBytes == 3_032_091_584)
        assert(weights.checksumSHA256 == "217002fa8008ef4fc6d548353a3aebef055a96e6ff8e0e2c0953ef8254a89c14")
        assert(model.runtime == .textChat)
        // Without it the model reasons at length before answering and can
        // run out of tokens with an empty reply.
        assert(model.serverArguments == [
            "--reasoning", "off",
            "--spec-type", "ngram-simple",
            "--spec-ngram-simple-size-n", "3",
            "--spec-ngram-simple-size-m", "12"
        ])
        assert(model.capabilities == LocalAIModelCatalog.qwen25_7B.capabilities)
        assert(model.transcriptionRequestFormat == nil)
        // About 3.7 GB resident; offered on the same Macs as Qwen2.5 7B.
        assert(model.approximateResidentRAMBytes == 4_200_000_000)
        assert(model.minimumPhysicalMemoryBytes == 16 * 1024 * 1024 * 1024)
    }

    // #917: Qwen2.5 7B stays in the catalog so installed copies keep working
    // and offer the update to Qwen3.5 4B.
    private static func testQwen25IsReplacedByQwen35() throws {
        assert(LocalAIModelCatalog.qwen25_7B.replacedByModelID == LocalAIModelCatalog.quality.id)
        assert(LocalAIModelCatalog.replacement(for: LocalAIModelCatalog.qwen25_7B) == LocalAIModelCatalog.quality)
        assert(LocalAIModelCatalog.replacement(for: LocalAIModelCatalog.quality) == nil)
        for model in LocalAIModelCatalog.all {
            guard let replacementID = model.replacedByModelID else { continue }
            let replacement = LocalAIModelCatalog.model(id: replacementID)
            assert(replacement != nil && replacement?.replacedByModelID == nil, "\(model.id) is replaced by a current model")
            assert(replacement?.capabilities.features.isSuperset(of: model.capabilities.features) == true, "\(model.id)'s replacement does everything it did")
        }
    }

    private static func testQwen25ModelMetadata() throws {
        let model = LocalAIModelCatalog.qwen25_7B
        assert(model.id == "qwen2.5-7b-instruct")
        assert(model.displayName == "Qwen2.5 7B Instruct")
        assert(model.artifacts.count == 2)

        let first = model.artifacts[0]
        assert(first.downloadURL.absoluteString == "https://huggingface.co/Qwen/Qwen2.5-7B-Instruct-GGUF/resolve/bb5d59e06d9551d752d08b292a50eb208b07ab1f/qwen2.5-7b-instruct-q4_k_m-00001-of-00002.gguf")
        assert(first.expectedFileName == "qwen2.5-7b-instruct-q4_k_m-00001-of-00002.gguf")
        assert(first.approximateBytes == 3_993_201_344)
        assert(first.checksumSHA256 == "dfce12e3862a5283ccfb88221b48480e58745165de856439950d0f22590580db")

        let second = model.artifacts[1]
        assert(second.downloadURL.absoluteString == "https://huggingface.co/Qwen/Qwen2.5-7B-Instruct-GGUF/resolve/bb5d59e06d9551d752d08b292a50eb208b07ab1f/qwen2.5-7b-instruct-q4_k_m-00002-of-00002.gguf")
        assert(second.expectedFileName == "qwen2.5-7b-instruct-q4_k_m-00002-of-00002.gguf")
        assert(second.approximateBytes == 689_872_288)
        assert(second.checksumSHA256 == "539cf93f78e887edea1c04e2d7d8cdaca9d01dae9c9025bcb8accbe29df3d72a")

        assert(model.approximateBytes == 4_683_073_632)
        assert(model.primaryArtifact == first)
        assert(model.approximateResidentRAMBytes > model.approximateBytes)
    }

    // A model repository can replace a file under the same name (#911). Every download names a fixed
    // revision, so the file always matches its checksum.
    private static func testCatalogDownloadsFromPinnedRevisions() throws {
        for model in LocalAIModelCatalog.all {
            for artifact in model.artifacts {
                assert(isPinnedHuggingFaceURL(artifact.downloadURL), "\(artifact.downloadURL) must name a revision")
            }
        }
    }

    // #913: an update swaps files in place, so an earlier version names the same files,
    // each with a different checksum, and every download is pinned like the current one.
    private static func testPreviousVersionsKeepFileNames() throws {
        for model in LocalAIModelCatalog.all {
            for version in model.previousVersions {
                assert(version.map(\.expectedFileName) == model.artifacts.map(\.expectedFileName), "\(model.id)")
                for (old, current) in zip(version, model.artifacts) {
                    assert(old.checksumSHA256.lowercased() != current.checksumSHA256.lowercased(), "\(model.id)")
                    assert(isPinnedHuggingFaceURL(old.downloadURL), "\(old.downloadURL) must name a revision")
                }
            }
        }
    }

    // huggingface.co/<owner>/<repo>/resolve/<40-hex revision>/<file>
    private static func isPinnedHuggingFaceURL(_ url: URL) -> Bool {
        let parts = url.path.split(separator: "/")
        guard url.host == "huggingface.co", parts.count >= 5, parts[2] == "resolve" else { return false }
        return parts[3].count == 40 && parts[3].allSatisfy(\.isHexDigit)
    }

    private static func testQwenIsTextOnly() throws {
        for model in [LocalAIModelCatalog.quality, LocalAIModelCatalog.qwen25_7B] {
            assert(model.runtime == .textChat)
            assert(model.capabilities.supports(.postProcessing))
            assert(model.capabilities.supports(.meetingSummary))
            assert(!model.capabilities.supportsContextCapture)
        }
        assert(LocalAIModelCatalog.qwen25_7B.serverArguments.isEmpty)
    }

    // #916: the larger Qwen3-ASR, pinned to the 2026-11-21 files. It answers
    // the readiness probe in reasoning_content like 0.6B (#922).
    private static func testQwen3ASR17BModelMetadata() throws {
        let model = LocalAIModelCatalog.qwen3ASR17B
        assert(model.id == "qwen3-asr-1.7b")
        assert(model.displayName == "Qwen3-ASR 1.7B")
        assert(model.artifacts.count == 2)
        assert(model.previousVersions.isEmpty)

        let weights = model.artifacts[0]
        assert(weights.downloadURL.absoluteString == "https://huggingface.co/ggml-org/Qwen3-ASR-1.7B-GGUF/resolve/3b2c29585c2180452ccb14d3b6b58127f352400d/Qwen3-ASR-1.7B-Q8_0.gguf")
        assert(weights.expectedFileName == "Qwen3-ASR-1.7B-Q8_0.gguf")
        assert(weights.approximateBytes == 2_165_035_232)
        assert(weights.checksumSHA256 == "cd5f5ce9d7c9c03ff47d54d7f2726e63a39e61e3001640c5d08b6e4d3aed1e6d")

        let projector = model.artifacts[1]
        assert(projector.downloadURL.absoluteString == "https://huggingface.co/ggml-org/Qwen3-ASR-1.7B-GGUF/resolve/3b2c29585c2180452ccb14d3b6b58127f352400d/mmproj-Qwen3-ASR-1.7B-Q8_0.gguf")
        assert(projector.expectedFileName == "qwen3-asr-1.7b-mmproj-Q8_0.gguf")
        assert(projector.approximateBytes == 355_709_376)
        assert(projector.checksumSHA256 == "24eaf9a96fa94fe36ed0c1de68d44cccdb3f2229ee614e5b1b5bab951bc37883")

        assert(model.runtime == .visionChat(projectorArtifactFileName: "qwen3-asr-1.7b-mmproj-Q8_0.gguf"))
        assert(model.transcriptionRequestFormat == .qwen3ASRChatCompletions)
        assert(model.capabilities == LocalAIModelCatalog.qwen3ASR06B.capabilities)
        // About 3.0 GB resident; offered from 16 GB, like Gemma 4.
        assert(model.approximateResidentRAMBytes == 4_000_000_000)
        assert(model.minimumPhysicalMemoryBytes == 16 * 1024 * 1024 * 1024)
    }

    private static func testCohereTranscribeNanoModelMetadata() throws {
        let model = LocalAIModelCatalog.cohereTranscribeNano
        assert(model.id == "cohere-transcribe-2.0-nano")
        let revision = "b136349f147af4160b079e667e00601eda37a4a8"
        for artifact in model.artifacts {
            assert(artifact.downloadURL.absoluteString.hasPrefix("https://huggingface.co/ggml-org/cohere-transcribe-2.0-nano-GGUF/resolve/\(revision)/"))
        }
        assert(model.artifacts.map(\.approximateBytes) == [89_564_544, 383_457_888])
        assert(model.artifacts.map(\.checksumSHA256) == [
            "f74c2d3aad7fd4d21a35d4f073c52f773174f23f08e45714310defbc5ca711b7",
            "8d63b09ac86cea21f190e35a3e7dabd0a1357499590fa9c7984c6e72c51ef90c"
        ])
        assert(model.runtime == .visionChat(projectorArtifactFileName: model.artifacts[1].expectedFileName))
        // Transcription only, on 8 GB Macs too, one request at a time.
        assert(model.supportsTranscription && !model.capabilities.supports(.postProcessing))
        assert(!model.capabilities.supports(.meetingSummary) && !model.capabilities.supportsContextCapture)
        assert(model.transcriptionRequestFormat == .cohereTranscribeChatCompletions)
        assert(model.minimumPhysicalMemoryBytes == 8 * 1024 * 1024 * 1024)
        assert(model.approximateResidentRAMBytes > model.approximateBytes)
        assert(model.serverSlotCount(physicalMemory: 64 * 1024 * 1024 * 1024) == 1)
    }

    // One download serves post-processing, meeting summaries, and screen context.
    private static func testQwen3ASRModelMetadata() throws {
        let model = LocalAIModelCatalog.qwen3ASR06B
        assert(model.id == "qwen3-asr-0.6b")
        assert(model.displayName == "Qwen3-ASR 0.6B")
        assert(model.artifacts.count == 2)

        // The 2026-11-21 re-upload. Its template answers the readiness probe in
        // reasoning_content, which speech models accept (#922).
        let weights = model.artifacts[0]
        assert(weights.downloadURL.absoluteString == "https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/b98bf4381df3b400b929dcaff0dc83b6dafe221b/Qwen3-ASR-0.6B-Q8_0.gguf")
        assert(weights.expectedFileName == "Qwen3-ASR-0.6B-Q8_0.gguf")
        assert(weights.approximateBytes == 804_749_536)
        assert(weights.checksumSHA256 == "05c9e10cecb37f6fc0cac0e786195dba82f12c15021f0b8a09473dbf3b6f090d")

        let projector = model.artifacts[1]
        assert(projector.downloadURL.absoluteString == "https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/b98bf4381df3b400b929dcaff0dc83b6dafe221b/mmproj-Qwen3-ASR-0.6B-Q8_0.gguf")
        assert(projector.expectedFileName == "qwen3-asr-0.6b-mmproj-Q8_0.gguf")
        assert(projector.approximateBytes == 214_392_544)
        assert(projector.checksumSHA256 == "3b5e371a03e7d14bc1b5a66f38ff3c5eec3a99b3f96deb72b3814da9adafb16d")

        // Files from the first release read as Update available, not corrupt (#913).
        assert(model.previousVersions.count == 1)
        let earlier = model.previousVersions[0]
        assert(earlier.map(\.expectedFileName) == model.artifacts.map(\.expectedFileName))
        assert(earlier[0].downloadURL.absoluteString == "https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/928ab958557df9aa2ef1c93e0e83c7ad0933fae2/Qwen3-ASR-0.6B-Q8_0.gguf")
        assert(earlier[0].approximateBytes == 804_749_248)
        assert(earlier[0].checksumSHA256 == "bca259818b50ca7c4c05e9bdb35a5dc04fa039653a6d6f3f0f331f96f6aa1971")
        assert(earlier[1].downloadURL.absoluteString == "https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/928ab958557df9aa2ef1c93e0e83c7ad0933fae2/mmproj-Qwen3-ASR-0.6B-Q8_0.gguf")
        assert(earlier[1].approximateBytes == 214_392_480)
        assert(earlier[1].checksumSHA256 == "41a342b5e4c514e968cb756de6cd1b7be39eff43c44c57a2ef5fc6522e36603d")

        assert(model.runtime == .visionChat(projectorArtifactFileName: "qwen3-asr-0.6b-mmproj-Q8_0.gguf"))
        // Transcription only: never offered for cleanup, summaries, or Context.
        assert(model.supportsTranscription)
        assert(model.transcriptionRequestFormat == .qwen3ASRChatCompletions)
        assert(!model.capabilities.supports(.postProcessing))
        assert(!model.capabilities.supports(.meetingSummary))
        assert(!model.capabilities.supportsContextCapture)
        assert(model.capabilities.recommendedContextWindow == 4_096)
        assert(model.minimumPhysicalMemoryBytes == 8 * 1024 * 1024 * 1024)
        assert(model.approximateResidentRAMBytes > model.approximateBytes)
        assert(model.serverArguments.isEmpty)
        // Two pieces of a recording at once with 16 GB or more; a model that
        // also writes text keeps its whole context for one request.
        let gibibyte: UInt64 = 1024 * 1024 * 1024
        for (memory, twoSlots) in [
            (8 * gibibyte, [String]()),
            (16 * gibibyte - 1, []),
            (16 * gibibyte, ["qwen3-asr-0.6b", "qwen3-asr-1.7b"]),
            (64 * gibibyte, ["qwen3-asr-0.6b", "qwen3-asr-1.7b"])
        ] {
            assert(LocalAIModelCatalog.all
                .filter { $0.serverSlotCount(physicalMemory: memory) == 2 }
                .map(\.id) == twoSlots)
        }
    }

    private static func testGemmaModelMetadata() throws {
        let model = LocalAIModelCatalog.gemma4E4B
        assert(model.id == "gemma-4-e4b-it")
        assert(model.displayName == "Gemma 4 E4B")
        assert(model.artifacts.count == 2)

        let weights = model.artifacts[0]
        assert(weights.downloadURL.absoluteString == "https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/bfc15c382204943c3a8fff0c750b94ae2364d7a3/gemma-4-E4B-it-Q4_K_M.gguf")
        assert(weights.expectedFileName == "gemma-4-E4B-it-Q4_K_M.gguf")
        assert(weights.approximateBytes == 4_977_171_584)
        assert(weights.checksumSHA256 == "85a896a047553e842f25297ee5b031d64ff30147d9c4af17b1e4b394cd1fab87")

        let projector = model.artifacts[1]
        assert(projector.downloadURL.absoluteString == "https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/bfc15c382204943c3a8fff0c750b94ae2364d7a3/mmproj-BF16.gguf")
        assert(projector.expectedFileName == "gemma-4-e4b-it-mmproj-BF16.gguf")
        assert(projector.approximateBytes == 991_552_320)
        assert(projector.checksumSHA256 == "ee01cba03fd9c71ea2ea722225d24a84f72e7197714367e550ef705ef8851bc6")

        assert(model.primaryArtifact == weights)
        assert(model.runtime == .visionChat(projectorArtifactFileName: "gemma-4-e4b-it-mmproj-BF16.gguf"))
        assert(model.capabilities.supports(.postProcessing))
        assert(model.capabilities.supports(.meetingSummary))
        assert(model.capabilities.supportsContextCapture)
        assert(model.capabilities.recommendedContextWindow == 16_384)
        assert(model.minimumPhysicalMemoryBytes == 16 * 1024 * 1024 * 1024)
        assert(model.approximateResidentRAMBytes > model.approximateBytes)
        // Thinking output must never reach transcripts or summaries.
        // llama.cpp v1.1.1 deprecates enable_thinking in --chat-template-kwargs (#915).
        assert(model.serverArguments == [
            "--reasoning", "off",
            "--spec-type", "ngram-simple",
            "--spec-ngram-simple-size-n", "3",
            "--spec-ngram-simple-size-m", "12"
        ])
    }

    private static func testGemmaSupportsTranscriptionAndQwenDoesNot() throws {
        let gemma = LocalAIModelCatalog.gemma4E4B
        assert(gemma.capabilities.supports(.transcription))
        assert(gemma.capabilities.modalities.contains(.audio))
        assert(gemma.transcriptionRequestFormat == .chatCompletionsInputAudio)
        assert(gemma.supportsTranscription)

        let qwen = LocalAIModelCatalog.quality
        assert(!qwen.capabilities.supports(.transcription))
        assert(qwen.transcriptionRequestFormat == nil)
        assert(!qwen.supportsTranscription)

        assert(LocalAIModelCatalog.transcriptionModels.map(\.id) == ["gemma-4-e4b-it", "qwen3-asr-0.6b", "qwen3-asr-1.7b", "cohere-transcribe-2.0-nano"])
    }

    private static func testCapabilityLookupUsesStoredModelDescriptors() throws {
        for model in LocalAIModelCatalog.all {
            assert(LocalAIModelCatalog.capabilities(for: model.id) == model.capabilities)
        }
        assert(LocalAIModelCatalog.capabilities(for: "does-not-exist") == nil)
    }

    private static func testCatalogArtifactsAreCompleteAndValid() throws {
        for model in LocalAIModelCatalog.all {
            assert(!model.artifacts.isEmpty)
            assert(Set(model.artifacts.map(\.expectedFileName)).count == model.artifacts.count)
            for artifact in model.artifacts {
                assert(artifact.checksumSHA256.count == 64)
                assert(artifact.checksumSHA256.allSatisfy { $0.isHexDigit })
            }
        }
    }

    private static func testCatalogListsQwenThenGemma() throws {
        assert(LocalAIModelCatalog.all.map(\.id) == ["qwen3.5-4b", "qwen2.5-7b-instruct", "gemma-4-e4b-it", "qwen3-asr-0.6b", "qwen3-asr-1.7b", "cohere-transcribe-2.0-nano"])
        assert(LocalAIModelCatalog.model(id: "qwen3-asr-1.7b") == LocalAIModelCatalog.qwen3ASR17B)
        assert(LocalAIModelCatalog.model(id: "qwen3.5-4b") == LocalAIModelCatalog.quality)
        assert(LocalAIModelCatalog.model(id: "qwen3-asr-0.6b") == LocalAIModelCatalog.qwen3ASR06B)
        assert(LocalAIModelCatalog.model(id: "gemma-4-e4b-it") == LocalAIModelCatalog.gemma4E4B)
        assert(LocalAIModelCatalog.model(id: "qwen2.5-7b-instruct") == LocalAIModelCatalog.qwen25_7B)
        assert(LocalAIModelCatalog.model(id: "does-not-exist") == nil)
    }

    private static func testRetiredModelDoesNotHaveProductStorageMetadata() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let retiredModelID = "qwen2.5-1.5b-instruct"
        let retiredArtifactName = "qwen2.5-1.5b-instruct-q4_k_m.gguf"
        let productSources = try [
            "Sources/LocalAIModel.swift",
            "Packages/QuillProviderCore/Sources/AIModelCapabilities.swift",
            "Sources/LocalAIInstaller.swift",
            "Sources/LocalAIServerManager.swift"
        ].map { try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }

        assert(LocalAIModelCatalog.model(id: retiredModelID) == nil)
        assert(LocalAIModelCatalog.capabilities(for: retiredModelID) == nil)
        for source in productSources {
            assert(!source.contains(retiredModelID))
            assert(!source.contains(retiredArtifactName))
            assert(!source.contains("Qwen2.5-1.5B-Instruct-GGUF"))
        }
    }

    private static func testDownloadProgressDisplayText() throws {
        assert(LocalAIDownloadProgress(downloadedBytes: 0, totalBytes: 100).displayText == "Starting...")
        assert(LocalAIDownloadProgress(downloadedBytes: 50, totalBytes: 100).displayText == "50% · 50 bytes")
        assert(LocalAIDownloadProgress(downloadedBytes: 100, totalBytes: 100, isCancelled: true).displayText == "Canceled")
    }

    private static func testLocalizedModelMetadataAndDownloadProgress() throws {
        let bundle = try compiledLocalizationBundle()

        assert(
            LocalAIModelCatalog.quality.localizedDescription(
                language: "ko",
                bundle: bundle
            ) == "적은 메모리로 좋은 글 정리 품질을 내요."
        )
        assert(
            LocalAIModelCatalog.qwen25_7B.localizedDescription(
                language: "ko",
                bundle: bundle
            ) == "글 정리 품질이 가장 좋지만 메모리를 더 많이 써요."
        )
        // Every catalog description has a Korean translation (#916 added one).
        for model in LocalAIModelCatalog.all {
            let korean = model.localizedDescription(language: "ko", bundle: bundle)
            assert(korean != model.description, "untranslated description: \(model.id)")
        }
        assert(
            LocalAIDownloadProgress(
                downloadedBytes: 0,
                totalBytes: 100
            ).localizedDisplayText(language: "ko", bundle: bundle) == "시작하는 중..."
        )
        assert(
            LocalAIDownloadProgress(
                downloadedBytes: 100,
                totalBytes: 100,
                isCancelled: true
            ).localizedDisplayText(language: "ko", bundle: bundle) == "취소됨"
        )
        assert(
            LocalAIDownloadProgress(
                downloadedBytes: 50,
                totalBytes: 100
            ).localizedDisplayText(language: "ko", bundle: bundle) == "50% · 50 bytes"
        )
    }

    private static func compiledLocalizationBundle() throws -> Bundle {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let localizationRoot = ProcessInfo.processInfo.environment["QUILL_LOCALIZATION_DIR"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("build/localization")
        guard let bundle = Bundle(path: localizationRoot.path) else {
            throw NSError(
                domain: "LocalAIModelTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Missing compiled localization bundle"]
            )
        }
        return bundle
    }
}
