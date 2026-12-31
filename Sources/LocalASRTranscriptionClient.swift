import Foundation
import QuillAITextCore
import QuillProviderCore

/// Sends one WAV chunk to the bundled `llama-server` and returns its text.
/// Never logs or keeps audio, prompts, or response text.
struct LocalASRTranscriptionClient: Sendable {
    static let maximumOutputTokens = 1_536

    /// Sends a request and gives its reply's lines as they are written.
    typealias Send = @Sendable (URLRequest) async throws -> (AsyncThrowingStream<String, Error>, URLResponse)
    let send: Send

    init(send: @escaping Send = { try await LLMAPITransport.shared.lines(for: $0) }) {
        self.send = send
    }

    func transcribe(
        chunkURL: URL,
        baseURL: URL,
        format: LocalASRRequestFormat,
        languageCode: String?,
        timeoutSeconds: TimeInterval
    ) async throws -> String {
        let audioData = try Data(contentsOf: chunkURL)
        let request = try Self.makeRequest(
            baseURL: baseURL,
            audioData: audioData,
            format: format,
            languageCode: languageCode,
            timeoutSeconds: timeoutSeconds
        )
        let (lines, response) = try await send(request)
        return try await Self.readReply(
            lines,
            response: response,
            format: format,
            instruction: format == .chatCompletionsInputAudio ? Self.instruction(languageCode: languageCode) : nil
        )
    }

    static func instruction(languageCode: String?) -> String {
        let base = "Transcribe the speech in this audio verbatim. "
            + "Output only the spoken words, with no commentary, labels, "
            + "translations, or timestamps. If there is no speech, output nothing."
        guard let languageCode,
              languageCode != "auto",
              let name = Locale(identifier: "en")
                .localizedString(forLanguageCode: languageCode) else {
            return base + " Keep the language that is spoken."
        }
        return base + " The speech is in \(name). Write the transcript in \(name)."
    }

    static func makeRequest(
        baseURL: URL,
        audioData: Data,
        format: LocalASRRequestFormat,
        languageCode: String?,
        timeoutSeconds: TimeInterval
    ) throws -> URLRequest {
        let audioPart: [String: Any] = [
            "type": "input_audio",
            "input_audio": [
                "data": audioData.base64EncodedString(),
                "format": "wav"
            ]
        ]
        var messages: [[String: Any]]
        switch format {
        case .chatCompletionsInputAudio:
            messages = [[
                "role": "user",
                "content": [
                    audioPart,
                    ["type": "text", "text": instruction(languageCode: languageCode)]
                ]
            ]]
        case .qwen3ASRChatCompletions:
            messages = [["role": "user", "content": [audioPart]]]
            // Qwen3-ASR ignores text instructions but follows a prefilled
            // "language <Name><asr_text>" reply, which fixes the language.
            if let name = qwen3ASRLanguageName(for: languageCode) {
                messages.append([
                    "role": "assistant",
                    "content": "language \(name)<asr_text>"
                ])
            }
        }
        var request = URLRequest(
            url: baseURL
                .appendingPathComponent("chat")
                .appendingPathComponent("completions")
        )
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": "local",
            "temperature": 0,
            "max_tokens": maximumOutputTokens,
            // Read as it is written, so a reply that only repeats itself is
            // stopped there instead of at the token limit.
            "stream": true,
            "messages": messages
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Languages Qwen3-ASR is documented to recognize by name. Others are left
    /// to the model's own detection rather than forced with an unknown name.
    private static let qwen3ASRForcedLanguageCodes: Set<String> = [
        "ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko",
        "nl", "pt", "ru", "th", "tr", "vi", "zh"
    ]

    static func qwen3ASRLanguageName(for languageCode: String?) -> String? {
        guard let languageCode,
              qwen3ASRForcedLanguageCodes.contains(languageCode) else {
            return nil
        }
        return Locale(identifier: "en").localizedString(forLanguageCode: languageCode)
    }

    static func readReply(
        _ lines: AsyncThrowingStream<String, Error>,
        response: URLResponse,
        format: LocalASRRequestFormat = .chatCompletionsInputAudio,
        instruction: String? = nil
    ) async throws -> String {
        guard let http = response as? HTTPURLResponse else {
            throw CloudTranscriptionInvalidResponseFailure()
        }
        guard http.statusCode == 200 else {
            throw CloudTranscriptionHTTPFailure(statusCode: http.statusCode)
        }
        var text = ""
        var reasoning = ""
        var finishReason: String?
        var repetition = RepeatedTailDetector()
        for try await line in lines {
            // Lines without data only say that the server is alive.
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { break }
            guard let event = try? JSONDecoder().decode(ChatEvent.self, from: Data(data.utf8)) else {
                throw CloudTranscriptionInvalidResponseFailure()
            }
            // The server said 200 before it began; what went wrong comes here.
            if let error = event.error {
                throw CloudTranscriptionHTTPFailure(statusCode: error.code ?? 500)
            }
            guard let choice = event.choices?.first else { continue }
            var repeats = false
            if let piece = choice.delta?.content {
                text += piece
                repeats = repetition.append(piece)
            }
            if let piece = choice.delta?.reasoningContent {
                reasoning += piece
                repeats = repetition.append(piece) || repeats
            }
            finishReason = choice.finishReason ?? finishReason
            if repeats {
                finishReason = "length"
                break
            }
        }
        try Task.checkCancellation()
        // The server went away in the middle.
        guard let finishReason else { throw URLError(.networkConnectionLost) }
        // The re-uploaded Qwen3-ASR GGUF's template reads "language <Name>"
        // as reasoning (#922); if its transcript lands there too, take it.
        if format == .qwen3ASRChatCompletions,
           text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           reasoning.contains("<asr_text>") {
            text = reasoning
        }
        if format == .qwen3ASRChatCompletions,
           let tag = text.range(of: "<asr_text>") {
            text = String(text[tag.upperBound...])
        }
        let reply = TranscriptionPieceReply(
            text: text,
            hitLimit: finishReason == "length",
            instruction: instruction
        )
        guard !reply.isIncomplete else {
            throw TranscriptionChunkTruncatedFailure(partialText: reply.text)
        }
        return reply.text
    }

    private struct ChatEvent: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
                let reasoningContent: String?
                enum CodingKeys: String, CodingKey {
                    case content
                    case reasoningContent = "reasoning_content"
                }
            }
            let delta: Delta?
            let finishReason: String?
            enum CodingKeys: String, CodingKey {
                case delta
                case finishReason = "finish_reason"
            }
        }
        struct Failure: Decodable {
            let code: Int?
        }
        let choices: [Choice]?
        let error: Failure?
    }
}
