import Foundation
import QuillNoteCore

enum SpeakerLabelRuntimeError: Error, Equatable {
    case unavailable
    case failed
}

/// Runs the bundled `quill-speakers` helper, which finds the speakers and the
/// word times in a recording on this Mac (#190).
struct SpeakerLabelRuntime: Sendable {
    let helperURL: URL

    /// Nil where speaker labels can't run: macOS 13, an Intel Mac, or a build
    /// without the helper.
    static func bundled(_ bundle: Bundle = .main) -> SpeakerLabelRuntime? {
        #if arch(arm64)
        guard #available(macOS 14, *),
              let url = bundle.url(forResource: "quill-speakers", withExtension: nil, subdirectory: "speakers"),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return SpeakerLabelRuntime(helperURL: url)
        #else
        return nil
        #endif
    }

    /// The word model knows languages, not scripts or regions: "zh" for
    /// "zh-Hans". Nil lets it find the language itself.
    static func modelLanguage(_ code: String?) -> String? {
        guard let primary = code?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased(),
              primary != "auto" else { return nil }
        return primary
    }

    /// What the word model knows. In any other language its words wouldn't
    /// match the transcript.
    private static let languages: Set<String> = [
        "en", "fr", "de", "es", "it", "pt", "nl", "pl", "el", "ar", "ja", "zh", "vi", "ko",
    ]

    /// True when the language isn't known, so the model finds it itself.
    static func supports(language code: String?) -> Bool {
        modelLanguage(code).map(languages.contains) ?? true
    }

    /// The fraction in one of the helper's progress lines.
    static func progress(inLine line: some StringProtocol) -> Double? {
        guard line.hasPrefix("progress "), let value = Double(line.dropFirst(9)), (0...1).contains(value)
        else { return nil }
        return value
    }

    private struct Output: Decodable {
        let version: Int
        let duration: Double
        let segments: [SpeakerTimeline.Segment]
        let words: [SpeakerTimeline.Word]
    }

    func timeline(
        audioURL: URL, models: SpeakerLabelModelStore, languageCode: String?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> SpeakerTimeline {
        // The result holds what was said: a folder only this user can read,
        // gone when this returns.
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("quill-speakers-\(UUID().uuidString)")
        do {
            try manager.createDirectory(
                at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { throw SpeakerLabelRuntimeError.failed }
        defer { try? manager.removeItem(at: folder) }
        let outputURL = folder.appendingPathComponent("result.json")

        let process = Process()
        process.executableURL = helperURL
        process.arguments = [
            "--audio", audioURL.path,
            "--speaker-model", models.speakerModelDirectory.path,
            "--word-model", models.wordModelDirectory.path,
            "--output", outputURL.path,
        ]
        if let language = Self.modelLanguage(languageCode) { process.arguments? += ["--language", language] }
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": manager.homeDirectoryForCurrentUser.path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let run = HelperRun(process)
        let status: Int32 = try await withTaskCancellationHandler {
            try run.start()
            for try await line in output.fileHandleForReading.bytes.lines {
                if let value = Self.progress(inLine: line) { progress(value) }
            }
            return await run.exitStatus()
        } onCancel: {
            run.stop()
        }
        try Task.checkCancellation()
        guard status == 0, let data = try? Data(contentsOf: outputURL),
              let result = try? JSONDecoder().decode(Output.self, from: data), result.version == 1
        else { throw SpeakerLabelRuntimeError.failed }
        return SpeakerTimeline(duration: result.duration, segments: result.segments, words: result.words)
    }

    /// One run of the helper, which a cancellation can stop from any thread,
    /// even before it starts.
    private final class HelperRun: @unchecked Sendable {
        private let process: Process
        private let lock = NSLock()
        private var isStopped = false
        private var hasExited = false
        private var waiter: CheckedContinuation<Int32, Never>?

        init(_ process: Process) {
            self.process = process
            process.terminationHandler = { [weak self] process in self?.exited(process.terminationStatus) }
        }

        func start() throws {
            lock.lock()
            defer { lock.unlock() }
            guard !isStopped else { throw CancellationError() }
            do { try process.run() } catch { throw SpeakerLabelRuntimeError.failed }
        }

        func stop() {
            lock.lock()
            defer { lock.unlock() }
            isStopped = true
            if process.isRunning { process.terminate() }
        }

        func exitStatus() async -> Int32 {
            await withCheckedContinuation { continuation in
                lock.lock()
                if hasExited {
                    lock.unlock()
                    continuation.resume(returning: process.terminationStatus)
                } else {
                    waiter = continuation
                    lock.unlock()
                }
            }
        }

        private func exited(_ status: Int32) {
            lock.lock()
            hasExited = true
            let waiter = waiter
            self.waiter = nil
            lock.unlock()
            waiter?.resume(returning: status)
        }
    }
}
