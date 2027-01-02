import CryptoKit
import Foundation
import QuillProviderCore

struct LocalAIModelArtifact: Identifiable, Hashable, Codable, Sendable {
    var id: String { expectedFileName }
    let downloadURL: URL
    let expectedFileName: String
    let approximateBytes: Int64
    let checksumSHA256: String
}

struct LocalAIModel: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let displayName: String
    let description: String
    let artifacts: [LocalAIModelArtifact]
    /// Earlier versions of this model's files, newest first (#913). Each lists
    /// the same file names as `artifacts` with that version's checksums, so
    /// files someone already downloaded stay usable and offer an update
    /// instead of reading as corrupt. An update swaps the files in place.
    let previousVersions: [[LocalAIModelArtifact]]
    let approximateResidentRAMBytes: Int64
    let minimumPhysicalMemoryBytes: UInt64
    let capabilities: AIModelCapabilities
    let runtime: LocalAIRuntime
    /// Extra `llama-server` arguments this model needs, appended after the shared ones.
    let serverArguments: [String]
    /// Whether its server may answer two requests at once: a recording's next
    /// piece beside the current one, about a third faster on a base M1 with
    /// the same text, for about 0.5 GB more memory. Not for a model that also
    /// writes summaries, whose 16K context would need twice the memory.
    let allowsTwoServerSlots: Bool
    /// Set when the model can transcribe audio; nil for text and vision models.
    let transcriptionRequestFormat: LocalASRRequestFormat?
    /// The model that took this one's place (#917). A replaced model stays
    /// in the catalog so installed copies keep running; it is offered only to
    /// people who have it, as Update available, and updating installs the
    /// replacement, moves the settings to it, and deletes these files.
    let replacedByModelID: String?

    init(
        id: String,
        displayName: String,
        description: String,
        artifacts: [LocalAIModelArtifact],
        previousVersions: [[LocalAIModelArtifact]] = [],
        approximateResidentRAMBytes: Int64,
        minimumPhysicalMemoryBytes: UInt64 = 0,
        capabilities: AIModelCapabilities = AIModelCapabilityCatalog.qwenTextCapabilities,
        runtime: LocalAIRuntime = .textChat,
        serverArguments: [String] = [],
        allowsTwoServerSlots: Bool = false,
        transcriptionRequestFormat: LocalASRRequestFormat? = nil,
        replacedByModelID: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.description = description
        self.artifacts = artifacts
        self.previousVersions = previousVersions
        self.approximateResidentRAMBytes = approximateResidentRAMBytes
        self.minimumPhysicalMemoryBytes = minimumPhysicalMemoryBytes
        self.capabilities = capabilities
        self.runtime = runtime
        self.serverArguments = serverArguments
        self.allowsTwoServerSlots = allowsTwoServerSlots
        self.transcriptionRequestFormat = transcriptionRequestFormat
        self.replacedByModelID = replacedByModelID
    }

    /// Requests its server answers at once on this Mac, each with the whole
    /// recommended context. Both the server's launch and the transcription
    /// loop ask here, so they can't disagree. A Mac with less than 16 GB
    /// keeps one.
    func serverSlotCount(
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Int {
        allowsTwoServerSlots && physicalMemory >= 16 * 1024 * 1024 * 1024 ? 2 : 1
    }

    var supportsTranscription: Bool {
        capabilities.supportsTranscription && transcriptionRequestFormat != nil
    }

    var approximateBytes: Int64 {
        artifacts.reduce(0) { $0 + $1.approximateBytes }
    }

    /// The first GGUF shard passed to `llama-server --model`.
    var primaryArtifact: LocalAIModelArtifact { artifacts[0] }

    func localizedDescription(
        language: String = preferredLocalizedStringLanguage(),
        bundle: Bundle = .main
    ) -> String {
        localizedCatalogString(description, language: language, bundle: bundle)
    }
}

struct LocalAIModelCatalog {
    /// Lets llama-server propose the next words from text already in the
    /// prompt and have the model check them all at once. Cleanup mostly
    /// repeats the transcript, so it takes about half the time; the model
    /// still picks every word, and no second model is loaded. Longer
    /// proposals (24) were slower. Checking words together can round
    /// differently, so a reply may now and then choose another close word.
    private static let copyAheadArguments = [
        "--spec-type", "ngram-simple",
        "--spec-ngram-simple-size-n", "3",
        "--spec-ngram-simple-size-m", "12"
    ]

    static let qwen25_7B = LocalAIModel(
        id: "qwen2.5-7b-instruct",
        displayName: "Qwen2.5 7B Instruct",
        description: "The best text quality, but uses more memory.",
        artifacts: [
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/Qwen/Qwen2.5-7B-Instruct-GGUF/resolve/bb5d59e06d9551d752d08b292a50eb208b07ab1f/qwen2.5-7b-instruct-q4_k_m-00001-of-00002.gguf")!,
                expectedFileName: "qwen2.5-7b-instruct-q4_k_m-00001-of-00002.gguf",
                approximateBytes: 3_993_201_344,
                checksumSHA256: "dfce12e3862a5283ccfb88221b48480e58745165de856439950d0f22590580db"
            ),
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/Qwen/Qwen2.5-7B-Instruct-GGUF/resolve/bb5d59e06d9551d752d08b292a50eb208b07ab1f/qwen2.5-7b-instruct-q4_k_m-00002-of-00002.gguf")!,
                expectedFileName: "qwen2.5-7b-instruct-q4_k_m-00002-of-00002.gguf",
                approximateBytes: 689_872_288,
                checksumSHA256: "539cf93f78e887edea1c04e2d7d8cdaca9d01dae9c9025bcb8accbe29df3d72a"
            )
        ],
        approximateResidentRAMBytes: 6_400_000_000,
        minimumPhysicalMemoryBytes: 16 * 1024 * 1024 * 1024,
        capabilities: AIModelCapabilityCatalog.qwenTextCapabilities,
        runtime: .textChat,
        replacedByModelID: "qwen3.5-4b"
    )

    // Replaced Qwen2.5 7B for cleanup and summaries (#917): every synthetic
    // cleanup passed and summaries were fuller, in about 3.7 GB resident
    // (llama.cpp v1.1.1, 16K context, one slot; rounded up for headroom).
    // Text only for now; its projector could add screen context later.
    /// The recommended model for cleanup and summaries.
    static let quality = LocalAIModel(
        id: "qwen3.5-4b",
        displayName: "Qwen3.5 4B",
        description: "Good text quality in less memory.",
        artifacts: [
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/Qwen3.5-4B-GGUF/resolve/8d43d974efc48399cb58957ad49c8b26bf5a109c/Qwen3.5-4B-Q4_K_M.gguf")!,
                expectedFileName: "Qwen3.5-4B-Q4_K_M.gguf",
                approximateBytes: 3_032_091_584,
                checksumSHA256: "217002fa8008ef4fc6d548353a3aebef055a96e6ff8e0e2c0953ef8254a89c14"
            )
        ],
        approximateResidentRAMBytes: 4_200_000_000,
        minimumPhysicalMemoryBytes: 16 * 1024 * 1024 * 1024,
        capabilities: AIModelCapabilityCatalog.qwenTextCapabilities,
        runtime: .textChat,
        // Otherwise it reasons at length first and can run out of tokens
        // with an empty reply.
        serverArguments: ["--reasoning", "off"] + copyAheadArguments
    )

    static let gemma4E4B = LocalAIModel(
        id: "gemma-4-e4b-it",
        displayName: "Gemma 4 E4B",
        description: "Also reads the screen, so one download covers every feature it supports.",
        artifacts: [
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/bfc15c382204943c3a8fff0c750b94ae2364d7a3/gemma-4-E4B-it-Q4_K_M.gguf")!,
                expectedFileName: "gemma-4-E4B-it-Q4_K_M.gguf",
                approximateBytes: 4_977_171_584,
                checksumSHA256: "85a896a047553e842f25297ee5b031d64ff30147d9c4af17b1e4b394cd1fab87"
            ),
            // BF16 is recommended for Gemma 4; F16 and Q8_0 projectors are
            // reported to cause repetition. Stored under a model-specific name
            // so another model's projector cannot collide in the shared folder.
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/bfc15c382204943c3a8fff0c750b94ae2364d7a3/mmproj-BF16.gguf")!,
                expectedFileName: "gemma-4-e4b-it-mmproj-BF16.gguf",
                approximateBytes: 991_552_320,
                checksumSHA256: "ee01cba03fd9c71ea2ea722225d24a84f72e7197714367e550ef705ef8851bc6"
            )
        ],
        // Measured about 6.4 GB resident with the projector loaded (llama.cpp
        // b11046, 16K context, one slot; about 6.3 GB on v1.1.1, #915);
        // rounded up for headroom.
        approximateResidentRAMBytes: 7_000_000_000,
        minimumPhysicalMemoryBytes: 16 * 1024 * 1024 * 1024,
        capabilities: AIModelCapabilityCatalog.gemma4LocalCapabilities,
        runtime: .visionChat(projectorArtifactFileName: "gemma-4-e4b-it-mmproj-BF16.gguf"),
        // Gemma 4 can emit its reasoning before the answer; Quill needs only
        // the answer. llama.cpp v1.1.1 replaces enable_thinking with this.
        serverArguments: ["--reasoning", "off"] + copyAheadArguments,
        transcriptionRequestFormat: .chatCompletionsInputAudio
    )

    static let qwen3ASR06B = LocalAIModel(
        id: "qwen3-asr-0.6b",
        displayName: "Qwen3-ASR 0.6B",
        description: "Light, fast transcription that leaves silence empty.",
        artifacts: [
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/b98bf4381df3b400b929dcaff0dc83b6dafe221b/Qwen3-ASR-0.6B-Q8_0.gguf")!,
                expectedFileName: "Qwen3-ASR-0.6B-Q8_0.gguf",
                approximateBytes: 804_749_536,
                checksumSHA256: "05c9e10cecb37f6fc0cac0e786195dba82f12c15021f0b8a09473dbf3b6f090d"
            ),
            // Stored under a model-specific name so another model's generic
            // projector file cannot collide in the shared folder.
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/b98bf4381df3b400b929dcaff0dc83b6dafe221b/mmproj-Qwen3-ASR-0.6B-Q8_0.gguf")!,
                expectedFileName: "qwen3-asr-0.6b-mmproj-Q8_0.gguf",
                approximateBytes: 214_392_544,
                checksumSHA256: "3b5e371a03e7d14bc1b5a66f38ff3c5eec3a99b3f96deb72b3814da9adafb16d"
            )
        ],
        // The first release (928ab95), kept so its installs read as Update
        // available (#913).
        previousVersions: [[
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/928ab958557df9aa2ef1c93e0e83c7ad0933fae2/Qwen3-ASR-0.6B-Q8_0.gguf")!,
                expectedFileName: "Qwen3-ASR-0.6B-Q8_0.gguf",
                approximateBytes: 804_749_248,
                checksumSHA256: "bca259818b50ca7c4c05e9bdb35a5dc04fa039653a6d6f3f0f331f96f6aa1971"
            ),
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/Qwen3-ASR-0.6B-GGUF/resolve/928ab958557df9aa2ef1c93e0e83c7ad0933fae2/mmproj-Qwen3-ASR-0.6B-Q8_0.gguf")!,
                expectedFileName: "qwen3-asr-0.6b-mmproj-Q8_0.gguf",
                approximateBytes: 214_392_480,
                checksumSHA256: "41a342b5e4c514e968cb756de6cd1b7be39eff43c44c57a2ef5fc6522e36603d"
            )
        ]],
        // Measured about 2.1 GB resident with the projector loaded (two slots
        // of 4K context; 1.6 GB with one); rounded up for headroom.
        approximateResidentRAMBytes: 2_500_000_000,
        minimumPhysicalMemoryBytes: 8 * 1024 * 1024 * 1024,
        capabilities: AIModelCapabilityCatalog.qwen3ASRCapabilities,
        runtime: .visionChat(projectorArtifactFileName: "qwen3-asr-0.6b-mmproj-Q8_0.gguf"),
        allowsTwoServerSlots: true,
        transcriptionRequestFormat: .qwen3ASRChatCompletions
    )

    // The larger Qwen3-ASR (#916), pinned to the 2026-11-21 files. Same
    // architecture, template, and request format as 0.6B.
    static let qwen3ASR17B = LocalAIModel(
        id: "qwen3-asr-1.7b",
        displayName: "Qwen3-ASR 1.7B",
        description: "More accurate Qwen transcription; larger and slower than 0.6B.",
        artifacts: [
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/Qwen3-ASR-1.7B-GGUF/resolve/3b2c29585c2180452ccb14d3b6b58127f352400d/Qwen3-ASR-1.7B-Q8_0.gguf")!,
                expectedFileName: "Qwen3-ASR-1.7B-Q8_0.gguf",
                approximateBytes: 2_165_035_232,
                checksumSHA256: "cd5f5ce9d7c9c03ff47d54d7f2726e63a39e61e3001640c5d08b6e4d3aed1e6d"
            ),
            // Stored under a model-specific name so another model's generic
            // projector file cannot collide in the shared folder.
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/Qwen3-ASR-1.7B-GGUF/resolve/3b2c29585c2180452ccb14d3b6b58127f352400d/mmproj-Qwen3-ASR-1.7B-Q8_0.gguf")!,
                expectedFileName: "qwen3-asr-1.7b-mmproj-Q8_0.gguf",
                approximateBytes: 355_709_376,
                checksumSHA256: "24eaf9a96fa94fe36ed0c1de68d44cccdb3f2229ee614e5b1b5bab951bc37883"
            )
        ],
        // Measured about 3.5 GB resident with the projector loaded (two slots
        // of 4K context; 3.0 GB with one); rounded up for headroom. 8 GB Macs
        // keep 0.6B only.
        approximateResidentRAMBytes: 4_000_000_000,
        minimumPhysicalMemoryBytes: 16 * 1024 * 1024 * 1024,
        capabilities: AIModelCapabilityCatalog.qwen3ASRCapabilities,
        runtime: .visionChat(projectorArtifactFileName: "qwen3-asr-1.7b-mmproj-Q8_0.gguf"),
        allowsTwoServerSlots: true,
        transcriptionRequestFormat: .qwen3ASRChatCompletions
    )

    // #918: needs llama.cpp v1.2.0 or later. Two requests at once are no
    // faster than one (20.3 s and 19.6 s for 30 minutes), so it keeps one slot.
    static let cohereTranscribeNano = LocalAIModel(
        id: "cohere-transcribe-2.0-nano",
        displayName: "Cohere Transcribe 2 Nano",
        description: "Small, fast, and accurate in 14 languages, including Korean.",
        artifacts: [
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/cohere-transcribe-2.0-nano-GGUF/resolve/b136349f147af4160b079e667e00601eda37a4a8/cohere-transcribe-2.0-nano-Q8_0.gguf")!,
                expectedFileName: "cohere-transcribe-2.0-nano-Q8_0.gguf",
                approximateBytes: 89_564_544,
                checksumSHA256: "f74c2d3aad7fd4d21a35d4f073c52f773174f23f08e45714310defbc5ca711b7"
            ),
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://huggingface.co/ggml-org/cohere-transcribe-2.0-nano-GGUF/resolve/b136349f147af4160b079e667e00601eda37a4a8/mmproj-cohere-transcribe-2.0-nano-Q8_0.gguf")!,
                expectedFileName: "cohere-transcribe-2.0-nano-mmproj-Q8_0.gguf",
                approximateBytes: 383_457_888,
                checksumSHA256: "8d63b09ac86cea21f190e35a3e7dabd0a1357499590fa9c7984c6e72c51ef90c"
            )
        ],
        // Measured about 0.8 GB resident with the projector loaded; rounded up.
        approximateResidentRAMBytes: 1_000_000_000,
        minimumPhysicalMemoryBytes: 8 * 1024 * 1024 * 1024,
        capabilities: AIModelCapabilityCatalog.cohereTranscribeCapabilities,
        runtime: .visionChat(projectorArtifactFileName: "cohere-transcribe-2.0-nano-mmproj-Q8_0.gguf"),
        transcriptionRequestFormat: .cohereTranscribeChatCompletions
    )

    static let all: [LocalAIModel] = [
        quality, qwen25_7B, gemma4E4B, qwen3ASR06B, qwen3ASR17B, cohereTranscribeNano
    ]

    /// The model that replaced `model`, if any (#917).
    static func replacement(for model: LocalAIModel) -> LocalAIModel? {
        model.replacedByModelID.flatMap { self.model(id: $0) }
    }

    static var transcriptionModels: [LocalAIModel] {
        all.filter(\.supportsTranscription)
    }

    static func model(id: String) -> LocalAIModel? {
        all.first { $0.id == id }
    }

    static func capabilities(for id: String) -> AIModelCapabilities? {
        model(id: id)?.capabilities
    }
}

enum LocalAIInstallStatus: Equatable, Sendable {
    case notInstalled
    case partial(downloadedBytes: Int64, expectedBytes: Int64?)
    case ready
    /// The files are an earlier version of the model (#913). They still work;
    /// installing again downloads the current version and replaces them.
    case updateAvailable
    case corrupt(String)

    /// Whether the installed files can run the model now.
    var isUsable: Bool {
        switch self {
        case .ready, .updateAvailable: return true
        case .notInstalled, .partial, .corrupt: return false
        }
    }
}

enum LocalAIModelStoreError: LocalizedError, Equatable {
    case recoveryFailed(String)

    var errorDescription: String? {
        switch self {
        case let .recoveryFailed(detail):
            return detail
        }
    }
}

struct LocalAIDownloadProgress: Equatable, Sendable {
    let downloadedBytes: Int64
    let totalBytes: Int64?
    let isCancelled: Bool

    init(downloadedBytes: Int64, totalBytes: Int64?, isCancelled: Bool = false) {
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.isCancelled = isCancelled
    }

    var fractionCompleted: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(Double(downloadedBytes) / Double(totalBytes), 1)
    }

    var displayText: String {
        if isCancelled { return "Canceled" }
        guard downloadedBytes > 0 else { return "Starting..." }
        let sizeText = ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file)
        if let fractionCompleted {
            return "\(Int((fractionCompleted * 100).rounded()))% · \(sizeText)"
        }
        return sizeText
    }

    func localizedDisplayText(
        language: String = preferredLocalizedStringLanguage(),
        bundle: Bundle = .main
    ) -> String {
        if isCancelled {
            return localizedCatalogString("Canceled", language: language, bundle: bundle)
        }
        guard downloadedBytes > 0 else {
            return localizedCatalogString("Starting...", language: language, bundle: bundle)
        }
        let sizeText = ByteCountFormatter.string(
            fromByteCount: downloadedBytes,
            countStyle: .file
        )
        if let fractionCompleted {
            return "\(Int((fractionCompleted * 100).rounded()))% · \(sizeText)"
        }
        return sizeText
    }
}

struct LocalAIModelStore {
    let rootDirectory: URL
    let fileManager: FileManager

    init(
        rootDirectory: URL = LocalAIModelStore.defaultRootDirectory(),
        fileManager: FileManager = .default
    ) {
        self.rootDirectory = rootDirectory
        self.fileManager = fileManager
    }

    var modelsDirectory: URL {
        rootDirectory
            .appendingPathComponent("LocalAI", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    static func defaultRootDirectory() -> URL {
        let applicationSupportDirectory = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Quill"
        return applicationSupportDirectory.appendingPathComponent(appName, isDirectory: true)
    }

    func artifactURL(for artifact: LocalAIModelArtifact) -> URL {
        modelsDirectory.appendingPathComponent(artifact.expectedFileName, isDirectory: false)
    }

    func partialArtifactURL(for artifact: LocalAIModelArtifact) -> URL {
        modelsDirectory.appendingPathComponent("\(artifact.expectedFileName).download", isDirectory: false)
    }

    func backupArtifactURL(for artifact: LocalAIModelArtifact, token: String) -> URL {
        modelsDirectory.appendingPathComponent(
            "\(artifact.expectedFileName).backup-\(token)",
            isDirectory: false
        )
    }

    func modelURL(for model: LocalAIModel) -> URL {
        artifactURL(for: model.primaryArtifact)
    }

    func installStatus(for model: LocalAIModel) -> LocalAIInstallStatus {
        var downloadedBytes: Int64 = 0
        var hasArtifact = false
        // Each file is hashed once, however many versions it is checked against.
        var digests: [String: String?] = [:]
        let earlierVersions = earlierVersions(of: model)

        for (index, artifact) in model.artifacts.enumerated() {
            let finalURL = artifactURL(for: artifact)
            if directoryEntryExists(at: finalURL) {
                hasArtifact = true
                if let error = validationError(for: artifact, at: finalURL, digests: &digests) {
                    let matchesEarlierVersion = earlierVersions.contains { version in
                        validationError(for: version[index], at: finalURL, digests: &digests) == nil
                    }
                    guard matchesEarlierVersion else {
                        return .corrupt("\(artifact.expectedFileName): \(error)")
                    }
                }
                downloadedBytes += fileSize(at: finalURL)
                continue
            }

            let partialURL = partialArtifactURL(for: artifact)
            if directoryEntryExists(at: partialURL) {
                hasArtifact = true
                downloadedBytes += fileSize(at: partialURL)
            }
        }

        guard hasArtifact else { return .notInstalled }
        guard model.artifacts.allSatisfy({ directoryEntryExists(at: artifactURL(for: $0)) }) else {
            return .partial(downloadedBytes: downloadedBytes, expectedBytes: model.approximateBytes)
        }
        func isInstalled(_ version: [LocalAIModelArtifact]) -> Bool {
            version.allSatisfy { validationError(for: $0, at: artifactURL(for: $0), digests: &digests) == nil }
        }
        // A replaced model still runs, and offers the update (#917).
        if isInstalled(model.artifacts) { return model.replacedByModelID == nil ? .ready : .updateAvailable }
        if earlierVersions.contains(where: isInstalled) { return .updateAvailable }
        return .corrupt("\(model.id): the model files come from different versions.")
    }

    func ensureModelsDirectoryExists() throws {
        try fileManager.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
    }

    func recoverInterruptedReplacement(for model: LocalAIModel) throws {
        try recoverInterruptedReplacement(
            for: model,
            copyItem: { try fileManager.copyItem(at: $0, to: $1) },
            removeItem: { try fileManager.removeItem(at: $0) }
        )
    }

    func recoverInterruptedReplacement(
        for model: LocalAIModel,
        copyItem: (URL, URL) throws -> Void,
        removeItem: (URL) throws -> Void
    ) throws {
        let transactions = try backupTransactions(for: model)
        guard !transactions.isEmpty else { return }

        if installStatus(for: model).isUsable {
            try cleanupBackups(for: model, removeItem: removeItem)
            return
        }

        // Restore one whole version: the current one if the files and backups
        // hold it, else an earlier one (an update cut off mid-replacement).
        // Each file is hashed once across every version and transaction.
        var digests: [String: String?] = [:]
        func isValid(_ artifact: LocalAIModelArtifact, at url: URL) -> Bool {
            validationError(for: artifact, at: url, digests: &digests) == nil
        }
        let versions = [model.artifacts] + earlierVersions(of: model)
        var restore: (version: [LocalAIModelArtifact], token: String, backups: [String: URL])?
        for version in versions {
            let candidates = transactions.compactMap { token, artifactsByName -> (String, [String: URL], Date)? in
                guard version.allSatisfy({ artifact in
                    if isValid(artifact, at: artifactURL(for: artifact)) {
                        return true
                    }
                    guard let backup = artifactsByName[artifact.expectedFileName] else { return false }
                    return isValid(artifact, at: backup)
                }) else { return nil }
                let latestDate = artifactsByName.values.compactMap {
                    try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                }.max() ?? .distantPast
                return (token, artifactsByName, latestDate)
            }
            if let selected = candidates.max(by: { lhs, rhs in
                if lhs.2 == rhs.2 { return lhs.0 < rhs.0 }
                return lhs.2 < rhs.2
            }) {
                restore = (version, selected.0, selected.1)
                break
            }
        }
        guard let restore else { return }
        let selected = (restore.token, restore.backups)

        for artifact in restore.version {
            let finalURL = artifactURL(for: artifact)
            if isValid(artifact, at: finalURL) { continue }
            try removeIfPresent(finalURL, using: removeItem)
            guard let backupURL = selected.1[artifact.expectedFileName] else {
                throw LocalAIModelStoreError.recoveryFailed(
                    "Missing backup for \(artifact.expectedFileName) in transaction \(selected.0)."
                )
            }
            try copyItem(backupURL, finalURL)
        }

        guard installStatus(for: model).isUsable else {
            throw LocalAIModelStoreError.recoveryFailed(
                "Recovered package for model \(model.id) did not pass validation."
            )
        }
        try cleanupBackups(for: model, removeItem: removeItem)
    }

    func cleanupBackups(for model: LocalAIModel) throws {
        try cleanupBackups(for: model) { try fileManager.removeItem(at: $0) }
    }

    func cleanupBackups(
        for model: LocalAIModel,
        removeItem: (URL) throws -> Void
    ) throws {
        for url in try recognizedBackupURLs(for: model) {
            try removeIfPresent(url, using: removeItem)
        }
    }

    func deleteModel(_ model: LocalAIModel) throws {
        for artifact in model.artifacts {
            try removeIfPresent(artifactURL(for: artifact))
            try removeIfPresent(partialArtifactURL(for: artifact))
        }
        try cleanupBackups(for: model)
    }

    func deletePartialModel(_ model: LocalAIModel) throws {
        for artifact in model.artifacts {
            try removeIfPresent(partialArtifactURL(for: artifact))
        }
    }

    /// Earlier versions that name the same files in the same order; any
    /// other entry can't be checked in place and is ignored.
    private func earlierVersions(of model: LocalAIModel) -> [[LocalAIModelArtifact]] {
        let names = model.artifacts.map(\.expectedFileName)
        return model.previousVersions.filter { $0.map(\.expectedFileName) == names }
    }

    func validationError(for artifact: LocalAIModelArtifact, at url: URL) -> String? {
        var digests: [String: String?] = [:]
        return validationError(for: artifact, at: url, digests: &digests)
    }

    private func validationError(
        for artifact: LocalAIModelArtifact,
        at url: URL,
        digests: inout [String: String?]
    ) -> String? {
        guard directoryEntryExists(at: url) else {
            return "Model artifact is missing."
        }
        guard (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) == nil else {
            return "Model artifact is not a regular file."
        }
        guard ((try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true) else {
            return "Model artifact is not a regular file."
        }

        let bytes = fileSize(at: url)
        let minimumBytes = minimumReadyBytes(for: artifact)
        guard bytes >= minimumBytes else {
            let actual = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            let minimum = ByteCountFormatter.string(fromByteCount: minimumBytes, countStyle: .file)
            return "Model artifact is too small (\(actual)); expected at least \(minimum)."
        }

        let expectedChecksum = artifact.checksumSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !expectedChecksum.isEmpty else {
            return "Model artifact checksum is missing."
        }
        let actualChecksum: String?
        if let cached = digests[url.path] {
            actualChecksum = cached
        } else {
            actualChecksum = sha256HexDigest(at: url)
            digests[url.path] = actualChecksum
        }
        guard let actualChecksum else {
            return "Could not read model artifact for checksum verification."
        }
        guard actualChecksum == expectedChecksum else {
            return "Model artifact checksum mismatch."
        }
        return nil
    }

    private func minimumReadyBytes(for artifact: LocalAIModelArtifact) -> Int64 {
        guard artifact.approximateBytes > 0 else { return 1 }
        return max(1, Int64((Double(artifact.approximateBytes) * 0.95).rounded()))
    }

    private func backupTransactions(for model: LocalAIModel) throws -> [String: [String: URL]] {
        var transactions: [String: [String: URL]] = [:]
        for url in try recognizedBackupURLs(for: model) {
            let name = url.lastPathComponent
            guard let artifact = model.artifacts.first(where: { artifact in
                name.hasPrefix("\(artifact.expectedFileName).backup-")
            }) else { continue }
            let prefix = "\(artifact.expectedFileName).backup-"
            let token = String(name.dropFirst(prefix.count))
            transactions[token, default: [:]][artifact.expectedFileName] = url
        }
        return transactions
    }

    private func recognizedBackupURLs(for model: LocalAIModel) throws -> [URL] {
        guard directoryEntryExists(at: modelsDirectory) else { return [] }
        let contents = try fileManager.contentsOfDirectory(
            at: modelsDirectory,
            includingPropertiesForKeys: nil,
            options: []
        )
        return contents.filter { url in
            let name = url.lastPathComponent
            return model.artifacts.contains { artifact in
                let prefix = "\(artifact.expectedFileName).backup-"
                guard name.hasPrefix(prefix) else { return false }
                let token = String(name.dropFirst(prefix.count))
                return UUID(uuidString: token) != nil
            }
        }
    }

    private func directoryEntryExists(at url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path)
            || (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private func removeIfPresent(_ url: URL) throws {
        try removeIfPresent(url) { try fileManager.removeItem(at: $0) }
    }

    private func removeIfPresent(
        _ url: URL,
        using removeItem: (URL) throws -> Void
    ) throws {
        if directoryEntryExists(at: url) {
            try removeItem(url)
        }
    }

    private func sha256HexDigest(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let data = handle.readData(ofLength: 1_048_576)
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func fileSize(at url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}
