import Foundation
import QuillProviderCore

/// How a local speech-capable model receives audio. A new model family adds a
/// case here plus its request builder in `LocalASRTranscriptionClient`.
enum LocalASRRequestFormat: String, Codable, Hashable, Sendable {
    /// `/v1/chat/completions` with an `input_audio` content part (WAV, base64).
    case chatCompletionsInputAudio = "chat-completions-input-audio"
    /// Qwen3-ASR: audio only (it ignores text instructions), and the reply
    /// starts with a `language <Name><asr_text>` tag before the transcript.
    case qwen3ASRChatCompletions = "qwen3-asr-chat-completions"
    /// Cohere Transcribe 2: a system turn of `<|verbatim|><|ko|>` names the
    /// kind of transcript and the language, then audio only (#918).
    case cohereTranscribeChatCompletions = "cohere-transcribe-chat-completions"

    /// The longest piece of audio one request takes, at 16 kHz.
    var maximumChunkFrameCount: UInt64 {
        switch self {
        case .chatCompletionsInputAudio, .qwen3ASRChatCompletions:
            return LocalTranscriptionChunkLimits.maximumFrameCount
        case .cohereTranscribeChatCompletions:
            return CohereTranscribeRequest.maximumFrameCount
        }
    }

    /// A shorter piece, such as what is left at a recording's end, isn't sent.
    var minimumChunkFrameCount: UInt64 {
        switch self {
        case .chatCompletionsInputAudio, .qwen3ASRChatCompletions: return 0
        case .cohereTranscribeChatCompletions: return CohereTranscribeRequest.minimumFrameCount
        }
    }

    /// How far back from that end to look for a quiet place to cut.
    var silenceSearchFrameCount: UInt64 {
        switch self {
        case .chatCompletionsInputAudio, .qwen3ASRChatCompletions:
            return LocalTranscriptionChunkLimits.silenceSearchFrameCount
        case .cohereTranscribeChatCompletions:
            return CohereTranscribeRequest.silenceSearchFrameCount
        }
    }
}

enum LocalTranscriptionChunkLimits {
    /// 60 s at 16 kHz mono. Gemma 4 silently drops audio past about 2 minutes.
    static let maximumFrameCount: UInt64 = 960_000
    /// 20 s search back from the nominal end for a quiet cut point.
    static let silenceSearchFrameCount: UInt64 = 320_000
}
