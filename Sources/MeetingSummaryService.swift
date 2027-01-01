import Foundation
import QuillAITextCore
import QuillUserIssueCore
import QuillSummaryFormatCore
import QuillSummaryGenerationCore
import QuillProviderCore

protocol MeetingSummaryGenerating: Sendable {
    func generate(
        source: MeetingSummarySource
    ) async throws -> MeetingSummaryGenerationResult
}

private struct MeetingSummaryByteTokenCounter: LocalAITokenCounting {
    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        prompt.utf8.count
    }
}

/// Counts with the local model's own tokenizer. A byte count overstates a
/// Korean prompt about fourfold, which leaves too little room to merge
/// partial summaries (#609). Falls back to the byte count when the server
/// is running but can't count; a server that won't start fails as it would
/// for the request itself.
private struct MeetingSummaryLocalTokenCounter: LocalAITokenCounting {
    let executor: AIProcessingBackendExecutor
    let transport: MeetingSummaryService.Transport

    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        try await executor.withEndpoint { [transport] endpoint in
            try await LocalAIEndpointTokenCounter(endpoint: endpoint, transport: transport)
                .tokenCount(forRenderedChatPrompt: prompt)
        }
    }
}

final class MeetingSummaryService: MeetingSummaryGenerating, @unchecked Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private static let requestTimeout: TimeInterval = 120
    /// A local model writes about 50 tokens a second on a fast Mac and
    /// about 20 on a base M1, so its longest response needs more time than
    /// a cloud request.
    private static let localRequestTimeout: TimeInterval = 420
    /// Measured responses need at most about 4,200 tokens. A model stuck
    /// repeating itself stops here as a cut-off response, not after
    /// filling the whole context (#609). A local merge reserves all of it
    /// (#610).
    private static let localCompletionCap = 6_144
    private static let contextWindow = 16_384
    private static let cloudCompletionCeiling = 1_024
    private static let defaultTransport: Transport = { request in
        try await LLMAPITransport.shared.data(for: request)
    }

    private let backendExecutor: AIProcessingBackendExecutor
    /// The model to retry with when the main model fails (#580). A cloud
    /// fallback for a cloud model retries each failed request; any other
    /// pairing reruns the whole summary once on the fallback's backend.
    private let fallbackExecutor: AIProcessingBackendExecutor?
    private let chunker: MeetingSummaryTextChunker
    private let tokenBudgeter: LocalAITokenBudgeter
    /// Passed on to a fallback service, which otherwise picks the counter
    /// for its own backend.
    private let injectedTokenBudgeter: LocalAITokenBudgeter?
    private let transport: Transport
    /// How a local model's reply is read; nil reads it whole.
    private let streamingTransport: ChatCompletionStream.Transport?

    init(
        backendExecutor: AIProcessingBackendExecutor,
        fallbackExecutor: AIProcessingBackendExecutor?,
        chunker: MeetingSummaryTextChunker = MeetingSummaryTextChunker(),
        tokenBudgeter: LocalAITokenBudgeter? = nil,
        transport injectedTransport: Transport? = nil,
        streamingTransport: ChatCompletionStream.Transport? = nil
    ) {
        let transport = injectedTransport ?? Self.defaultTransport
        self.backendExecutor = backendExecutor
        self.fallbackExecutor = fallbackExecutor
        self.chunker = chunker
        self.injectedTokenBudgeter = tokenBudgeter
        let tokenCounter: any LocalAITokenCounting = backendExecutor.choice.isLocal
            ? MeetingSummaryLocalTokenCounter(executor: backendExecutor, transport: transport)
            : MeetingSummaryByteTokenCounter()
        self.tokenBudgeter = tokenBudgeter ?? LocalAITokenBudgeter(
            contextWindow: Self.contextWindow,
            tokenCounter: tokenCounter,
            summaryCompletionTokens: backendExecutor.choice.isLocal
                ? LocalAITokenBudgeter.localSummaryCompletionTokens
                : Self.cloudCompletionCeiling,
            summaryMergeCompletionTokens: backendExecutor.choice.isLocal
                ? Self.localCompletionCap
                : Self.cloudCompletionCeiling
        )
        self.transport = transport
        // A test's own transport stands for every request.
        self.streamingTransport = streamingTransport
            ?? (injectedTransport == nil ? { try await LLMAPITransport.shared.lines(for: $0) } : nil)
    }

    func generate(
        source: MeetingSummarySource
    ) async throws -> MeetingSummaryGenerationResult {
        do {
            return try await generateWithPrimary(source: source)
        } catch let thrown {
            // A failed merge leaves the partial summaries, which are better
            // than none when the fallback can't redo the summary (#1050).
            let mergeFailure = thrown as? MeetingSummaryMergeFailure
            let error = mergeFailure?.cause ?? thrown
            let joinedPartials = mergeFailure.map { withProviderHost($0.joinedPartials) }
            guard let fallback = wholeSummaryFallbackExecutor(),
                  Self.isFallbackEligible(
                      error,
                      primaryIsLocal: backendExecutor.choice.isLocal,
                      fallbackIsLocal: fallback.choice.isLocal
                  ) else {
                if let joinedPartials { return joinedPartials }
                throw error
            }
            // The fallback service applies its own calendar rule: a cloud
            // fallback never gets the calendar event (#529).
            do {
                return try await MeetingSummaryService(
                    backendExecutor: fallback,
                    fallbackExecutor: nil,
                    chunker: chunker,
                    tokenBudgeter: injectedTokenBudgeter,
                    transport: transport,
                    streamingTransport: streamingTransport
                ).generateWithPrimary(source: source)
            } catch let fallbackError {
                // When both fail, report the model the person chose.
                if AIProcessingFallbackPolicy.isCancellation(fallbackError) {
                    throw fallbackError
                }
                if let joinedPartials { return joinedPartials }
                throw error
            }
        }
    }

    private func generateWithPrimary(
        source: MeetingSummarySource
    ) async throws -> MeetingSummaryGenerationResult {
        let result = try await MeetingSummaryGenerator(
            requester: self,
            tokenBudgeter: tokenBudgeter,
            chunker: chunker,
            // A fallback the person chose redoes the whole summary first.
            joinsPartialsWhenMergeFails: wholeSummaryFallbackExecutor() == nil,
            // A local model leaves items out when it merges and takes up to
            // half the time doing it (#1068).
            mergesOnlyOverviews: backendExecutor.choice.isLocal
        ).generate(source: source)
        return withProviderHost(result)
    }

    private func withProviderHost(
        _ result: MeetingSummaryGenerationResult
    ) -> MeetingSummaryGenerationResult {
        var result = result
        if result.backendKind == .cloud {
            result.providerHost = URL(string: backendExecutor.cloudBaseURL)?.host
        }
        return result
    }

    private func requestCloudDraft(
        prompt: MeetingSummaryPrompt
    ) async throws -> MeetingSummaryDraftReply {
        let primary = backendExecutor.choice.modelID
        let baseURL = backendExecutor.cloudBaseURL
        return try await MeetingSummaryCloudModelOrder(
            primary: primary,
            fallback: normalizedFallback(primary: primary),
            isResting: { modelID in
                await LLMCooldownManager.shared.isInCooldown(
                    LLMCooldownIdentity(baseURL: baseURL, model: modelID)
                )
            },
            mayTryFallback: { _ in !Task.isCancelled }
        ).run { [self] modelID in
            try await requestDraft(
                prompt: prompt,
                executor: backendExecutor.replacingChoice(
                    .cloud(modelID: modelID)
                ),
                localResponseFormat: nil
            )
        }
    }

    private func requestDraft(
        prompt: MeetingSummaryPrompt,
        executor: AIProcessingBackendExecutor,
        localCompletionTokens: Int? = nil,
        localResponseFormat: String?
    ) async throws -> MeetingSummaryDraftReply {
        try await executor.withEndpoint { [self] endpoint in
            let request = try makeRequest(
                prompt: prompt,
                endpoint: endpoint,
                localCompletionTokens: localCompletionTokens,
                localResponseFormat: localResponseFormat
            )
            let modelID = endpoint.selectedModelID
            let client = ChatCompletionClient(
                accepts: .success,
                errorCode: .code(allowed: { ProviderDiagnosticCode.normalized($0) }),
                reportsLengthLimit: true,
                transport: transport
            )
            let content: String?
            do {
                if endpoint.kind == .local, let streamingTransport {
                    var repetition = RepeatedTailDetector()
                    content = try await client.streamedContent(
                        for: request, through: streamingTransport, shouldStop: { repetition.append($0) }
                    )
                } else {
                    content = try await client.content(for: request)
                }
            } catch let failure as ChatCompletionFailure {
                switch failure {
                case .timedOut:
                    throw MeetingSummaryError.requestTimedOut(
                        Self.requestTimeout(for: endpoint),
                        modelID: modelID
                    )
                case .rateLimited(let retryAfter, let isDaily, let providerCode):
                    if endpoint.kind == .cloud {
                        // A daily limit outlives a relaunch, however short.
                        await LLMCooldownManager.shared.setCooldown(
                            LLMCooldownIdentity(
                                baseURL: backendExecutor.cloudBaseURL,
                                model: modelID
                            ),
                            retryAfterSeconds: retryAfter,
                            persist: isDaily
                        )
                    }
                    throw MeetingSummaryError.rateLimited(
                        model: modelID,
                        retryAfter: retryAfter,
                        providerCode: providerCode
                    )
                case .http(let statusCode, let providerCode):
                    throw MeetingSummaryError.requestFailed(
                        statusCode: statusCode,
                        providerCode: providerCode,
                        modelID: modelID
                    )
                case .invalidReply:
                    throw MeetingSummaryError.invalidResponse(.responseEnvelope, modelID: modelID)
                case .lengthLimited:
                    throw MeetingSummaryError.invalidResponse(.outputTruncated, modelID: modelID)
                }
            } catch {
                // A cancelled request stays a cancellation so it is never
                // retried with the fallback.
                if AIProcessingFallbackPolicy.isCancellation(error) {
                    throw error
                }
                throw MeetingSummaryError.requestFailed(
                    statusCode: 0,
                    providerCode: nil,
                    modelID: modelID
                )
            }
            // A local model that only repeats itself is stopped there, as if it
            // had reached its limit.
            guard let content else {
                throw MeetingSummaryError.invalidResponse(.outputTruncated, modelID: modelID)
            }
            let config = ModelConfiguration.config(for: endpoint.selectedModelID)
            let cleaned = config.shouldStripThinkTags
                ? ModelConfiguration.stripThinkTags(content)
                : content
            let trimmed = cleaned.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard !trimmed.isEmpty else {
                throw MeetingSummaryError.emptyOutput(
                    modelID: endpoint.selectedModelID
                )
            }
            let draft: MeetingSummaryDraftContentV2
            do {
                draft = try MeetingSummaryStrictDecoder.decode(trimmed)
            } catch let error as MeetingSummaryError {
                throw error.attributing(modelID: endpoint.selectedModelID)
            }
            return MeetingSummaryDraftReply(
                draft: draft,
                modelID: endpoint.selectedModelID,
                backendKind: endpoint.kind == .local ? .local : .cloud
            )
        }
    }

    private static func responseFormat(prose: String, onlyOverview: Bool = false) -> String {
        #"{"type":"json_schema","json_schema":{"name":"meeting_summary","schema":\#(MeetingSummaryResponseSchema.json(prose: prose, limitsOverviewQuotes: onlyOverview, onlyOverview: onlyOverview))}}"#
    }

    /// Generated prose with no CJK ideographs, for an output language that
    /// doesn't write them. A small local model can otherwise drift into
    /// Chinese mid-summary (#613). A pattern matches the string's raw JSON
    /// text, so `"` and `\` only come as part of an escape; a bare one
    /// would let the model run past the string's end.
    private static let proseWithoutHanSchema = #"{"type":"string","pattern":"^([^\"\\\\\\x00-\\x1f\u3400-\u9fff\uf900-\ufaff]|\\\\[\"\\\\/bfnrt])+$"}"#

    private static let responseFormat = responseFormat(prose: MeetingSummaryResponseSchema.prose)

    /// Source quotes are not constrained, so Hanja spoken in the meeting is
    /// still quoted as is.
    private static func responseFormatJSON(
        outputLanguageCode: String,
        onlyOverview: Bool
    ) -> String {
        let primaryCode = SpokenLanguageResolver.supportedCode(outputLanguageCode)?
            .split(separator: "-").first
        let allowsHan = primaryCode == nil || primaryCode == "zh" || primaryCode == "ja"
        return responseFormat(
            prose: allowsHan ? MeetingSummaryResponseSchema.prose : proseWithoutHanSchema,
            onlyOverview: onlyOverview
        )
    }

    private static func requestTimeout(for endpoint: AIProcessingEndpoint) -> TimeInterval {
        endpoint.kind == .local ? localRequestTimeout : requestTimeout
    }

    private func makeRequest(
        prompt: MeetingSummaryPrompt,
        endpoint: AIProcessingEndpoint,
        localCompletionTokens: Int?,
        localResponseFormat: String?
    ) throws -> URLRequest {
        let config = ModelConfiguration.config(for: endpoint.selectedModelID)
        let isLocal = endpoint.kind == .local
        return try ChatCompletionRequest(
            model: endpoint.requestModelID,
            system: prompt.system,
            user: prompt.user,
            completionCeiling: isLocal
                ? localCompletionTokens ?? tokenBudgeter.summaryCompletionTokens
                : Self.cloudCompletionCeiling,
            reasoningEffort: config.reasoningEffort,
            includeReasoning: config.includeReasoning,
            sendsLegacyCompletionCeiling: isLocal,
            // A small local model drops null keys or leaves quotes inside a
            // string unescaped; llama-server can only sample JSON that fits
            // the shape the decoder requires (#611).
            responseFormatJSON: isLocal ? localResponseFormat ?? Self.responseFormat : nil
        ).urlRequest(
            baseURL: endpoint.baseURL,
            authorizationToken: endpoint.authorizationToken,
            timeout: Self.requestTimeout(for: endpoint)
        )
    }

    /// The configured fallback, unless there is none, it can't run, or it
    /// is the main model itself.
    private func usableFallbackExecutor() -> AIProcessingBackendExecutor? {
        guard let fallbackExecutor, fallbackExecutor.isConfigured else { return nil }
        if case .cloud(let modelID) = fallbackExecutor.choice {
            let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let fallback = fallbackExecutor.replacingChoice(.cloud(modelID: trimmed))
            return fallback.choice == backendExecutor.choice ? nil : fallback
        }
        return fallbackExecutor.choice == backendExecutor.choice ? nil : fallbackExecutor
    }

    /// A cloud fallback for a cloud model, retried per request.
    private func normalizedFallback(primary: String) -> String? {
        guard !backendExecutor.choice.isLocal,
              case .cloud(let modelID)? = usableFallbackExecutor()?.choice,
              modelID != primary else {
            return nil
        }
        return modelID
    }

    /// A fallback that reruns the whole summary: any fallback for a local
    /// model, or a local fallback for a cloud model.
    private func wholeSummaryFallbackExecutor() -> AIProcessingBackendExecutor? {
        guard let fallback = usableFallbackExecutor() else { return nil }
        guard backendExecutor.choice.isLocal || fallback.choice.isLocal else {
            return nil
        }
        return fallback
    }

    /// Whether the whole summary may run again on the fallback.
    private static func isFallbackEligible(
        _ error: Error,
        primaryIsLocal: Bool,
        fallbackIsLocal: Bool
    ) -> Bool {
        if AIProcessingFallbackPolicy.isCancellation(error) { return false }
        if primaryIsLocal, AIProcessingFallbackPolicy.isLocalRuntimeFailure(error) {
            return true
        }
        guard let error = error as? MeetingSummaryError else { return false }
        return MeetingSummaryFallbackPolicy.shouldFallBack(
            after: error,
            fromLocal: primaryIsLocal,
            toLocal: fallbackIsLocal
        )
    }
}

extension MeetingSummaryService: MeetingSummaryDraftRequesting {
    var backendKind: MeetingSummaryBackendKind {
        backendExecutor.choice.isLocal ? .local : .cloud
    }

    func requestDraft(
        _ request: MeetingSummaryDraftRequest
    ) async throws -> MeetingSummaryDraftReply {
        if backendExecutor.choice.isLocal {
            // A local response may use the context the prompt leaves, up to
            // the cap.
            return try await requestDraft(
                prompt: request.prompt,
                executor: backendExecutor,
                localCompletionTokens: min(
                    request.budget.sourceTokenLimit + request.budget.maxCompletionTokens,
                    Self.localCompletionCap
                ),
                localResponseFormat: Self.responseFormatJSON(
                    outputLanguageCode: request.outputLanguageCode,
                    onlyOverview: request.prompt.asksOnlyForOverview
                )
            )
        }
        return try await requestCloudDraft(prompt: request.prompt)
    }
}
