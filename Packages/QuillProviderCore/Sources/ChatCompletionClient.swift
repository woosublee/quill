import Foundation

/// Sends one `chat/completions` request and reads the reply's text. Each app
/// builds the request (`ChatCompletionRequest`), rests a rate-limited model,
/// removes reasoning tags, checks the text, and turns a failure into its own
/// error.
public struct ChatCompletionClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public enum AcceptedStatus: Sendable {
        /// Only 200.
        case ok
        /// 200 to 299.
        case success

        func contains(_ statusCode: Int) -> Bool {
            switch self {
            case .ok: statusCode == 200
            case .success: (200..<300).contains(statusCode)
            }
        }
    }

    private let accepts: AcceptedStatus
    private let errorCode: ProviderErrorCodeRule
    private let reportsLengthLimit: Bool
    private let transport: Transport

    /// - Parameters:
    ///   - errorCode: which part of a provider's error reply a failure keeps.
    ///   - reportsLengthLimit: throw `lengthLimited` for a reply that stopped
    ///     at its token limit; otherwise its text is returned as it is.
    public init(
        accepts: AcceptedStatus,
        errorCode: ProviderErrorCodeRule,
        reportsLengthLimit: Bool,
        transport: @escaping Transport = { try await LLMAPITransport.shared.data(for: $0) }
    ) {
        self.accepts = accepts
        self.errorCode = errorCode
        self.reportsLengthLimit = reportsLengthLimit
        self.transport = transport
    }

    /// The reply's `choices[0].message.content`, unchanged. Throws a
    /// `ChatCompletionFailure`; a cancellation or a connection failure other
    /// than a timeout is thrown as the transport gave it.
    public func content(for request: URLRequest) async throws -> String {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as URLError where error.code == .timedOut {
            throw ChatCompletionFailure.timedOut
        }
        try check(response, errorBody: data)
        return try content(in: data)
    }

    /// The same, read as it is written and left as soon as `shouldStop`, given
    /// each new piece of text, says so: nil then. For a local server, which
    /// stops writing when nobody reads.
    public func streamedContent(
        for request: URLRequest,
        through send: ChatCompletionStream.Transport,
        shouldStop: (String) -> Bool
    ) async throws -> String? {
        let reply: ChatCompletionStream.Reply
        do {
            let (lines, response) = try await send(ChatCompletionStream.streaming(request))
            if let http = response as? HTTPURLResponse, !accepts.contains(http.statusCode) {
                var error: [String] = []
                for try await line in lines { error.append(line) }
                try check(response, errorBody: Data(error.joined(separator: "\n").utf8))
            }
            try check(response, errorBody: Data())
            reply = try await ChatCompletionStream.read(lines, shouldStop: shouldStop)
        } catch let error as URLError where error.code == .timedOut {
            throw ChatCompletionFailure.timedOut
        }
        if reply.isStopped { return nil }
        if reportsLengthLimit, reply.finishReason == "length" {
            throw ChatCompletionFailure.lengthLimited
        }
        return reply.content
    }

    /// Throws for a reply whose status isn't accepted.
    private func check(_ response: URLResponse, errorBody: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw ChatCompletionFailure.invalidReply(.notHTTP)
        }
        guard accepts.contains(http.statusCode) else {
            let providerCode = errorCode.code(in: errorBody)
            guard http.statusCode == 429 else {
                throw ChatCompletionFailure.http(
                    statusCode: http.statusCode,
                    providerCode: providerCode
                )
            }
            let cooldown = LLMCooldownManager.rateLimitCooldown(from: http)
            throw ChatCompletionFailure.rateLimited(
                retryAfter: cooldown.seconds,
                isDaily: cooldown.isDaily,
                providerCode: providerCode
            )
        }
    }

    private func content(in data: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            throw ChatCompletionFailure.invalidReply(.notJSON)
        }
        guard let root = object as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first else {
            throw ChatCompletionFailure.invalidReply(.missingContent)
        }
        // A reply that hit the token limit ends mid-text, or has no content
        // when reasoning used it all.
        if reportsLengthLimit, first["finish_reason"] as? String == "length" {
            throw ChatCompletionFailure.lengthLimited
        }
        guard let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ChatCompletionFailure.invalidReply(.missingContent)
        }
        return content
    }
}

/// Why a chat completion failed. It never holds the provider's message.
public enum ChatCompletionFailure: Error, Equatable, Sendable {
    public enum InvalidReply: Equatable, Sendable {
        case notHTTP
        case notJSON
        case missingContent
    }

    case timedOut
    /// 429. `isDaily`: the day's requests ran out, so the model should rest
    /// across a relaunch too, however short the wait.
    case rateLimited(retryAfter: TimeInterval, isDaily: Bool, providerCode: String?)
    /// Any other status that isn't accepted.
    case http(statusCode: Int, providerCode: String?)
    case invalidReply(InvalidReply)
    /// Only when the client reports it.
    case lengthLimited
}

/// What to keep of the `error` object in a provider's reply.
public enum ProviderErrorCodeRule: Sendable {
    /// `error.code`, as the closure returns it: the app passes its allow-list.
    case code(allowed: @Sendable (String?) -> String?)
    /// `error.code`, or `error.type` when there is no usable code. Only a
    /// short value of letters, digits, `_`, `-`, and `.` is usable.
    case codeOrType

    public func code(in data: Data) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let error = object?["error"] as? [String: Any] else { return nil }
        switch self {
        case .code(let allowed):
            return allowed(error["code"] as? String)
        case .codeOrType:
            return ["code", "type"].lazy
                .compactMap { (error[$0] as? String).flatMap(Self.usable) }
                .first
        }
    }

    private static func usable(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 128,
              trimmed.unicodeScalars.allSatisfy({
                  CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" || $0 == "."
              }) else {
            return nil
        }
        return trimmed
    }
}
