import Foundation
import QuillNoteCore
import QuillSpeakerPipeline

// quill-speakers --audio <wav> --speaker-model <dir> --word-model <dir>
//                --output <json> [--language ko]
//
// Finds who speaks when, and when each word is said, in a canonical Quill
// recording, with the pipeline the iPhone runs in its app
// (`QuillSpeakerPipeline`). Prints "progress <0...1>" lines to standard output
// and writes the result to --output. It never prints or keeps what was said
// anywhere else.

struct Output: Encodable {
    let version = 1
    let duration: Double
    let segments: [SpeakerTimeline.Segment]
    let words: [SpeakerTimeline.Word]
}

struct HelperFailure: Error { let code: String }

func argument(_ name: String) -> String? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

func report(_ fraction: Double) {
    print(String(format: "progress %.3f", min(max(fraction, 0), 1)))
    fflush(stdout)
}

func run() async throws {
    guard let audioPath = argument("--audio"), let speakerPath = argument("--speaker-model"),
          let wordPath = argument("--word-model"), let outputPath = argument("--output")
    else { throw HelperFailure(code: "usage") }
    let audio = try SpeakerPipeline.readAudio(URL(fileURLWithPath: audioPath))
    report(0.01)
    let timeline = try await SpeakerPipeline.timeline(
        audio: audio, speakerModel: URL(fileURLWithPath: speakerPath),
        wordModel: URL(fileURLWithPath: wordPath), languageCode: argument("--language"), progress: report)

    let output = Output(duration: timeline.duration, segments: timeline.segments, words: timeline.words)
    do {
        try JSONEncoder().encode(output).write(to: URL(fileURLWithPath: outputPath), options: .atomic)
    } catch { throw HelperFailure(code: "output") }
    report(1)
}

do {
    try await run()
} catch {
    // A short code only: error text from the models can name local paths.
    let code = (error as? HelperFailure)?.code ?? (error as? SpeakerPipelineError)?.rawValue ?? "unknown"
    FileHandle.standardError.write(Data("error \(code)\n".utf8))
    exit(1)
}
