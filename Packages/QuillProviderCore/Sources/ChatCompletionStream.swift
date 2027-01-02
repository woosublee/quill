import Foundation

/// Reads a `chat/completions` reply as it is written (`"stream": true`), so it
/// can be left as soon as it is no use. Leaving closes the connection, and a
/// local server stops writing.
public enum ChatCompletionStream {
    public typealias Lines = AsyncThrowingStream<String, Error>
    /// Sends a request and gives its reply's lines (`LLMAPITransport.lines`).
    public typealias Transport = @Sendable (URLRequest) async throws -> (Lines, URLResponse)

    public struct Reply: Equatable, Sendable {
        public var content = ""
        /// `reasoning_content`, which some local models write into.
        public var reasoning = ""
        public var finishReason: String?
        /// `shouldStop` ended it.
        public var isStopped = false
    }

    /// `request` asking for its reply as it is written.
    public static func streaming(_ request: URLRequest) -> URLRequest {
        guard var body = request.httpBody, body.last == UInt8(ascii: "}") else { return request }
        // Spliced in as text: a response format's keys keep their order.
        body.removeLast()
        body.append(Data(#","stream":true}"#.utf8))
        var request = request
        request.httpBody = body
        return request
    }

    /// Reads until the reply ends or `shouldStop`, given each new piece of
    /// text, says so. Throws a `ChatCompletionFailure` for a line that can't
    /// be read or an error the server reports inside the reply, and
    /// `networkConnectionLost` when the server went away in the middle.
    public static func read(
        _ lines: Lines, shouldStop: (String) -> Bool = { _ in false }
    ) async throws -> Reply {
        var reply = Reply()
        for try await line in lines {
            // Lines without data only say that the server is alive.
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { break }
            guard let event = try? JSONDecoder().decode(Event.self, from: Data(data.utf8)) else {
                throw ChatCompletionFailure.invalidReply(.notJSON)
            }
            // The server said 200 before it began; what went wrong comes here.
            if let error = event.error {
                throw ChatCompletionFailure.http(statusCode: error.code ?? 500, providerCode: nil)
            }
            guard let choice = event.choices?.first else { continue }
            if let piece = choice.delta?.content {
                reply.content += piece
                reply.isStopped = shouldStop(piece)
            }
            if let piece = choice.delta?.reasoningContent {
                reply.reasoning += piece
                reply.isStopped = shouldStop(piece) || reply.isStopped
            }
            reply.finishReason = choice.finishReason ?? reply.finishReason
            if reply.isStopped { return reply }
        }
        try Task.checkCancellation()
        guard reply.finishReason != nil else { throw URLError(.networkConnectionLost) }
        return reply
    }

    private struct Event: Decodable {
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
