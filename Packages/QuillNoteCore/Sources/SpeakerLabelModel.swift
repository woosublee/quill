import CryptoKit
import Foundation

/// One file of the speaker-label models, pinned to a commit and checked by
/// its SHA-256 before it's used.
public struct SpeakerLabelModelFile: Equatable, Sendable {
    public enum Source: Sendable {
        /// Nemotron 3 Diarization (OpenMDW 1.1): who speaks when.
        case speaker
        /// Cohere Transcribe 2.0 Nano (Apache 2.0): when each word is said.
        case word

        public var repository: String {
            switch self {
            case .speaker: "FluidInference/nemotron-3-diarization-coreml"
            case .word: "FluidInference/cohere-transcribe-2.0-nano-coreml"
            }
        }

        public var revision: String {
            switch self {
            case .speaker: "25a90f97f254428d4b30374b76af9c74fdee8327"
            case .word: "79acae34e5ca9a7f6c21615788db8fd67305423e"
            }
        }
    }

    public let source: Source
    public let remotePath: String
    /// Where it goes below the model's folder.
    public let path: String
    public let bytes: Int64
    public let sha256: String

    public init(source: Source, remotePath: String, path: String, bytes: Int64, sha256: String) {
        self.source = source
        self.remotePath = remotePath
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
    }

    public var downloadURL: URL {
        URL(string: "https://huggingface.co/\(source.repository)/resolve/\(source.revision)/\(remotePath)")!
    }
}

/// The two models speaker labels need (#190), downloaded and deleted as one.
public enum SpeakerLabelModel {
    public static let displayName = "Nemotron 3 Diarization"
    /// The most people the model tells apart in one recording.
    public static let maximumSpeakers = 8
    /// The folder name changes with the files, so an app update never mixes
    /// versions.
    public static let folderName = "nemotron-3-diarization-1"

    public static var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    public static let files: [SpeakerLabelModelFile] = [
        .init(source: .speaker, remotePath: "learnable_sil_emb.bin", path: "speaker/learnable_sil_emb.bin", bytes: 2_048, sha256: "d4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7"),
        .init(source: .speaker, remotePath: "monolithic/v2/Nemotron3Diarizer_offline.mlmodelc/analytics/coremldata.bin", path: "speaker/Nemotron3Diarizer_offline.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "491594df92282a4f2cef65e96d236e210a5c4627063e37e822ec858aaaad416d"),
        .init(source: .speaker, remotePath: "monolithic/v2/Nemotron3Diarizer_offline.mlmodelc/coremldata.bin", path: "speaker/Nemotron3Diarizer_offline.mlmodelc/coremldata.bin", bytes: 758, sha256: "8b790c919c65744648c17290a26d3371e0e55db655310e7f8445080757b0bf08"),
        .init(source: .speaker, remotePath: "monolithic/v2/Nemotron3Diarizer_offline.mlmodelc/model.mil", path: "speaker/Nemotron3Diarizer_offline.mlmodelc/model.mil", bytes: 505_274, sha256: "ea5673d9e9ec785e7c8fb628acd82f9f86214c46b6584eaacdb6faddcb3f0277"),
        .init(source: .speaker, remotePath: "monolithic/v2/Nemotron3Diarizer_offline.mlmodelc/weights/weight.bin", path: "speaker/Nemotron3Diarizer_offline.mlmodelc/weights/weight.bin", bytes: 198_654_080, sha256: "bab76e5f190d0e4a4e174e7fcb1e9beea58c6b2be56e665e2cac8fba6d10f7f1"),
        .init(source: .word, remotePath: "q8/alignment_tokenizer.json", path: "words/alignment_tokenizer.json", bytes: 1_639_617, sha256: "f8cc0473d6eddf38289a2084c3a12bbf211911ff95819fe5f3ee43c113bb1587"),
        .init(source: .word, remotePath: "q8/cohere_alignment_head.mlmodelc/analytics/coremldata.bin", path: "words/cohere_alignment_head.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "80194757ad5bf93ade57a102ee9c1dd9af4537eb0d7090d47fcd88b0c2100f4f"),
        .init(source: .word, remotePath: "q8/cohere_alignment_head.mlmodelc/coremldata.bin", path: "words/cohere_alignment_head.mlmodelc/coremldata.bin", bytes: 738, sha256: "3477c0b78200a83872070a506e9dd0ab75118866750d23a3dccd5e35e4960abe"),
        .init(source: .word, remotePath: "q8/cohere_alignment_head.mlmodelc/metadata.json", path: "words/cohere_alignment_head.mlmodelc/metadata.json", bytes: 3_485, sha256: "55194e468d8359eb432a81b07a4cabe459aeaac8b75d777457e10eb862c206b3"),
        .init(source: .word, remotePath: "q8/cohere_alignment_head.mlmodelc/model.mil", path: "words/cohere_alignment_head.mlmodelc/model.mil", bytes: 55_308, sha256: "7574ddbac4741b9bcd635998a5f2f1111e0d191db3e5e971de5c6fc900e54561"),
        .init(source: .word, remotePath: "q8/cohere_alignment_head.mlmodelc/weights/weight.bin", path: "words/cohere_alignment_head.mlmodelc/weights/weight.bin", bytes: 53_796_416, sha256: "f7d7d7f7b0554a406c1955d85b8a018df8e9460b08c18aae1d60f19a93540f2e"),
        .init(source: .word, remotePath: "q8/cohere_cross_kv.mlmodelc/analytics/coremldata.bin", path: "words/cohere_cross_kv.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "d0a57fa09e967b8dc6cf4c7eee3f18573851e5fad59f88ec8d9342c87e544393"),
        .init(source: .word, remotePath: "q8/cohere_cross_kv.mlmodelc/coremldata.bin", path: "words/cohere_cross_kv.mlmodelc/coremldata.bin", bytes: 708, sha256: "31d91870cebca71a254aaac74d610a9bfb5255a69e35314b0c4acaf1979fdf56"),
        .init(source: .word, remotePath: "q8/cohere_cross_kv.mlmodelc/metadata.json", path: "words/cohere_cross_kv.mlmodelc/metadata.json", bytes: 4_245, sha256: "1a6b24a3e0a9061e104950c7cb67f4aba648f8318973b8477b7ed9abc6392bff"),
        .init(source: .word, remotePath: "q8/cohere_cross_kv.mlmodelc/model.mil", path: "words/cohere_cross_kv.mlmodelc/model.mil", bytes: 22_127, sha256: "3da561cffc85ae35d080fd3183a937de2d68f98b15a1b5904d47cc5bb928ed9f"),
        .init(source: .word, remotePath: "q8/cohere_cross_kv.mlmodelc/weights/weight.bin", path: "words/cohere_cross_kv.mlmodelc/weights/weight.bin", bytes: 16_781_184, sha256: "9bb78b81803bcbf2e4d194dfebf2e84a96359fc56d94404bab3a80b661d328d7"),
        .init(source: .word, remotePath: "q8/cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin", path: "words/cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "a41164899ccfa5303fe62d87796f4bf5df43bb415d72abc46f7b88c8b9d0cb08"),
        .init(source: .word, remotePath: "q8/cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin", path: "words/cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin", bytes: 1_127, sha256: "00c43be36ed504cc3a3b32c1e7b16e8ed41c9d8e55fdcf4a16f7def5a191cbba"),
        .init(source: .word, remotePath: "q8/cohere_decoder_cache_external_v4.mlmodelc/metadata.json", path: "words/cohere_decoder_cache_external_v4.mlmodelc/metadata.json", bytes: 8_703, sha256: "75d4b5b4eaa8b5f590ec34092cb14fbf9b48de09f726930c09ddceb14c357008"),
        .init(source: .word, remotePath: "q8/cohere_decoder_cache_external_v4.mlmodelc/model.mil", path: "words/cohere_decoder_cache_external_v4.mlmodelc/model.mil", bytes: 193_766, sha256: "e01bc229146924fb5a8f5aa72f104dfd263ebe360189cc4a99815296ce29d386"),
        .init(source: .word, remotePath: "q8/cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin", path: "words/cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin", bytes: 167_981_120, sha256: "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"),
        .init(source: .word, remotePath: "q8/cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", path: "words/cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287"),
        .init(source: .word, remotePath: "q8/cohere_encoder_v3.mlmodelc/coremldata.bin", path: "words/cohere_encoder_v3.mlmodelc/coremldata.bin", bytes: 758, sha256: "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192"),
        .init(source: .word, remotePath: "q8/cohere_encoder_v3.mlmodelc/metadata.json", path: "words/cohere_encoder_v3.mlmodelc/metadata.json", bytes: 3_600, sha256: "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab"),
        .init(source: .word, remotePath: "q8/cohere_encoder_v3.mlmodelc/model.mil", path: "words/cohere_encoder_v3.mlmodelc/model.mil", bytes: 1_276_775, sha256: "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a"),
        .init(source: .word, remotePath: "q8/cohere_encoder_v3.mlmodelc/weights/weight.bin", path: "words/cohere_encoder_v3.mlmodelc/weights/weight.bin", bytes: 359_977_728, sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
        .init(source: .word, remotePath: "q8/vocab.json", path: "words/vocab.json", bytes: 322_131, sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
    ]
}

/// Where the models are on this device.
public struct SpeakerLabelModelStore: Sendable {
    public let rootDirectory: URL
    public let files: [SpeakerLabelModelFile]

    public init(rootDirectory: URL, files: [SpeakerLabelModelFile] = SpeakerLabelModel.files) {
        self.rootDirectory = rootDirectory
        self.files = files
    }

    public var modelDirectory: URL {
        rootDirectory.appendingPathComponent(SpeakerLabelModel.folderName, isDirectory: true)
    }

    /// The download builds the folder here and moves it into place once every
    /// file has been checked, so `modelDirectory` is always complete.
    public var partialDirectory: URL {
        rootDirectory.appendingPathComponent(SpeakerLabelModel.folderName + ".partial", isDirectory: true)
    }

    public var speakerModelDirectory: URL { modelDirectory.appendingPathComponent("speaker", isDirectory: true) }
    public var wordModelDirectory: URL { modelDirectory.appendingPathComponent("words", isDirectory: true) }

    /// Every file is there with its size. Their contents were checked when
    /// they were downloaded.
    public var isInstalled: Bool {
        files.allSatisfy { Self.size(of: modelDirectory.appendingPathComponent($0.path)) == $0.bytes }
    }

    public var hasPartial: Bool { FileManager.default.fileExists(atPath: partialDirectory.path) }

    public func deletePartial() { try? FileManager.default.removeItem(at: partialDirectory) }

    public func delete() throws {
        for directory in [modelDirectory, partialDirectory]
        where FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    public static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64
    }

    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public enum SpeakerLabelModelInstallError: Error, Equatable {
    case download
    /// A file isn't the one this version of Quill expects.
    case verification
    case noSpace
}

/// Downloads the models one file after another. A file already downloaded and
/// checked is kept, so trying again continues where it stopped.
public struct SpeakerLabelModelInstaller: Sendable {
    public typealias Download = @Sendable (URL, URL, @escaping @Sendable (Int64) -> Void) async throws -> Void

    public let store: SpeakerLabelModelStore
    public let download: Download

    public init(store: SpeakerLabelModelStore, download: @escaping Download = SpeakerLabelModelInstaller.urlSessionDownload) {
        self.store = store
        self.download = download
    }

    /// `progress` gets the bytes downloaded so far, of `totalBytes`.
    public func install(progress: @escaping @Sendable (Int64) -> Void) async throws {
        let manager = FileManager.default
        guard !store.isInstalled else { return }
        do { try manager.createDirectory(at: store.partialDirectory, withIntermediateDirectories: true) } catch {
            throw Self.isOutOfSpace(error)
                ? SpeakerLabelModelInstallError.noSpace : SpeakerLabelModelInstallError.download
        }
        var finished: Int64 = 0
        for file in store.files {
            try Task.checkCancellation()
            let destination = store.partialDirectory.appendingPathComponent(file.path)
            if try !isGood(file, at: destination) {
                try? manager.createDirectory(
                    at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? manager.removeItem(at: destination)
                let before = finished
                do {
                    try await download(file.downloadURL, destination) { progress(before + min($0, file.bytes)) }
                } catch {
                    try Task.checkCancellation()
                    throw Self.isOutOfSpace(error)
                        ? SpeakerLabelModelInstallError.noSpace : SpeakerLabelModelInstallError.download
                }
                try Task.checkCancellation()
                guard try isGood(file, at: destination) else {
                    try? manager.removeItem(at: destination)
                    throw SpeakerLabelModelInstallError.verification
                }
            }
            finished += file.bytes
            progress(finished)
        }
        // Hashing the last file doesn't notice a cancel.
        try Task.checkCancellation()
        do {
            try? manager.removeItem(at: store.modelDirectory)
            try manager.moveItem(at: store.partialDirectory, to: store.modelDirectory)
        } catch { throw SpeakerLabelModelInstallError.download }
    }

    private func isGood(_ file: SpeakerLabelModelFile, at url: URL) throws -> Bool {
        guard SpeakerLabelModelStore.size(of: url) == file.bytes else { return false }
        return (try? SpeakerLabelModelStore.sha256(of: url)) == file.sha256
    }

    private static func isOutOfSpace(_ error: Error) -> Bool {
        var next: NSError? = error as NSError
        while let current = next {
            if current.domain == NSPOSIXErrorDomain, current.code == Int(ENOSPC) { return true }
            if current.domain == NSCocoaErrorDomain, current.code == NSFileWriteOutOfSpaceError { return true }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    public static let urlSessionDownload: Download = { source, destination, progress in
        let delegate = DownloadProgress(report: progress)
        let (file, response) = try await URLSession.shared.download(from: source, delegate: delegate)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: file)
            throw SpeakerLabelModelInstallError.download
        }
        try FileManager.default.moveItem(at: file, to: destination)
    }

    /// The async download reports nothing on its own; its task's progress does.
    private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: @Sendable (Int64) -> Void
        private var observation: NSKeyValueObservation?

        init(report: @escaping @Sendable (Int64) -> Void) { self.report = report }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.observe(\.countOfBytesReceived) { [report] task, _ in report(task.countOfBytesReceived) }
        }
    }
}
