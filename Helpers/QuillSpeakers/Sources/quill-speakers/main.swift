import CoreML
import FluidAudio
import Foundation

// quill-speakers --audio <wav> --speaker-model <dir> --word-model <dir>
//                --output <json> [--language ko]
//
// Finds who speaks when, and when each word is said, in a canonical Quill
// recording. Prints "progress <0...1>" lines to standard output and writes the
// result to --output. It never prints or keeps what was said anywhere else.

struct Output: Encodable {
    struct Segment: Encodable { let start: Double; let end: Double; let speaker: Int }
    struct Word: Encodable { let text: String; let start: Double; let end: Double }
    let version = 1
    let duration: Double
    let segments: [Segment]
    let words: [Word]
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

/// Cuts the recording into windows of at most two minutes, each ending at the
/// quietest tenth of a second of its last ten, so no word is cut where it can
/// be helped.
func windows(_ audio: [Float], sampleRate: Int = 16_000) -> [Range<Int>] {
    let longest = 120 * sampleRate, search = 10 * sampleRate, step = sampleRate / 10
    var result: [Range<Int>] = []
    var start = 0
    while audio.count - start > longest {
        var best = start + longest, quietest = Float.greatestFiniteMagnitude
        var at = start + longest - search
        while at + step <= start + longest {
            var energy: Float = 0
            for sample in audio[at..<(at + step)] { energy += sample * sample }
            if energy < quietest { quietest = energy; best = at + step / 2 }
            at += step
        }
        result.append(start..<best)
        start = best
    }
    if start < audio.count { result.append(start..<audio.count) }
    return result
}

func run() async throws {
    guard let audioPath = argument("--audio"), let speakerPath = argument("--speaker-model"),
          let wordPath = argument("--word-model"), let outputPath = argument("--output")
    else { throw HelperFailure(code: "usage") }

    let audio: [Float]
    do { audio = try AudioConverter().resampleAudioFile(path: audioPath) } catch { throw HelperFailure(code: "audio") }
    guard !audio.isEmpty else { throw HelperFailure(code: "audio") }
    report(0.01)

    // Speakers first; the model is released before the next one loads.
    let segments: [Output.Segment]
    do {
        guard let config = Nemotron3Config.preset(named: "offline") else { throw HelperFailure(code: "speaker-model") }
        let models = try await Nemotron3Models.load(config: config, directory: URL(fileURLWithPath: speakerPath))
        let (probabilities, frames) = try Nemotron3Diarizer(config: config, models: models).processComplete(audio)
        segments = Nemotron3Diarizer.segments(probabilities: probabilities, frameCount: frames).map {
            Output.Segment(start: Double($0.startSeconds), end: Double($0.endSeconds), speaker: $0.speakerIndex)
        }
    } catch let failure as HelperFailure { throw failure } catch { throw HelperFailure(code: "speaker-model") }
    report(0.1)

    // One speaker or none: there is nothing to match to the text.
    var words: [Output.Word] = []
    if Set(segments.map(\.speaker)).count > 1 {
        let directory = URL(fileURLWithPath: wordPath)
        let code = argument("--language")
        let language = code.flatMap { CohereAsrConfig.Language(rawValue: $0) }
        // Guessing another language would give words the transcript doesn't have.
        guard code == nil || language != nil else { throw HelperFailure(code: "language") }
        do {
            let models = try await CoherePipeline.loadModels(
                encoderDir: directory, decoderDir: directory, vocabDir: directory, model: .transcribe2Nano)
            guard models.alignment != nil else { throw HelperFailure(code: "word-model") }
            let pipeline = CoherePipeline()
            report(0.15)
            var recognized = 0, timed = 0
            func letters(_ text: String) -> Int { text.filter { $0.isLetter || $0.isNumber }.count }
            for window in windows(audio) {
                let offset = Double(window.lowerBound) / 16_000
                let result = try await pipeline.transcribeLong(
                    audio: Array(audio[window]), models: models, language: language, skipSilentWindows: true)
                recognized += letters(result.text)
                for word in result.wordTimings ?? [] {
                    timed += letters(word.word)
                    words.append(.init(
                        text: word.word, start: offset + Double(word.startTime), end: offset + Double(word.endTime)))
                }
                report(0.15 + 0.84 * Double(window.upperBound) / Double(audio.count))
            }
            // Words the aligner couldn't time don't throw. With many of them
            // missing, the text around would take the wrong speakers.
            guard Double(timed) >= 0.8 * Double(recognized) else { throw HelperFailure(code: "word-times") }
        } catch let failure as HelperFailure { throw failure } catch { throw HelperFailure(code: "word-model") }
    }

    let output = Output(duration: Double(audio.count) / 16_000, segments: segments, words: words)
    do {
        try JSONEncoder().encode(output).write(to: URL(fileURLWithPath: outputPath), options: .atomic)
    } catch { throw HelperFailure(code: "output") }
    report(1)
}

do {
    try await run()
} catch {
    // A short code only: error text from the models can name local paths.
    let code = (error as? HelperFailure)?.code ?? "unknown"
    FileHandle.standardError.write(Data("error \(code)\n".utf8))
    exit(1)
}
