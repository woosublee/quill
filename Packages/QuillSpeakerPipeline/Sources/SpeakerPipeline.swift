import CoreML
import FluidAudio
import Foundation
import QuillNoteCore

/// Why finding the speakers stopped. Short codes only: the models' own error
/// text can name local paths.
public enum SpeakerPipelineError: String, Error, Equatable, Sendable {
    case audio
    case speakerModel = "speaker-model"
    case language
    case wordModel = "word-model"
    case wordTimes = "word-times"
}

/// Finds who speaks when, and when each word is said, in a recording (#190).
/// The Mac runs it in the `quill-speakers` helper, the iPhone in the app. It
/// keeps nothing: the result goes back to the caller.
public enum SpeakerPipeline {
    /// The recording as 16 kHz mono samples.
    public static func readAudio(_ url: URL) throws -> [Float] {
        let audio: [Float]
        do { audio = try AudioConverter().resampleAudioFile(path: url.path) } catch { throw SpeakerPipelineError.audio }
        guard !audio.isEmpty else { throw SpeakerPipelineError.audio }
        return audio
    }

    /// The models are the two folders of a `SpeakerLabelModelStore`.
    /// `progress` gets 0.1 once the speakers are found, then the share of the
    /// recording whose words are timed, up to 0.99.
    public static func timeline(
        audio: [Float], speakerModel: URL, wordModel: URL, languageCode: String?,
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> SpeakerTimeline {
        // Speakers first; the model is released before the next one loads.
        let segments: [SpeakerTimeline.Segment]
        do {
            guard let config = Nemotron3Config.preset(named: "offline") else { throw SpeakerPipelineError.speakerModel }
            let loaded = try await Nemotron3Models.load(config: config, directory: speakerModel)
            try Task.checkCancellation()
            let (probabilities, frames) = try Nemotron3Diarizer(config: config, models: loaded).processComplete(audio)
            segments = Nemotron3Diarizer.segments(probabilities: probabilities, frameCount: frames).map {
                SpeakerTimeline.Segment(start: Double($0.startSeconds), end: Double($0.endSeconds), speaker: $0.speakerIndex)
            }
        } catch let failure as SpeakerPipelineError {
            throw failure
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SpeakerPipelineError.speakerModel
        }
        try Task.checkCancellation()
        progress(0.1)

        // One speaker or none: there is nothing to match to the text.
        var words: [SpeakerTimeline.Word] = []
        if Set(segments.map(\.speaker)).count > 1 {
            let code = SpeakerPipelineRules.modelLanguage(languageCode)
            let language = code.flatMap { CohereAsrConfig.Language(rawValue: $0) }
            // Guessing another language would give words the transcript doesn't have.
            guard code == nil || language != nil else { throw SpeakerPipelineError.language }
            do {
                let directory = wordModel
                let loaded = try await CoherePipeline.loadModels(
                    encoderDir: directory, decoderDir: directory, vocabDir: directory, model: .transcribe2Nano)
                guard loaded.alignment != nil else { throw SpeakerPipelineError.wordModel }
                let pipeline = CoherePipeline()
                progress(0.15)
                var recognized = 0, timed = 0
                let rate = Double(SpeakerPipelineRules.sampleRate)
                for window in SpeakerPipelineRules.windows(audio) {
                    try Task.checkCancellation()
                    let offset = Double(window.lowerBound) / rate
                    let result = try await pipeline.transcribeLong(
                        audio: Array(audio[window]), models: loaded, language: language, skipSilentWindows: true)
                    recognized += SpeakerPipelineRules.letters(result.text)
                    for word in result.wordTimings ?? [] {
                        timed += SpeakerPipelineRules.letters(word.word)
                        words.append(.init(
                            text: word.word, start: offset + Double(word.startTime), end: offset + Double(word.endTime)))
                    }
                    progress(0.15 + 0.84 * Double(window.upperBound) / Double(audio.count))
                }
                guard SpeakerPipelineRules.hasEnoughWordTimes(recognizedLetters: recognized, timedLetters: timed)
                else { throw SpeakerPipelineError.wordTimes }
            } catch let failure as SpeakerPipelineError {
                throw failure
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw SpeakerPipelineError.wordModel
            }
        }
        return SpeakerTimeline(
            duration: Double(audio.count) / Double(SpeakerPipelineRules.sampleRate), segments: segments, words: words)
    }
}
