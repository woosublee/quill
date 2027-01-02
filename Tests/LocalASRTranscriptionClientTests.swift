import Foundation
import QuillProviderCore

@main
struct LocalASRTranscriptionClientTests {
    static func main() async {
        do {
            try requestCarriesAudioAndInstruction()
            try qwen3ASRRequestSendsAudioOnly()
            try qwen3ASRRequestForcesChosenLanguage()
        try cohereRequestNamesTheLanguageInItsSystemTurn()
            try await qwen3ASRResponseDropsLanguageTag()
            try await qwen3ASRResponseReadsTranscriptFromReasoning()
            try await gemmaResponseKeepsTagLikeText()
            try instructionNamesExplicitLanguage()
            try await parsesTranscriptText()
            try await treatsEmptyContentAsSilence()
            try await lengthFinishReasonIsTruncation()
            try await nonOKStatusIsHTTPFailure()
            try await malformedBodyIsInvalidResponse()
            try await repeatingReplyIsStoppedAsItIsWritten()
            try await errorAfterTheReplyBeganKeepsItsStatus()
            try await replyWithoutAnEndIsALostConnection()
            try await transcribeSendsFileBytesThroughInjectedTransport()
            print("LocalASRTranscriptionClientTests passed")
        } catch {
            fputs("LocalASRTranscriptionClientTests failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static let baseURL = URL(string: "http://127.0.0.1:50123/v1")!

    private static func requestCarriesAudioAndInstruction() throws {
        let audio = Data([0x52, 0x49, 0x46, 0x46])
        let request = try LocalASRTranscriptionClient.makeRequest(
            baseURL: baseURL,
            audioData: audio,
            format: .chatCompletionsInputAudio,
            languageCode: nil,
            timeoutSeconds: 120
        )
        try expectEqual(request.url?.absoluteString, "http://127.0.0.1:50123/v1/chat/completions", "endpoint")
        try expectEqual(request.httpMethod, "POST", "method")
        try expectEqual(request.timeoutInterval, 120, "timeout")
        try expectEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json", "content type")
        try expectEqual(request.value(forHTTPHeaderField: "Authorization"), nil, "no credentials")

        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        try expectEqual(body?["temperature"] as? Double, 0, "deterministic")
        try expectEqual(body?["max_tokens"] as? Int, 1_536, "token budget")
        try expectEqual(body?["stream"] as? Bool, true, "read as it is written")
        let messages = body?["messages"] as? [[String: Any]]
        let content = messages?.first?["content"] as? [[String: Any]]
        let audioPart = content?.first { $0["type"] as? String == "input_audio" }
        let inputAudio = audioPart?["input_audio"] as? [String: Any]
        try expectEqual(inputAudio?["format"] as? String, "wav", "wav format")
        try expectEqual(inputAudio?["data"] as? String, audio.base64EncodedString(), "base64 audio")
        let textPart = content?.first { $0["type"] as? String == "text" }
        try expectEqual(
            textPart?["text"] as? String,
            LocalASRTranscriptionClient.instruction(languageCode: nil),
            "instruction text"
        )
    }

    private static func qwen3ASRRequestSendsAudioOnly() throws {
        let request = try LocalASRTranscriptionClient.makeRequest(
            baseURL: baseURL,
            audioData: Data([1, 2]),
            format: .qwen3ASRChatCompletions,
            languageCode: "ko",
            timeoutSeconds: 120
        )
        try expectEqual(request.url?.absoluteString, "http://127.0.0.1:50123/v1/chat/completions", "endpoint")
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        try expectEqual(body?["max_tokens"] as? Int, 1_536, "token budget")
        let messages = body?["messages"] as? [[String: Any]]
        let content = messages?.first?["content"] as? [[String: Any]]
        // Qwen3-ASR ignores text instructions, so only the audio is sent.
        try expectEqual(content?.count, 1, "audio part only")
        try expectEqual(content?.first?["type"] as? String, "input_audio", "audio part")
    }

    private static func qwen3ASRRequestForcesChosenLanguage() throws {
        func messages(_ code: String?) throws -> [[String: Any]] {
            let request = try LocalASRTranscriptionClient.makeRequest(
                baseURL: baseURL,
                audioData: Data([1, 2]),
                format: .qwen3ASRChatCompletions,
                languageCode: code,
                timeoutSeconds: 120
            )
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            return body?["messages"] as? [[String: Any]] ?? []
        }
        // The model follows a prefilled "language <Name><asr_text>" reply.
        let korean = try messages("ko")
        try expectEqual(korean.count, 2, "user audio plus assistant prefill")
        try expectEqual(korean.last?["role"] as? String, "assistant", "prefill role")
        try expectEqual(korean.last?["content"] as? String, "language Korean<asr_text>", "Korean prefill")
        try expectEqual(try messages("en").last?["content"] as? String, "language English<asr_text>", "English prefill")
        try expectEqual(try messages(nil).count, 1, "Auto lets the model detect")
        try expectEqual(try messages("auto").count, 1, "auto code lets the model detect")
        try expectEqual(try messages("sw").count, 1, "unconfirmed languages are not forced")
    }

    private static func cohereRequestNamesTheLanguageInItsSystemTurn() throws {
        func messages(_ code: String?) throws -> [[String: Any]] {
            let request = try LocalASRTranscriptionClient.makeRequest(
                baseURL: baseURL,
                audioData: Data([1, 2]),
                format: .cohereTranscribeChatCompletions,
                languageCode: code,
                timeoutSeconds: 120
            )
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            return body?["messages"] as? [[String: Any]] ?? []
        }
        let korean = try messages("ko")
        try expectEqual(korean.map { $0["role"] as? String }, ["system", "user"], "system turn, then audio")
        try expectEqual(korean.first?["content"] as? String, "<|verbatim|><|ko|>", "Korean tag")
        let content = korean.last?["content"] as? [[String: Any]]
        try expectEqual(content?.map { $0["type"] as? String }, ["input_audio"], "audio only")
        for code in [nil, "auto", "sw"] {
            try expectEqual(try messages(code).first?["content"] as? String, "<|verbatim|><|unklang|>", "detected")
        }
        // One request takes 30 s; the other models' pieces stay at 60 s.
        try expectEqual(LocalASRRequestFormat.cohereTranscribeChatCompletions.maximumChunkFrameCount, 30 * 16_000, "30 s")
        for format in [LocalASRRequestFormat.chatCompletionsInputAudio, .qwen3ASRChatCompletions] {
            try expectEqual(format.maximumChunkFrameCount, 60 * 16_000, "60 s")
            try expectEqual(format.silenceSearchFrameCount, 20 * 16_000, "20 s search")
        }
    }

    private static func qwen3ASRResponseDropsLanguageTag() async throws {
        let tagged = try await LocalASRTranscriptionClient.readReply(
            reply(content: "language Korean<asr_text>안녕하세요.", finishReason: "stop"),
            response: http(200),
            format: .qwen3ASRChatCompletions
        )
        try expectEqual(tagged, "안녕하세요.", "language tag removed")
        let silent = try await LocalASRTranscriptionClient.readReply(
            reply(content: "language None<asr_text>", finishReason: "stop"),
            response: http(200),
            format: .qwen3ASRChatCompletions
        )
        try expectEqual(silent, "", "no speech is empty")
        let untagged = try await LocalASRTranscriptionClient.readReply(
            reply(content: " plain text ", finishReason: "stop"),
            response: http(200),
            format: .qwen3ASRChatCompletions
        )
        try expectEqual(untagged, "plain text", "untagged text kept")
    }

    // The re-uploaded Qwen3-ASR GGUF's template reads "language <Name>" as
    // reasoning (#922). A reply whose transcript also lands there must not be
    // taken for silence; "language None" alone still is.
    private static func qwen3ASRResponseReadsTranscriptFromReasoning() async throws {
        func parse(content: String, reasoning: String) async throws -> String {
            return try await LocalASRTranscriptionClient.readReply(
                reply(content: content, reasoning: reasoning, finishReason: "stop"),
                response: http(200),
                format: .qwen3ASRChatCompletions
            )
        }
        try expectEqual(try await parse(content: "안녕하세요.", reasoning: "language Korean"), "안녕하세요.", "content wins")
        try expectEqual(try await parse(content: "", reasoning: "language Korean<asr_text>안녕하세요."), "안녕하세요.", "transcript in reasoning")
        try expectEqual(try await parse(content: "", reasoning: "language None"), "", "no speech is empty")
    }

    private static func gemmaResponseKeepsTagLikeText() async throws {
        let text = try await LocalASRTranscriptionClient.readReply(
            reply(content: "language Korean<asr_text>x", finishReason: "stop"),
            response: http(200),
            format: .chatCompletionsInputAudio
        )
        try expectEqual(text, "language Korean<asr_text>x", "other formats unchanged")
    }

    private static func instructionNamesExplicitLanguage() throws {
        let auto = LocalASRTranscriptionClient.instruction(languageCode: nil)
        try expectEqual(auto.contains("Keep the language that is spoken."), true, "auto keeps language")
        let korean = LocalASRTranscriptionClient.instruction(languageCode: "ko")
        try expectEqual(korean.contains("The speech is in Korean"), true, "names Korean")
        let unknown = LocalASRTranscriptionClient.instruction(languageCode: "auto")
        try expectEqual(unknown, auto, "auto code treated as automatic")
    }

    private static func parsesTranscriptText() async throws {
        let text = try await LocalASRTranscriptionClient.readReply(
            reply(content: "  Hello there.  ", finishReason: "stop"),
            response: http(200)
        )
        try expectEqual(text, "Hello there.", "trimmed text")
    }

    private static func treatsEmptyContentAsSilence() async throws {
        let text = try await LocalASRTranscriptionClient.readReply(
            reply(content: nil, finishReason: "stop"),
            response: http(200)
        )
        try expectEqual(text, "", "null content is silence")
    }

    private static func lengthFinishReasonIsTruncation() async throws {
        do {
            _ = try await LocalASRTranscriptionClient.readReply(
                reply(content: "partial", finishReason: "length"),
                response: http(200)
            )
            throw TestFailure("expected truncation")
        } catch let failure as TranscriptionChunkTruncatedFailure {
            try expectEqual(failure.partialText, "partial", "the text so far")
        }
        do {
            _ = try await LocalASRTranscriptionClient.readReply(
                reply(content: "Start. " + String(repeating: "Same words. ", count: 60), finishReason: "stop"),
                response: http(200)
            )
            throw TestFailure("expected a repeat to count as truncation")
        } catch let failure as TranscriptionChunkTruncatedFailure {
            try expectEqual(failure.partialText, "Start. Same words.", "the repeat is kept once")
        }
        let instruction = LocalASRTranscriptionClient.instruction(languageCode: "ko")
        try expectEqual(
            try await LocalASRTranscriptionClient.readReply(
                reply(content: "Before. \(instruction) After.", finishReason: "stop"),
                response: http(200),
                instruction: instruction
            ),
            "Before. After.",
            "the echoed instruction is taken out"
        )
    }

    private static func nonOKStatusIsHTTPFailure() async throws {
        do {
            _ = try await LocalASRTranscriptionClient.readReply(lines([]), response: http(503))
            throw TestFailure("expected HTTP failure")
        } catch let failure as CloudTranscriptionHTTPFailure {
            try expectEqual(failure.statusCode, 503, "status kept")
        }
    }

    private static func malformedBodyIsInvalidResponse() async throws {
        do {
            _ = try await LocalASRTranscriptionClient.readReply(lines(["data: not json"]), response: http(200))
            throw TestFailure("expected invalid response")
        } catch is CloudTranscriptionInvalidResponseFailure {
        }
    }

    private static func transcribeSendsFileBytesThroughInjectedTransport() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        let bytes = Data([1, 2, 3, 4])
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let captured = RequestBox()
        let client = LocalASRTranscriptionClient { request in
            captured.set(request)
            return (reply(content: "ok", finishReason: "stop"), http(200))
        }
        let text = try await client.transcribe(
            chunkURL: url,
            baseURL: baseURL,
            format: .chatCompletionsInputAudio,
            languageCode: "en",
            timeoutSeconds: 120
        )
        try expectEqual(text, "ok", "result")
        let body = String(decoding: captured.get()?.httpBody ?? Data(), as: UTF8.self)
        try expectEqual(body.contains(bytes.base64EncodedString()), true, "file bytes sent")
    }

    private static func repeatingReplyIsStoppedAsItIsWritten() async throws {
        let read = Counter()
        let endless = AsyncThrowingStream<String, Error> {
            guard read.next() < 10_000 else { return nil }
            return event(["delta": ["content": "Same words. "], "finish_reason": NSNull()])
        }
        do {
            _ = try await LocalASRTranscriptionClient.readReply(endless, response: http(200))
            throw TestFailure("expected a repeat to count as truncation")
        } catch let failure as TranscriptionChunkTruncatedFailure {
            try expectEqual(failure.partialText, "Same words.", "the repeat is kept once")
        }
        try expectEqual(read.value < 100, true, "the rest isn't waited for")
    }

    // The server answers 200 before it reads the audio, so a failure comes
    // inside the reply. It is retried like any other server error.
    private static func errorAfterTheReplyBeganKeepsItsStatus() async throws {
        do {
            _ = try await LocalASRTranscriptionClient.readReply(
                lines([#"data: {"error":{"code":500,"message":"synthetic"}}"#]), response: http(200)
            )
            throw TestFailure("expected HTTP failure")
        } catch let failure as CloudTranscriptionHTTPFailure {
            try expectEqual(failure.statusCode, 500, "status kept")
        }
    }

    private static func replyWithoutAnEndIsALostConnection() async throws {
        do {
            _ = try await LocalASRTranscriptionClient.readReply(
                lines([": alive", event(["delta": ["content": "half a"]])]), response: http(200)
            )
            throw TestFailure("expected a lost connection")
        } catch let error as URLError {
            try expectEqual(error.code, .networkConnectionLost, "retried as a lost connection")
        }
    }

    private static func lines(_ lines: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            lines.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }

    private static func event(_ choice: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [choice]])
        return "data: " + String(decoding: data, as: UTF8.self)
    }

    /// As llama-server streams a reply: the role, the text in pieces, and the
    /// reason it ended.
    private static func reply(
        content: String?, reasoning: String? = nil, finishReason: String
    ) -> AsyncThrowingStream<String, Error> {
        func pieces(_ text: String?, _ key: String) -> [String] {
            let text = Array(text ?? "")
            return stride(from: 0, to: text.count, by: 5).map {
                event(["delta": [key: String(text[$0..<min($0 + 5, text.count)])], "finish_reason": NSNull()])
            }
        }
        return lines(
            [event(["delta": ["role": "assistant", "content": NSNull()], "finish_reason": NSNull()])]
                + pieces(reasoning, "reasoning_content") + pieces(content, "content")
                + [event(["delta": [String: Any](), "finish_reason": finishReason]), "data: [DONE]"]
        )
    }

    private static func http(_ status: Int) -> URLResponse {
        HTTPURLResponse(url: baseURL, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    private static func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) throws {
        guard actual == expected else {
            throw TestFailure("\(label): expected \(expected), got \(actual)")
        }
    }
}

private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: URLRequest?
    func set(_ value: URLRequest) { lock.lock(); request = value; lock.unlock() }
    func get() -> URLRequest? { lock.lock(); defer { lock.unlock() }; return request }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func next() -> Int { lock.withLock { count += 1; return count } }
}
