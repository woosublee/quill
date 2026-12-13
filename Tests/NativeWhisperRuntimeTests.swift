import Foundation
import QuillAITextCore
import QuillAudioFormatCore
import QuillUserIssueCore

@main
struct NativeWhisperRuntimeTests {
    static func main() async throws {
        try await testRuntimeReturnsStdoutTranscript()
        try await testRuntimeReportsProgressFromStandardError()
        try await testRuntimeLeavesProgressOutOfFailureDetails()
        try await testRuntimeAsksForProgressOnlyWhenSomeoneReadsIt()
        testProgressLineParsing()
        try await testRuntimeReadsOutputJSONLanguage()
        try await testRuntimeNormalizesOutputJSONText()
        try await testRuntimeRemovesDialogueDashesFromOutputJSON()
        try await testRuntimeRemovesDialogueDashesFromStdout()
        testDialogueDashCleanupKeepsRealHyphens()
        try await testRuntimeKeepsOutputJSONWithInvalidUTF8Bytes()
        try await testRuntimeKeepsStdoutWithInvalidUTF8Bytes()
        try await testRuntimeRejectsPunctuationOnlyOutputJSON()
        try await testRuntimeDropsTextTimedInSilence()
        try await testRuntimeReturnsNoTextForASilentRecording()
        try await testRuntimeUsesTimestampDecodingKeepsGPUEnabledAndDisablesTextContext()
        try await testRuntimePassesExplicitLanguage()
        try await testRuntimeRejectsMissingRunner()
        try await testRuntimeRejectsMissingModel()
        try await testRuntimeRejectsMissingAudio()
        try testRuntimePreflightsRunnerAndModel()
        try await testRuntimeReportsNonZeroExitWithTailDetails()
        try testRuntimeErrorsMapToSafeUserIssues()
        try await testRuntimeTerminatesHelperOnCancellation()
        print("NativeWhisperRuntimeTests passed")
    }

    /// #798: real whisper-cli lines, read as they arrive, ending at the last one.
    private static func testRuntimeReportsProgressFromStandardError() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        case " $* " in *" -pp "*) ;; *) echo "missing -pp" >&2; exit 3 ;; esac
        echo "whisper_full_with_state: synthetic log line" >&2
        echo "whisper_print_progress_callback: progress =   5%" >&2
        printf "whisper_print_progress_callback: prog" >&2
        printf "ress =  50%%\\n" >&2
        echo "whisper_print_progress_callback: progress = 100%" >&2
        echo "hello from native whisper"
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)
        let seen = NativeWhisperProgressRecorder()

        let result = try await NativeWhisperProgress.$report.withValue({ seen.record($0) }) {
            try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: "en")
        }

        assert(result.text == "hello from native whisper")
        assert(seen.values == [5, 50, 100], "\(seen.values)")
    }

    private static func testRuntimeLeavesProgressOutOfFailureDetails() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        echo "whisper_print_progress_callback: progress =   5%" >&2
        echo "synthetic engine failure" >&2
        exit 4
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        do {
            _ = try await NativeWhisperRuntime(runnerURL: helper)
                .transcribe(audioURL: audio, modelURL: model, languageCode: "en")
            assertionFailure("expected a failure")
        } catch NativeWhisperRuntimeError.processFailed(_, let output) {
            assert(output == "synthetic engine failure", output)
        }
    }

    private static func testRuntimeAsksForProgressOnlyWhenSomeoneReadsIt() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        case " $* " in *" -pp "*) echo "asked" ;; *) echo "not asked" ;; esac
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let result = try await NativeWhisperRuntime(runnerURL: helper)
            .transcribe(audioURL: audio, modelURL: model, languageCode: "en")
        assert(result.text == "not asked", result.text)
    }

    private static func testProgressLineParsing() {
        assert(NativeWhisperProgress.percent(inLine: "whisper_print_progress_callback: progress = 100%") == 100)
        assert(NativeWhisperProgress.percent(inLine: "whisper_print_progress_callback: progress =   0%") == 0)
        assert(NativeWhisperProgress.percent(inLine: "whisper_print_progress_callback: progress = 101%") == nil)
        assert(NativeWhisperProgress.percent(inLine: "whisper_print_progress_callback: progress = many") == nil)
        assert(NativeWhisperProgress.percent(inLine: "synthetic text about progress = 50%") == nil)
    }

    private static func testRuntimeReturnsStdoutTranscript() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        echo "hello from native whisper"
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        let result = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: "en")

        assert(result.text == "hello from native whisper")
    }

    private static func testRuntimeReadsOutputJSONLanguage() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-of" ]; then
            shift
            printf '{"result":{"language":"ko"},"transcription":[{"text":"12345 ---"}]}' > "$1.json"
            exit 0
          fi
          shift
        done
        exit 2
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        let result = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: nil)

        assert(result.text == "12345 ---")
        assert(result.spokenLanguage == SpokenLanguageResolution(
            languageCode: "ko",
            source: .engineDetected
        ))
    }

    // whisper-cli can emit a multi-byte character cut at a token boundary.
    // One broken character must not discard the whole transcript.
    private static func testRuntimeKeepsOutputJSONWithInvalidUTF8Bytes() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-of" ]; then
            shift
            printf '{"result":{"language":"ko"},"transcription":[{"text":"안녕\\355\\225하세요"},{"text":" 반갑습니다"}]}' > "$1.json"
            exit 0
          fi
          shift
        done
        exit 2
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        let result = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: "ko")

        assert(result.text == "안녕하세요 반갑습니다", "got \(result.text)")
        assert(!result.text.contains("\u{FFFD}"))
    }

    private static func testRuntimeKeepsStdoutWithInvalidUTF8Bytes() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        printf '안녕\\355\\225하세요\\n'
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        let result = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: "ko")

        assert(result.text == "안녕하세요", "got \(result.text)")
    }

    private static func testRuntimeNormalizesOutputJSONText() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-of" ]; then
            shift
            printf '{"result":{"language":"en"},"transcription":[{"text":"Wait...  really?!"}]}' > "$1.json"
            exit 0
          fi
          shift
        done
        exit 2
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        let result = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: nil)

        assert(result.text == "Wait. really?!")
    }

    private static func testRuntimeRemovesDialogueDashesFromOutputJSON() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-of" ]; then
            shift
            printf '{"result":{"language":"ko"},"transcription":[{"text":"-네, 확인했습니다. -그럼 다음 안건으로."},{"text":" - 좋아요."},{"text":" 메일은 e-mail로 3-4개 보낼게요."}]}' > "$1.json"
            exit 0
          fi
          shift
        done
        exit 2
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        let result = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: "ko")

        assert(result.text == "네, 확인했습니다. 그럼 다음 안건으로. 좋아요. 메일은 e-mail로 3-4개 보낼게요.")
    }

    private static func testRuntimeRemovesDialogueDashesFromStdout() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        echo "[00:00:00.000 --> 00:00:02.000]   -네, 확인했습니다."
        echo "[00:00:02.000 --> 00:00:04.000]   -그럼 기온은 -5도예요."
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        let result = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: "ko")

        assert(result.text == "네, 확인했습니다. 그럼 기온은 -5도예요.")
    }

    private static func testDialogueDashCleanupKeepsRealHyphens() {
        let cases: [(String, String)] = [
            ("-네. -그럼요!", "네. 그럼요!"),
            ("- 네? - 맞아요.", "네? 맞아요."),
            ("— well, anyway. the U.S. — and Canada", "— well, anyway. the U.S. — and Canada"),
            ("- 5도예요. - 3도는요?", "- 5도예요. - 3도는요?"),
            ("정말요… -네", "정말요… 네"),
            ("Wi-Fi and e-mail", "Wi-Fi and e-mail"),
            ("Pages 3-4 and 10 - 12", "Pages 3-4 and 10 - 12"),
            ("-5도까지 내려가요. -3도는 괜찮아요.", "-5도까지 내려가요. -3도는 괜찮아요."),
            ("well - maybe", "well - maybe"),
        ]
        for (input, expected) in cases {
            let output = WhisperDialogueDashes.removed(from: input)
            assert(output == expected, "\(input) -> \(output)")
        }
    }

    private static func testRuntimeRejectsPunctuationOnlyOutputJSON() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-of" ]; then
            shift
            printf '{"result":{"language":"en"},"transcription":[{"text":"...?!"}]}' > "$1.json"
            exit 0
          fi
          shift
        done
        exit 2
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        do {
            _ = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: nil)
            assertionFailure("Expected punctuation-only JSON transcript rejection")
        } catch let error as NativeWhisperRuntimeError {
            guard case .noTranscript = error else {
                assertionFailure("Expected noTranscript, got \(error)")
                return
            }
        }
    }

    /// #960: Whisper writes subtitle-style text for stretches with no sound.
    /// Text timed at least half a second away from any sound goes; the rest stays.
    private static func testRuntimeDropsTextTimedInSilence() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        // Sound for 2 s, silence for 6 s, sound for 2 s.
        let audio = try writeRecording(root: root, soundSeconds: [0, 1, 8, 9], seconds: 10)
        let before = try Data(contentsOf: audio)
        let helper = try writeJSONHelper(root: root, segments: [
            (0, 2_000, "첫 문장."),
            // Words timed just inside the pause may belong to the sound.
            (2_300, 2_300, "네."),
            (2_600, 7_000, "자막 문구."),
            (5_000, 5_000, "감사합니다."),
            (7_000, 7_700, "맞아요."),
            (8_000, 10_000, "둘째 문장."),
            (12_000, 14_000, "끝을 넘긴 시간.")
        ])
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let result = try await NativeWhisperRuntime(runnerURL: helper)
            .transcribe(audioURL: audio, modelURL: model, languageCode: "ko")
        assert(result.text == "첫 문장. 네. 맞아요. 둘째 문장. 끝을 넘긴 시간.", "got \(result.text)")
        assert(try! Data(contentsOf: audio) == before, "the recording keeps its silence")

        // Without times, or with audio that can't be checked, nothing goes.
        let unreadable = try writeFile(root.appendingPathComponent("other.wav"), data: Data([2]))
        let kept = try await NativeWhisperRuntime(runnerURL: helper)
            .transcribe(audioURL: unreadable, modelURL: model, languageCode: "ko")
        assert(kept.text.contains("자막 문구."), "got \(kept.text)")
    }

    /// The helper also prints its text; that copy must not come back.
    private static func testRuntimeReturnsNoTextForASilentRecording() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try writeRecording(root: root, soundSeconds: [], seconds: 5)
        let helper = try writeJSONHelper(root: root, segments: [(0, 5_000, "자막 문구.")])
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let result = try await NativeWhisperRuntime(runnerURL: helper)
            .transcribe(audioURL: audio, modelURL: model, languageCode: "ko")
        assert(result.text.isEmpty, "got \(result.text)")
    }

    private static func writeRecording(root: URL, soundSeconds: Set<Int>, seconds: Int) throws -> URL {
        var data = try CanonicalPCM16WAV.header(dataByteCount: UInt32(seconds * 32_000))
        for second in 0..<seconds {
            let sample: Int16 = soundSeconds.contains(second) ? 2_000 : 0
            for _ in 0..<16_000 { withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) } }
        }
        return try writeFile(root.appendingPathComponent("recording.wav"), data: data)
    }

    private static func writeJSONHelper(root: URL, segments: [(Int, Int, String)]) throws -> URL {
        let json = segments
            .map { #"{"offsets":{"from":\#($0.0),"to":\#($0.1)},"text":" \#($0.2)"}"# }
            .joined(separator: ",")
        return try writeHelper(root: root, body: """
        #!/bin/sh
        echo "[00:00:00.000 --> 00:00:05.000]  자막 문구."
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-of" ]; then
            shift
            printf '%s' '{"result":{"language":"ko"},"transcription":[\(json)]}' > "$1.json"
            exit 0
          fi
          shift
        done
        exit 2
        """)
    }

    private static func testRuntimeUsesTimestampDecodingKeepsGPUEnabledAndDisablesTextContext() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let argsFile = root.appendingPathComponent("args.txt")
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        printf '%s\n' "$@" > "\(argsFile.path)"
        echo "ok"
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        _ = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: nil)

        let args = try String(contentsOf: argsFile, encoding: .utf8).split(separator: "\n").map(String.init)
        let maxContextIndex = args.firstIndex(of: "-mc")
        assert(maxContextIndex != nil, "Expected native whisper runtime to set max context")
        assert(args.dropFirst(maxContextIndex! + 1).first == "0", "Expected native whisper runtime to disable previous text conditioning")
        assert(!args.contains("-nt"), "Expected native whisper runtime to keep timestamp decoding enabled")
        assert(!args.contains("--no-timestamps"), "Expected native whisper runtime to keep timestamp decoding enabled")
        let languageIndex = args.firstIndex(of: "-l")
        assert(languageIndex != nil, "Expected native whisper runtime to pass a language argument")
        assert(
            args.dropFirst(languageIndex! + 1).first == "auto",
            "Expected Auto Detect to pass -l auto"
        )
        assert(!args.contains("-ng"), "Expected Native Whisper to keep GPU enabled")
        assert(!args.contains("--no-gpu"), "Expected Native Whisper to keep GPU enabled")
        assert(!args.contains("-ngl"), "Expected whisper-cli GPU policy, not generic layer offload")
    }

    private static func testRuntimePassesExplicitLanguage() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let argsFile = root.appendingPathComponent("args.txt")
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        printf '%s\n' "$@" > "\(argsFile.path)"
        echo "ok"
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        _ = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: " ko ")

        let args = try String(contentsOf: argsFile, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        let languageIndex = args.firstIndex(of: "-l")
        assert(languageIndex != nil, "Expected native whisper runtime to pass a language argument")
        assert(
            args.dropFirst(languageIndex! + 1).first == "ko",
            "Expected native whisper runtime to trim and pass the explicit language"
        )
    }

    private static func testRuntimeRejectsMissingRunner() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: root.appendingPathComponent("missing-helper"))

        do {
            _ = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: nil)
            assertionFailure("Expected missing runner error")
        } catch let error as NativeWhisperRuntimeError {
            assert(error == .runnerNotFound(runtime.runnerURL.path))
        }
    }

    private static func testRuntimeRejectsMissingModel() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: "#!/bin/sh\necho should-not-run\n")
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        do {
            _ = try await runtime.transcribe(audioURL: audio, modelURL: root.appendingPathComponent("missing.bin"), languageCode: nil)
            assertionFailure("Expected missing model error")
        } catch let error as NativeWhisperRuntimeError {
            assert(error == .modelNotFound(root.appendingPathComponent("missing.bin").path))
        }
    }

    private static func testRuntimeRejectsMissingAudio() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: "#!/bin/sh\necho should-not-run\n")
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        do {
            _ = try await runtime.transcribe(audioURL: root.appendingPathComponent("missing.wav"), modelURL: model, languageCode: nil)
            assertionFailure("Expected missing audio error")
        } catch let error as NativeWhisperRuntimeError {
            assert(error == .audioNotReadable(root.appendingPathComponent("missing.wav").path))
        }
    }

    private static func testRuntimePreflightsRunnerAndModel() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: "#!/bin/sh\necho should-not-run\n")
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        try runtime.validateRunnerAndModel(modelURL: model)

        do {
            try NativeWhisperRuntime(runnerURL: root.appendingPathComponent("missing-helper"))
                .validateRunnerAndModel(modelURL: model)
            assertionFailure("Expected missing runner error")
        } catch let error as NativeWhisperRuntimeError {
            assert(error == .runnerNotFound(root.appendingPathComponent("missing-helper").path))
        }

        do {
            try runtime.validateRunnerAndModel(modelURL: root.appendingPathComponent("missing.bin"))
            assertionFailure("Expected missing model error")
        } catch let error as NativeWhisperRuntimeError {
            assert(error == .modelNotFound(root.appendingPathComponent("missing.bin").path))
        }
    }

    private static func testRuntimeReportsNonZeroExitWithTailDetails() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        echo "first line" >&2
        echo "second line" >&2
        echo "final cause" >&2
        exit 7
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)

        do {
            _ = try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: nil)
            assertionFailure("Expected process failure")
        } catch let error as NativeWhisperRuntimeError {
            guard case .processFailed(let exitCode, let output) = error else {
                assertionFailure("Unexpected error: \(error)")
                return
            }
            assert(exitCode == 7)
            assert(output.contains("final cause"))
        }
    }

    private static func testRuntimeErrorsMapToSafeUserIssues() throws {
        let path = "/Users/example/private/model.bin"
        let output = "STDERR_MARKER sk-secret-api-key"
        let cases: [(NativeWhisperRuntimeError, QuillUserIssueCode, Int32?)] = [
            (.runnerNotFound(path), .localRuntimeMissing, nil),
            (.modelNotFound(path), .localModelMissing, nil),
            (.audioNotReadable(path), .audioUnreadable, nil),
            (.processFailed(exitCode: 7, output: output), .localTranscriptionFailed, 7),
            (.noTranscript(output: output), .localTranscriptionFailed, nil)
        ]

        for (runtimeError, expectedCode, expectedExitCode) in cases {
            let issue = runtimeError.userIssue(modelID: "ggml-large-v3-turbo")
            assert(issue.record.code == expectedCode)
            assert(issue.record.context.localBackend == "Native Whisper")
            assert(issue.record.context.modelID == "ggml-large-v3-turbo")
            assert(issue.record.context.processExitCode == expectedExitCode)
            let persisted = try issue.record.encodedStatus()
            assert(!persisted.contains(path))
            assert(!persisted.contains(output))
            assert(issue.privateDiagnostic.contains(runtimeError.technicalDetails))
        }
    }

    private static func testRuntimeTerminatesHelperOnCancellation() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pidFile = root.appendingPathComponent("helper.pid")
        let helper = try writeHelper(root: root, body: """
        #!/bin/sh
        echo $$ > "\(pidFile.path)"
        while true; do sleep 1; done
        """)
        let model = try writeFile(root.appendingPathComponent("model.bin"), data: Data([1]))
        let audio = try writeFile(root.appendingPathComponent("audio.wav"), data: Data([2]))
        let runtime = NativeWhisperRuntime(runnerURL: helper)
        let task = Task {
            try await runtime.transcribe(audioURL: audio, modelURL: model, languageCode: nil)
        }
        assert(waitForFile(pidFile, timeout: 5), "Expected helper to write its pid")
        let pid = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)

        task.cancel()
        do {
            _ = try await task.value
            assertionFailure("Expected cancellation")
        } catch is CancellationError {
        } catch {
            assertionFailure("Expected cancellation, got \(error)")
        }

        assert(waitForProcessExit(pid: pid, timeout: 5), "Expected helper process to exit on cancellation")
    }

    private static func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-native-whisper-runtime-tests-")
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @discardableResult
    private static func writeFile(_ url: URL, data: Data) throws -> URL {
        FileManager.default.createFile(atPath: url.path, contents: data)
        return url
    }

    private static func writeHelper(root: URL, body: String) throws -> URL {
        let helper = root.appendingPathComponent("fake-whisper-cli")
        try body.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        return helper
    }

    private static func waitForFile(_ url: URL, timeout seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: url.path) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func waitForProcessExit(pid: String, timeout seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/kill")
            process.arguments = ["-0", pid]
            process.standardError = Pipe()
            try? process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }
}

private final class NativeWhisperProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Int] = []
    var values: [Int] { lock.withLock { stored } }
    func record(_ value: Int) { lock.withLock { stored.append(value) } }
}
