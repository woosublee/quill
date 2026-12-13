import Foundation
import QuillAITextCore
import QuillAudioFormatCore
import QuillUserIssueCore

enum NativeWhisperRuntimeError: LocalizedError, Equatable {
    case runnerNotFound(String)
    case modelNotFound(String)
    case audioNotReadable(String)
    case processFailed(exitCode: Int32, output: String)
    case noTranscript(output: String)

    var errorDescription: String? {
        switch self {
        case .runnerNotFound:
            return "Local Whisper runtime is not available in this app build."
        case .modelNotFound:
            return "Local Whisper model is not installed yet."
        case .audioNotReadable:
            return "Local Whisper could not read this recording."
        case .processFailed:
            return "Local Whisper failed while transcribing this recording."
        case .noTranscript:
            return "Local Whisper produced no transcript."
        }
    }

    var technicalDetails: String {
        switch self {
        case .runnerNotFound(let path): return "Runner not found or not executable: \(path)"
        case .modelNotFound(let path): return "Model file not found: \(path)"
        case .audioNotReadable(let path): return "Audio file missing, empty, or unreadable: \(path)"
        case .processFailed(let exitCode, let output): return "Exit code \(exitCode). Output: \(output)"
        case .noTranscript(let output): return "No transcript. Output: \(output)"
        }
    }

    func userIssue(modelID: String) -> QuillUserIssueError {
        let code: QuillUserIssueCode
        let processExitCode: Int32?
        switch self {
        case .runnerNotFound:
            code = .localRuntimeMissing
            processExitCode = nil
        case .modelNotFound:
            code = .localModelMissing
            processExitCode = nil
        case .audioNotReadable:
            code = .audioUnreadable
            processExitCode = nil
        case .processFailed(let exitCode, _):
            code = .localTranscriptionFailed
            processExitCode = exitCode
        case .noTranscript:
            code = .localTranscriptionFailed
            processExitCode = nil
        }
        return QuillUserIssueError.local(
            code: code,
            backend: "Native Whisper",
            modelID: modelID,
            processExitCode: processExitCode,
            diagnostic: technicalDetails
        )
    }
}

/// How far whisper-cli has got, read from the progress lines `-pp` writes to
/// standard error. Only the number is read; those lines hold no transcript.
enum NativeWhisperProgress {
    /// Where the current transcription reports its percent. It runs in the
    /// task that starts the transcription, so only a caller that shows
    /// progress sets it (#798).
    @TaskLocal static var report: (@Sendable (Int) -> Void)?

    private static let linePrefix = "whisper_print_progress_callback:"

    static func isProgressLine(_ line: some StringProtocol) -> Bool {
        line.hasPrefix(linePrefix)
    }

    /// The percent in one progress line, or nil for any other line.
    static func percent(inLine line: some StringProtocol) -> Int? {
        guard isProgressLine(line), let separator = line.lastIndex(of: "=") else { return nil }
        let value = line[line.index(after: separator)...]
            .trimmingCharacters(in: .whitespaces)
        guard value.hasSuffix("%"), let percent = Int(value.dropLast()),
              (0...100).contains(percent) else { return nil }
        return percent
    }

    /// Standard error without the progress lines, so failure details stay
    /// the engine's own messages.
    static func removingProgressLines(from text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !isProgressLine($0) }
            .joined(separator: "\n")
    }

    /// Splits standard error into lines as it arrives. A chunk can end in the
    /// middle of a line.
    struct LineReader {
        private var pending = Data()

        mutating func percents(in chunk: Data) -> [Int] {
            pending.append(chunk)
            var percents: [Int] = []
            while let end = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
                pending = Data(pending[pending.index(after: end)...])
                if let percent = NativeWhisperProgress.percent(inLine: line) { percents.append(percent) }
            }
            return percents
        }
    }
}

struct NativeWhisperRuntime {
    let runnerURL: URL
    let fileManager: FileManager

    init(
        runnerURL: URL = NativeWhisperRuntime.defaultRunnerURL() ?? URL(fileURLWithPath: "/__missing_whisper_cli__"),
        fileManager: FileManager = .default
    ) {
        self.runnerURL = runnerURL
        self.fileManager = fileManager
    }

    static func defaultRunnerURL(bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: "whisper-cli", withExtension: nil, subdirectory: "whisper")
    }

    func validateRunnerAndModel(modelURL: URL) throws {
        guard fileManager.isExecutableFile(atPath: runnerURL.path) else {
            throw NativeWhisperRuntimeError.runnerNotFound(runnerURL.path)
        }
        guard fileManager.fileExists(atPath: modelURL.path), fileManager.isReadableFile(atPath: modelURL.path) else {
            throw NativeWhisperRuntimeError.modelNotFound(modelURL.path)
        }
    }

    func transcribe(audioURL: URL, modelURL: URL, languageCode: String?) async throws -> TranscriptionResult {
        // A detached task doesn't inherit task-local values.
        let reportProgress = NativeWhisperProgress.report
        let worker = Task.detached(priority: .userInitiated) {
            try validateRunnerAndModel(modelURL: modelURL)
            try validateAudio(at: audioURL)

            let outputBase = fileManager.temporaryDirectory
                .appendingPathComponent("quill-native-whisper-\(UUID().uuidString)")
            defer {
                try? fileManager.removeItem(at: outputBase.appendingPathExtension("json"))
                try? fileManager.removeItem(at: outputBase.appendingPathExtension("txt"))
            }

            let process = Process()
            process.executableURL = runnerURL
            var arguments = [
                "-m", modelURL.path,
                "-f", audioURL.path,
                "-mc", "0",
                "-oj",
                "-of", outputBase.path
            ]
            if reportProgress != nil { arguments.append("-pp") }
            let normalizedLanguage = languageCode?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let whisperLanguage = normalizedLanguage.flatMap { language in
                language.isEmpty ? nil : language
            } ?? "auto"
            arguments += ["-l", whisperLanguage]
            process.arguments = arguments
            process.environment = [
                "PATH": "/usr/bin:/bin",
                "HOME": fileManager.homeDirectoryForCurrentUser.path
            ]

            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr

            let processState = ProcessCancellationState(process: process)
            let exitObserver = ProcessExitObserver()
            process.terminationHandler = { _ in
                exitObserver.processDidExit()
            }
            try await withTaskCancellationHandler {
                try processState.run()
            } onCancel: {
                processState.terminateIfRunning()
            }
            let stdoutReader = Task.detached {
                Self.decodedOutput(stdout.fileHandleForReading.readDataToEndOfFile())
            }
            let stderrReader = Task.detached {
                let handle = stderr.fileHandleForReading
                var output = Data()
                var lines = NativeWhisperProgress.LineReader()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    output.append(chunk)
                    for percent in lines.percents(in: chunk) { reportProgress?(percent) }
                }
                return NativeWhisperProgress.removingProgressLines(from: Self.decodedOutput(output))
            }
            await withTaskCancellationHandler {
                await exitObserver.wait()
            } onCancel: {
                processState.terminateIfRunning()
            }
            try Task.checkCancellation()

            let stdoutText = await stdoutReader.value
            let stderrText = await stderrReader.value
            let combinedOutput = Self.summarizedOutput(stderrText.isEmpty ? stdoutText : stderrText)
            guard process.terminationStatus == 0 else {
                throw NativeWhisperRuntimeError.processFailed(exitCode: process.terminationStatus, output: combinedOutput)
            }

            // Text dropped as silence leaves nothing: that is the answer, not
            // a reason to read the same text back from standard output.
            if let jsonTranscript = Self.transcriptFromJSON(
                at: outputBase.appendingPathExtension("json"),
                audioURL: audioURL
            ), !jsonTranscript.text.isEmpty || jsonTranscript.droppedSilentText {
                return TranscriptionResult(
                    text: jsonTranscript.text,
                    spokenLanguage: SpokenLanguageResolver.resolve(
                        requestedLanguageCode: languageCode ?? "auto",
                        engineLanguageCode: jsonTranscript.languageCode,
                        transcript: jsonTranscript.text
                    )
                )
            }
            let stdoutTranscript = Self.normalizedTranscript(stdoutText)
            if !stdoutTranscript.isEmpty {
                return TranscriptionResult(
                    text: stdoutTranscript,
                    spokenLanguage: SpokenLanguageResolver.resolve(
                        requestedLanguageCode: languageCode ?? "auto",
                        engineLanguageCode: nil,
                        transcript: stdoutTranscript
                    )
                )
            }
            throw NativeWhisperRuntimeError.noTranscript(output: combinedOutput)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private func validateAudio(at url: URL) throws {
        guard fileManager.isReadableFile(atPath: url.path), fileSize(at: url) > 0 else {
            throw NativeWhisperRuntimeError.audioNotReadable(url.path)
        }
    }

    private func fileSize(at url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    private final class ProcessCancellationState: @unchecked Sendable {
        private let lock = NSLock()
        private let process: Process

        init(process: Process) {
            self.process = process
        }

        func run() throws {
            lock.lock()
            defer { lock.unlock() }
            try Task.checkCancellation()
            try process.run()
        }

        func terminateIfRunning() {
            lock.lock()
            defer { lock.unlock() }
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private final class ProcessExitObserver {
        private let lock = NSLock()
        private var didExit = false
        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            await withCheckedContinuation { continuation in
                let continuationToResume: CheckedContinuation<Void, Never>?
                lock.lock()
                if didExit {
                    continuationToResume = continuation
                } else {
                    self.continuation = continuation
                    continuationToResume = nil
                }
                lock.unlock()
                continuationToResume?.resume()
            }
        }

        func processDidExit() {
            let continuationToResume: CheckedContinuation<Void, Never>?
            lock.lock()
            didExit = true
            continuationToResume = continuation
            continuation = nil
            lock.unlock()
            continuationToResume?.resume()
        }
    }

    private struct JSONTranscript {
        let text: String
        let languageCode: String?
        let droppedSilentText: Bool
    }

    private struct WhisperCLIJSONV191: Decodable {
        struct Result: Decodable {
            let language: String?
        }

        struct Segment: Decodable {
            struct Offsets: Decodable {
                let from: Int64
                let to: Int64
            }

            let text: String?
            /// Milliseconds from the start of the recording.
            let offsets: Offsets?
        }

        let result: Result?
        let transcription: [Segment]?

        // Older bundled helpers wrote these at the root. Keep their saved
        // output readable while preferring the `result` shape of the bundled helper (`WHISPER_CPP_VERSION`).
        let text: String?
        let language: String?
    }

    /// Whisper's times can be slightly off, so a short reply next to a pause
    /// may be timed just inside it. Text this close to any sound stays.
    private static let silenceMarginMilliseconds: Int64 = 500

    /// Whisper writes subtitle credits and thanks for stretches with no sound
    /// (#960), so text timed well inside silence isn't speech. Text without
    /// times, or whose audio can't be checked, stays.
    private static func isTimedInSilence(
        _ segment: WhisperCLIJSONV191.Segment,
        audioURL: URL
    ) -> Bool {
        guard let offsets = segment.offsets, offsets.from >= 0,
              offsets.from <= offsets.to,
              offsets.to < Int64.max - silenceMarginMilliseconds else { return false }
        return (try? CanonicalPCM16WAV.isSilent(
            at: audioURL,
            milliseconds: max(0, offsets.from - silenceMarginMilliseconds)
                ..< offsets.to + silenceMarginMilliseconds
        )) ?? false
    }

    private static func transcriptFromJSON(at url: URL, audioURL: URL) -> JSONTranscript? {
        guard let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(
                WhisperCLIJSONV191.self,
                from: Data(decodedOutput(data).utf8)
              ) else {
            return nil
        }
        let segments = payload.transcription?.filter { !isTimedInSilence($0, audioURL: audioURL) }
        let rawText = payload.text ?? segments?
            .compactMap(\.text)
            .map(WhisperDialogueDashes.removed(from:))
            .joined(separator: " ")
        guard let rawText else { return nil }
        return JSONTranscript(
            text: normalizedTranscript(rawText),
            languageCode: payload.result?.language ?? payload.language,
            droppedSilentText: payload.text == nil
                && segments?.count != payload.transcription?.count
        )
    }

    /// whisper-cli can cut a multi-byte character at a token boundary and
    /// write invalid UTF-8. Strict decoding would reject the whole output, so
    /// decode leniently and drop the broken character instead. A character
    /// split across two segments (or output lines) is dropped as well; losing
    /// one character is preferred to failing the whole transcription.
    private static func decodedOutput(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\u{FFFD}", with: "")
    }

    private static func normalizedTranscript(_ text: String) -> String {
        TranscriptTextNormalizer.normalized(
            WhisperDialogueDashes.removed(from: text),
            removingTimestampPrefixes: true
        )
    }

    private static func summarizedOutput(_ text: String) -> String {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").map(String.init)
        guard !lines.isEmpty else { return "" }
        if lines.count <= 8 { return lines.joined(separator: "\n") }
        let head = lines.prefix(4)
        let tail = lines.suffix(4)
        return (head + ["... (\(lines.count - 8) more lines)"] + tail).joined(separator: "\n")
    }
}

/// Whisper marks speaker turns subtitle-style: "-네, 확인했습니다. -그럼 …".
/// Remove those dashes and keep real hyphens.
///
/// Only the ASCII hyphen-minus is a turn marker; en and em dashes are real
/// punctuation. It is removed only where a speaker turn starts: at the start
/// of a segment or output line (after an optional `[timestamp]`), or after a
/// sentence end (`.`, `?`, `!`, `…`) and whitespace. A dash before a digit,
/// even with a space between, is kept, so "-5도" and "- 5도" survive. Hyphens
/// inside words and ranges ("e-mail", "Wi-Fi", "3-4") are never at those
/// positions. Whisper does not produce Markdown, so a leading "- " is a turn
/// marker too.
enum WhisperDialogueDashes {
    static func removed(from text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                String(line)
                    .replacingOccurrences(
                        of: #"^(\s*(?:\[[^\]]*\]\s*)?)-+(?!\s*\d)\s*"#,
                        with: "$1",
                        options: .regularExpression
                    )
                    .replacingOccurrences(
                        of: #"([.?!…])\s+-+(?!\s*\d)\s*"#,
                        with: "$1 ",
                        options: .regularExpression
                    )
            }
            .joined(separator: "\n")
    }
}
