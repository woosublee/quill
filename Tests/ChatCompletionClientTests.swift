import Foundation
import QuillProviderCore
import QuillUserIssueCore

/// The chat completion call both apps share, against a mock transport.
@main
struct ChatCompletionClientTests {
    static func main() async throws {
        try await testRequestIsSentAsBuiltAndItsTextReturned()
        try await testAcceptedStatuses()
        try await testRateLimitCarriesItsCooldown()
        try testErrorCodeRules()
        try await testErrorRepliesKeepOnlyTheirCode()
        try await testUnreadableReplies()
        try await testLengthLimitIsReportedOnlyWhenAsked()
        try await testTransportFailures()
        try await testStreamedReplies()
        print("ChatCompletionClientTests passed")
    }

    private static let request: URLRequest = {
        var request = URLRequest(url: URL(string: "https://provider.invalid/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"model":"fixture"}"#.utf8)
        request.setValue("Bearer synthetic-test-token", forHTTPHeaderField: "Authorization")
        return request
    }()

    private static let allowListed = ProviderErrorCodeRule.code(allowed: { ProviderDiagnosticCode.normalized($0) })

    private static func testRequestIsSentAsBuiltAndItsTextReturned() async throws {
        let client = ChatCompletionClient(
            accepts: .ok, errorCode: .codeOrType, reportsLengthLimit: false,
            transport: { sent in
                try expect(sent == request && sent.httpBody == request.httpBody, "the request is sent unchanged")
                return reply(200, #"{"choices":[{"message":{"content":" <think>x</think> hi \n"}}]}"#)
            }
        )
        let content = try await client.content(for: request)
        try expect(content == " <think>x</think> hi \n", "the text is returned unchanged")
    }

    private static func testAcceptedStatuses() async throws {
        let body = #"{"choices":[{"message":{"content":"hi"}}]}"#
        for status in [200, 201, 299] {
            let result = await outcome(status, body, accepts: .success)
            try expect(result == .success("hi"), "\(status) is a success")
        }
        for status in [201, 299] {
            let result = await outcome(status, body, accepts: .ok)
            try expect(result == .failure(.http(statusCode: status, providerCode: nil)), "only 200 is ok, not \(status)")
        }
        for accepts in [ChatCompletionClient.AcceptedStatus.ok, .success] {
            for status in [199, 300, 500] {
                let result = await outcome(status, body, accepts: accepts)
                try expect(result == .failure(.http(statusCode: status, providerCode: nil)), "\(status) fails")
            }
        }
    }

    private static func testRateLimitCarriesItsCooldown() async throws {
        let body = #"{"error":{"code":"rate_limit_exceeded"}}"#
        for (headers, seconds, isDaily) in [
            (["x-ratelimit-remaining-requests": "0", "x-ratelimit-reset-requests": "10m"], 600.0, true),
            (["Retry-After": "30"], 30.0, false),
            ([:], 60.0, false)
        ] {
            let result = await outcome(429, body, headers: headers)
            try expect(
                result == .failure(.rateLimited(
                    retryAfter: seconds, isDaily: isDaily, providerCode: "rate_limit_exceeded"
                )),
                "429 with \(headers)"
            )
        }
    }

    private static func testErrorCodeRules() throws {
        for (body, code, codeOrType) in [
            (#"{"error":{"code":"Rate_Limit"}}"#, "rate_limit", "Rate_Limit"),
            (#"{"error":{"code":"invalid_api_key"}}"#, nil, "invalid_api_key"),
            (#"{"error":{"code":" rate_limit "}}"#, nil, "rate_limit"),
            (#"{"error":{"type":"server_error"}}"#, nil, "server_error"),
            (#"{"error":{"code":429,"type":"server_error"}}"#, nil, "server_error"),
            (#"{"error":{"code":"a synthetic message","type":"server_error"}}"#, nil, "server_error"),
            (#"{"error":{"code":"a synthetic message"}}"#, nil, nil),
            (#"{"error":{"code":"\#(String(repeating: "a", count: 129))"}}"#, nil, nil),
            (#"{"error":"rate_limit"}"#, nil, nil),
            ("not json", nil, nil)
        ] as [(String, String?, String?)] {
            let data = Data(body.utf8)
            try expect(allowListed.code(in: data) == code, "allow-listed code of \(body)")
            try expect(ProviderErrorCodeRule.codeOrType.code(in: data) == codeOrType, "code or type of \(body)")
        }
    }

    private static func testErrorRepliesKeepOnlyTheirCode() async throws {
        let body = #"{"error":{"code":"server_error","message":"synthetic provider text"}}"#
        for status in [429, 503] {
            let result = await outcome(status, body)
            try expect(String(describing: result).contains("server_error"), "\(status) keeps the code")
            try expect(!String(describing: result).contains("synthetic provider text"), "\(status) drops the message")
        }
    }

    private static func testUnreadableReplies() async throws {
        for (body, reason) in [
            ("not json", .notJSON),
            ("", .notJSON),
            ("[]", .missingContent),
            ("{}", .missingContent),
            (#"{"choices":[]}"#, .missingContent),
            (#"{"choices":[{}]}"#, .missingContent),
            (#"{"choices":[{"message":{"content":null}}]}"#, .missingContent)
        ] as [(String, ChatCompletionFailure.InvalidReply)] {
            let result = await outcome(200, body)
            try expect(result == .failure(.invalidReply(reason)), "reply \(body)")
        }
        let notHTTP = await outcome { _ in
            (Data(), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
        }
        try expect(notHTTP == .failure(.invalidReply(.notHTTP)), "a reply that isn't HTTP")
    }

    private static func testLengthLimitIsReportedOnlyWhenAsked() async throws {
        let cutOff = #"{"choices":[{"finish_reason":"length","message":{"content":"half"}}]}"#
        let empty = #"{"choices":[{"finish_reason":"length","message":{}}]}"#
        let reported = await outcome(200, cutOff, reportsLengthLimit: true)
        try expect(reported == .failure(.lengthLimited), "a cut-off reply is reported")
        let reportedEmpty = await outcome(200, empty, reportsLengthLimit: true)
        try expect(reportedEmpty == .failure(.lengthLimited), "also without content")
        let unreported = await outcome(200, cutOff)
        try expect(unreported == .success("half"), "otherwise its text is returned")
        let unreportedEmpty = await outcome(200, empty)
        try expect(unreportedEmpty == .failure(.invalidReply(.missingContent)), "or it has no content")
    }

    private static func testTransportFailures() async throws {
        let timedOut = await outcome { _ in throw URLError(.timedOut) }
        try expect(timedOut == .failure(.timedOut), "a timeout is told apart")
        for code in [URLError.Code.notConnectedToInternet, .cancelled] {
            let result = await outcome { _ in throw URLError(code) }
            try expect(result == .other("URLError \(code.rawValue)"), "URLError \(code.rawValue) is thrown as it came")
        }
        let cancelled = await outcome { _ in throw CancellationError() }
        try expect(cancelled == .other("CancellationError"), "a cancellation is thrown as it came")
    }

    private static func testStreamedReplies() async throws {
        func streamed(
            _ lines: [String], status: Int = 200, stop: @escaping (String) -> Bool = { _ in false }
        ) async -> String {
            let client = ChatCompletionClient(
                accepts: .success, errorCode: allowListed, reportsLengthLimit: true,
                transport: { _ in throw URLError(.badURL) }
            )
            do {
                return try await client.streamedContent(for: request, through: { sent in
                    try expect(
                        String(decoding: sent.httpBody ?? Data(), as: UTF8.self) == #"{"model":"fixture","stream":true}"#,
                        "asks for a stream and changes nothing else"
                    )
                    return (
                        ChatCompletionStream.Lines { continuation in
                            lines.forEach { continuation.yield($0) }
                            continuation.finish()
                        },
                        HTTPURLResponse(url: sent.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
                    )
                }, shouldStop: stop) ?? "stopped"
            } catch let error as URLError {
                return "URLError \(error.code.rawValue)"
            } catch {
                return "\(error)"
            }
        }
        func piece(_ text: String, _ finish: String? = nil) -> String {
            #"data: {"choices":[{"delta":{"content":"\#(text)"}"# + (finish.map { #","finish_reason":"\#($0)""# } ?? "") + "}]}"
        }
        let whole = await streamed([#"data: {"choices":[{"delta":{"role":"assistant","content":null}}]}"#, ": alive", piece("one "), piece("two", "stop"), "data: [DONE]"])
        try expect(whole == "one two", "the pieces joined: \(whole)")
        // How llama-server sends an empty reply: it has no piece of text at all.
        let nothing = await streamed([#"data: {"choices":[{"delta":{"role":"assistant","content":null}}]}"#, #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#, "data: [DONE]"])
        try expect(nothing.isEmpty, "an empty reply isn't a broken one: \(nothing)")
        let left = await streamed([piece("one "), piece("two"), "data: broken"], stop: { $0 == "two" })
        try expect(left == "stopped", "nothing after the stop is read: \(left)")
        let cut = await streamed([piece("one", "length")])
        try expect(cut == "\(ChatCompletionFailure.lengthLimited)", "a cut-off reply is reported: \(cut)")
        let lost = await streamed([piece("one")])
        try expect(lost == "URLError \(URLError.Code.networkConnectionLost.rawValue)", "one that never ended: \(lost)")
        let broken = await streamed(["data: broken"])
        try expect(broken == "\(ChatCompletionFailure.invalidReply(.notJSON))", "one that can't be read: \(broken)")
        let inside = await streamed([#"data: {"error":{"code":500,"message":"synthetic provider text"}}"#])
        try expect(inside == "\(ChatCompletionFailure.http(statusCode: 500, providerCode: nil))", "an error inside the reply: \(inside)")
        let refused = await streamed([#"{"error":{"code":"server_error","message":"synthetic provider text"}}"#], status: 503)
        try expect(refused.contains("503") && refused.contains("server_error"), "a refused request keeps its code: \(refused)")
        try expect(!refused.contains("synthetic provider text") && !inside.contains("synthetic provider text"), "never the message")
    }

    // MARK: - Helpers

    private enum Outcome: Equatable {
        case success(String)
        case failure(ChatCompletionFailure)
        case other(String)
    }

    private static func outcome(
        _ status: Int,
        _ body: String,
        headers: [String: String] = [:],
        accepts: ChatCompletionClient.AcceptedStatus = .success,
        reportsLengthLimit: Bool = false
    ) async -> Outcome {
        await outcome(accepts: accepts, reportsLengthLimit: reportsLengthLimit) { _ in
            reply(status, body, headers: headers)
        }
    }

    private static func outcome(
        accepts: ChatCompletionClient.AcceptedStatus = .success,
        reportsLengthLimit: Bool = false,
        transport: @escaping ChatCompletionClient.Transport
    ) async -> Outcome {
        do {
            return .success(try await ChatCompletionClient(
                accepts: accepts, errorCode: allowListed, reportsLengthLimit: reportsLengthLimit, transport: transport
            ).content(for: request))
        } catch let failure as ChatCompletionFailure {
            return .failure(failure)
        } catch let error as URLError {
            return .other("URLError \(error.code.rawValue)")
        } catch {
            return .other("\(type(of: error))")
        }
    }

    private static func reply(
        _ status: Int, _ body: String, headers: [String: String] = [:]
    ) -> (Data, URLResponse) {
        (
            Data(body.utf8),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        )
    }

    private static func expect(_ condition: Bool, _ label: String) throws {
        guard condition else { throw TestFailure(description: label) }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}
