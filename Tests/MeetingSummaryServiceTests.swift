import CryptoKit
import Foundation
import QuillAITextCore
import QuillProviderCore
import QuillUserIssueCore
import QuillSummaryFormatCore
import QuillSummaryGenerationCore

#if !QUILL_GROUPED_TEST_RUNNER
@main
#endif
struct MeetingSummaryServiceTests {
    private static let summaryLanguage = MeetingSummaryLanguageContext(
        requestedOutputLanguage: "English",
        appliedLanguageCode: "en",
        resolutionSource: .configured
    )

    static func main() async throws {
        try await testCloudRequestUsesSummaryPromptAndStrictJSON()
        try await testLocalRequestUsesLoopbackWithoutAuthorization()
        try await testChatCompletionRequestsStayFixed()
        try testChatCompletionRequestRejectsABadSchema()
        try testUnknownTopLevelKeyIsRejected()
        try testOwnerAndDueDateMayBeNull()
        try testNestedOverviewQuotesAreUnwrappedOnlyWhenAsked()
        try await testExactChunkSizingKeepsTheFractionalByteRatio()
        try await testChunkSizingCountsARatioBelowOneAsOne()
        try await testDenseChunkIsSplitAgainUntilItsPromptFits()
        try await testChunksWithoutADenseSectionStayTheByteCut()
        try await testUnsplittableDenseChunkFailsAsOverBudget()
        try await testWhitespaceOnlyResplitPieceIsDropped()
        try await testCompactMergeIsSkippedWithTheSameRoom()
        try await testRateLimitUsesConfiguredFallback()
        try await testDailyLimitUnderAnHourIsKeptAcrossARelaunch()
        try await testRateLimitRetainsAllowlistedProviderCode()
        try await testFallbackTerminalFailureReportsPrimaryModel()
        try await testCloudFallbackRunsOnServerErrorButNotNetworkFailure()
        try await testFailedSummaryFallbackReportsPrimaryError()
        try await testCloudPrimaryFallsBackToLocalModel()
        try await testLocalPrimaryFallsBackToCloudWithoutCalendar()
        try await testLocalPrimaryWithoutFallbackNeverCallsCloud()
        try await testCancelledSummaryNeverFallsBack()
        try await testSummaryFallbackEqualToPrimaryIsNotRetried()
        try await testTraditionalChineseSameAsSpokenUsesTraditionalPromptAndValidator()
        try await testLongTranscriptExtractsEveryChunkThenMerges()
        try await testHierarchyUsesBoundedIntermediateMergesAndCompletionCeiling()
        try await testHierarchyCarriesSingletonTailIntoNextMergeRound()
        try await testUnresolvedCitationReturnsUnverifiedSummaryWithoutExtraModelCall()
        try await testMissingCitationReturnsUnverifiedSummary()
        try await testNullPointCitationReturnsUnverifiedSummary()
        try await testNullOverviewCitationReturnsUnverifiedSummary()
        try await testChunkFailureDoesNotReturnPartialSummary()
        try await testTruncatedResponseReportsOutputTruncated()
        try await testLocalSummaryCountsTokensWithLocalServer()
        try await testLocalMergeLeavesTheFullResponseRoom()
        try await testLocalMergeFallsBackToTheExtractionRoom()
        try await testLocalSchemaLimitsEachListButNotTheQuotes()
        try await testMergeDropsRepeatedItems()
        try await testSummaryJoinsKoreanUnits()
        try await testSameSentenceShowsInOneList()
        try await testSameSentenceShowsInOneListWithoutAMerge()
        try await testKeptItemTakesTheDroppedItemsQuote()
        try await testPromptSaysWhatBelongsInEachList()
        try await testWrongLanguageIsAskedOnceMore()
        try await testMergeThatRepeatsItselfJoinsThePartialSummaries()
        try await testChunkThatRepeatsItselfIsSplitOnce()
        try await testLocalChunkWithAnUnusableReplyIsHalved()
        try await testLocalReplyThatRepeatsItselfIsStopped()
        try await testLocalReplyIsReadAsItIsWritten()
        try await testUnreadablePartsAreLeftOutAndMarked()
        try testCompleteItemsOfAnUnreadableReplyAreRead()
        try testLocalSummaryFailureDoesNotBlameAProvider()
        try await testUnreadableMergeJoinsThePartialSummaries()
        try await testJoinedPartialsGetOneOverview()
        try await testUnreadableIntermediateMergeJoinsEveryPartial()
        try await testPartialsTooBigToMergeAreJoined()
        try await testOtherMergeFailuresStillFail()
        try await testFailedMergeUsesTheFallbackThenThePartials()
        try await testLocalSummaryJoinsItsItemsWithoutTheModel()
        try testMergePromptUsesSummaryResponseShape()
        try await testOnlyOverviewsAreMergedAndNoItemIsLost()
        try testRestatedKeyPointsGoOnlyWhenAnotherItemTellsAll()
        try await testLocalSchemaKeepsHanOutOfProseUnlessTheLanguageWritesIt()
        try testUserIssueMapsToSummaryDomainCodes()
        try testInvalidResponseUsesSafeResponseEnvelopeSubtype()
        try testSafeFailureSubtypeMappingsCoverSummaryValidation()
        try testAttemptDoesNotSerializeSecretsOrProviderBody()
        try testProviderCodeAllowlistExcludesUnsafeValues()
        try await testProviderResponseCodeIsNormalizedBeforeErrorPropagation()
        try await testSameAsSpokenKoreanUsesKoreanPromptAndValidator()
        print("MeetingSummaryServiceTests passed")
    }

    private static let successfulReadinessProbe: LocalAIServerManager.ReadinessProbe = { request in
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data("{\"choices\":[{\"message\":{\"content\":\"OK\"}}]}".utf8), response)
    }

    private static func testUserIssueMapsToSummaryDomainCodes() throws {
        let unavailableCases: [MeetingSummaryError] = [
            .requestFailed(statusCode: 500, providerCode: nil),
            .rateLimited(model: "m", retryAfter: 1),
            .requestTimedOut(120),
            .invalidInput,
            .sourceChanged
        ]
        for error in unavailableCases {
            let issue = error.userIssue(
                providerHost: "api.example.com",
                modelID: "summary/model",
                localBackend: nil
            )
            try expect(
                issue.code == .meetingSummaryUnavailable,
                "\(error) maps to meetingSummaryUnavailable"
            )
            try expect(
                issue.recoveryAction == .none,
                "\(error) has no recovery action"
            )
        }

        for error: MeetingSummaryError in [.invalidResponse(.responseEnvelope), .emptyOutput()] {
            let issue = error.userIssue(
                providerHost: "api.example.com",
                modelID: "summary/model",
                localBackend: nil
            )
            try expect(
                issue.code == .meetingSummaryInvalidResponse,
                "\(error) maps to meetingSummaryInvalidResponse"
            )
            try expect(
                issue.recoveryAction == .none,
                "\(error) has no recovery action"
            )
        }

        let authIssue = MeetingSummaryError.requestFailed(
            statusCode: 401,
            providerCode: nil
        ).userIssue(
            providerHost: "api.example.com",
            modelID: "summary/model",
            localBackend: nil
        )
        try expect(
            authIssue.code == .authenticationFailed,
            "401 maps to authenticationFailed"
        )
        try expect(
            authIssue.recoveryAction == .openProviderSettings,
            "401 opens provider settings"
        )
    }

    private static func testInvalidResponseUsesSafeResponseEnvelopeSubtype() throws {
        let issue = MeetingSummaryError.invalidResponse(
            .responseEnvelope
        ).userIssue(
            providerHost: "api.example.com",
            modelID: "summary/model",
            localBackend: nil
        )

        try expect(
            issue.context.meetingSummaryFailureSubtype == .responseEnvelope,
            "invalid summary envelopes retain only the safe response-envelope category"
        )
    }

    private static func testSafeFailureSubtypeMappingsCoverSummaryValidation() throws {
        let cases: [(MeetingSummaryError, MeetingSummaryFailureSubtype)] = [
            (.invalidResponse(.jsonSchema), .jsonSchema),
            (.invalidResponse(.outputTruncated), .outputTruncated),
            (.invalidResponse(.contextBudget), .contextBudget),
            (.invalidResponse(.mergeBudget), .mergeBudget),
            (.emptyOutput(), .emptyOutput),
            (.outputRejected(.sourceQuoteMissing), .sourceEvidenceMissing),
            (.outputRejected(.sourceQuoteNotFound), .sourceQuoteNotFound),
            (.outputRejected(.overviewEvidenceCountInvalid), .overviewEvidenceCountInvalid),
            (.outputRejected(.overviewEvidenceQuoteDuplicate), .overviewEvidenceQuoteDuplicate),
            (.outputRejected(.ownerNotGrounded), .ownerNotGrounded),
            (.outputRejected(.dueDateNotGrounded), .dueDateNotGrounded),
            (.outputRejected(.languageMismatch), .languageMismatch)
        ]

        for (error, expectedSubtype) in cases {
            let issue = error.userIssue(
                providerHost: "api.example.com",
                modelID: "summary/model",
                localBackend: nil
            )
            try expect(
                issue.context.meetingSummaryFailureSubtype == expectedSubtype,
                "\(error) maps to the bounded summary failure subtype \(expectedSubtype)"
            )
            let encoded = String(data: try JSONEncoder().encode(issue), encoding: .utf8)!
            try expect(
                encoded.contains(expectedSubtype.rawValue),
                "the app-owned summary failure subtype persists by its closed raw value"
            )
        }
    }

    private static func testAttemptDoesNotSerializeSecretsOrProviderBody() throws {
        let issue = MeetingSummaryError.requestFailed(
            statusCode: 503,
            providerCode: "temporarily_unavailable"
        ).userIssue(
            providerHost: "api.example.com",
            modelID: "summary/model",
            localBackend: nil
        )
        let attempt = MeetingSummaryAttempt(
            occurredAt: Date(timeIntervalSince1970: 2_000),
            outcome: .failed,
            backendKind: .cloud,
            modelID: "summary/model",
            providerHost: "api.example.com",
            language: nil,
            issue: issue
        )
        let encoded = String(data: try JSONEncoder().encode(attempt), encoding: .utf8)!

        precondition(encoded.contains("temporarily_unavailable"))
        precondition(!encoded.contains("sk-secret"))
        precondition(!encoded.contains("provider response body"))
        precondition(!encoded.contains("회의 전사문"))
    }

    private static func testProviderCodeAllowlistExcludesUnsafeValues() throws {
        let unsafeCodes = [
            String(repeating: "x", count: 129),
            "temporarily unavailable",
            "temporary\nunavailable",
            "sk-secret-api-key",
            "Bearer secret-token",
            "Authorization: Bearer secret-token",
            #"{\"error\":{\"message\":\"provider response body\"}}"#,
            "회의 전사문",
            "AIza" + String(repeating: "a", count: 35),
            "ghp_" + String(repeating: "a", count: 36),
            "xoxb-" + [
                String(repeating: "1", count: 12),
                String(repeating: "2", count: 12),
                String(repeating: "a", count: 24)
            ].joined(separator: "-"),
            "sk_live_" + String(repeating: "a", count: 24)
        ]
        for code in unsafeCodes {
            let issue = MeetingSummaryError.requestFailed(
                statusCode: 503,
                providerCode: code
            ).userIssue(
                providerHost: "api.example.com",
                modelID: "summary/model",
                localBackend: nil
            )
            let attempt = MeetingSummaryAttempt(
                occurredAt: Date(timeIntervalSince1970: 2_000),
                outcome: .failed,
                backendKind: .cloud,
                modelID: "summary/model",
                providerHost: "api.example.com",
                language: nil,
                issue: issue
            )
            let encoded = String(
                data: try JSONEncoder().encode(attempt),
                encoding: .utf8
            )!

            try expect(
                issue.context.providerCode == nil,
                "unsafe provider code is discarded: \(code)"
            )
            try expect(
                !encoded.contains(code),
                "unsafe provider code is not serialized: \(code)"
            )
            try expect(
                !issue.presentation().detailsRows.contains { $0.value == code },
                "unsafe provider code is not shown in Details: \(code)"
            )
        }

        let safeCode = "temporarily_unavailable"
        let safeIssue = MeetingSummaryError.requestFailed(
            statusCode: 503,
            providerCode: safeCode
        ).userIssue(
            providerHost: "api.example.com",
            modelID: "summary/model",
            localBackend: nil
        )
        try expect(
            safeIssue.context.providerCode == safeCode,
            "allowlisted provider identifiers remain available for diagnostics"
        )
        let safeAttempt = MeetingSummaryAttempt(
            occurredAt: Date(timeIntervalSince1970: 2_000),
            outcome: .failed,
            backendKind: .cloud,
            modelID: "summary/model",
            providerHost: "api.example.com",
            language: nil,
            issue: safeIssue
        )
        let safeEncoded = String(
            data: try JSONEncoder().encode(safeAttempt),
            encoding: .utf8
        )!
        try expect(
            safeEncoded.contains(safeCode),
            "allowlisted provider code remains in attempt diagnostics"
        )
        try expect(
            safeIssue.presentation().detailsRows.contains {
                $0.label == "Provider code" && $0.value == safeCode
            },
            "allowlisted provider code remains in Details"
        )
    }

    private static func testProviderResponseCodeIsNormalizedBeforeErrorPropagation() async throws {
        let service = makeCloudService { request in
            try providerErrorResponse(
                request: request,
                statusCode: 503,
                code: "sk-secret-api-key"
            )
        }

        do {
            _ = try await service.generate(
                source: MeetingSummarySource(
                    transcript: summaryTranscript,
                    calendar: nil,
                    languageContext: summaryLanguage
                )
            )
            throw MeetingSummaryServiceTestFailure("Expected provider failure")
        } catch let failure as MeetingSummaryServiceTestFailure {
            throw failure
        } catch let error as MeetingSummaryError {
            guard case .requestFailed(
                statusCode: 503,
                providerCode: nil,
                modelID: _
            ) = error else {
                throw MeetingSummaryServiceTestFailure(
                    "unsafe response code must be discarded before propagation"
                )
            }
        }
    }

    private static func testSameAsSpokenKoreanUsesKoreanPromptAndValidator() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let sourceQuote = "회의에서 다음 주 화요일에 출시하기로 결정했습니다."
        let source = MeetingSummarySource(
            transcript: sourceQuote,
            calendar: nil,
            languageContext: MeetingSummaryLanguageContext(
                requestedOutputLanguage: "",
                appliedLanguageCode: "ko",
                resolutionSource: .engineDetected
            )
        )
        let koreanJSON = #"{"overview":{"text":"팀은 다음 주 화요일에 출시하기로 결정했습니다.","sourceQuotes":["회의에서 다음 주 화요일에 출시하기로 결정했습니다."]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
        let service = makeCloudService { request in
            recorder.record(request)
            return try successResponse(request: request, content: koreanJSON)
        }

        let result = try await service.generate(source: source)
        let request = try recorder.requests().only()
        let messages = try array(try requestBody(request)["messages"])
        let system = try string(try dictionary(messages[0])["content"])

        try expect(
            system.contains("Write generated summary prose in Korean."),
            "Same as spoken Korean uses the stable Korean prompt name"
        )
        try expect(
            result.draft.overview.text == "팀은 다음 주 화요일에 출시하기로 결정했습니다.",
            "Korean generated prose passes validation for Korean source context"
        )
    }

    private static func testCloudRequestUsesSummaryPromptAndStrictJSON() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeCloudService { request in
            recorder.record(request)
            return try successResponse(request: request, content: validJSON)
        }
        let start = Date(timeIntervalSince1970: 1_000)
        let source = MeetingSummarySource(
            transcript: summaryTranscript,
            calendar: MeetingSummaryCalendarContext(
                title: "Product Weekly",
                start: start,
                end: start.addingTimeInterval(1_800),
                attendees: ["Adaeze Okafor", "linnea@example.com"]
            ),
            languageContext: summaryLanguage
        )

        let result = try await service.generate(source: source)
        let request = try recorder.requests().only()
        let body = try requestBody(request)
        let messages = try array(body["messages"])
        let system = try string(try dictionary(messages[0])["content"])
        let user = try string(try dictionary(messages[1])["content"])

        try expect(result.draft.overview.text == "Release review", "decoded overview")
        try expect(request.url?.path.hasSuffix("/chat/completions") == true, "chat completions path")
        try expect(
            request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key",
            "cloud authorization"
        )
        try expect(system.contains("source quote"), "evidence contract")
        try expect(
            system.contains("Use no more than two source quotes for overview evidence."),
            "overview evidence is bounded"
        )
        try expect(user.contains("\"feature\":\"meeting_summary_extraction\""), "summary source envelope")
        // #529: calendar events never go to a cloud model.
        guard let calendar = source.calendar else { throw MeetingSummaryServiceTestFailure("Missing calendar") }
        try expectNoCalendar(in: recorder.requests(), calendar: calendar)
        try expect(body["max_tokens"] == nil, "cloud Summary omits the local legacy completion key")
        try expect(body["response_format"] == nil, "a cloud Summary request is not JSON-schema constrained")
        try expect(
            body["max_completion_tokens"] as? Int == 1_024,
            "cloud Summary keeps the 1,024-token completion ceiling"
        )
    }

    /// Pins each Summary request the service hands to its transport, so
    /// moving the request builder into shared code can't change it. Prompt
    /// text is pinned by the prompt tests; here it is only a placeholder.
    /// The local schema is spliced in as text, so it is pinned by the digest
    /// of its exact bytes.
    private static func testChatCompletionRequestsStayFixed() async throws {
        // Its own path, so a cooldown left by another test can't block it.
        let runID = UUID().uuidString
        // Japanese gets the schema that allows Han characters.
        let japaneseTranscript = "リリースの確認です。金曜日に出荷します。"
        let japaneseJSON = #"{"overview":{"text":"リリースの確認です。","sourceQuotes":["リリースの確認です。"]},"keyPoints":[],"decisions":[{"text":"金曜日に出荷します。","sourceQuote":"金曜日に出荷します。"}],"actionItems":[],"openQuestions":[]}"#
        func captured(_ executor: AIProcessingBackendExecutor, outputLanguageCode: String) async throws -> String {
            let japanese = outputLanguageCode == "ja"
            let recorder = MeetingSummaryRequestRecorder()
            let service = MeetingSummaryService(
                backendExecutor: executor,
                fallbackExecutor: nil,
                transport: { request in
                    recorder.record(request)
                    return try successResponse(request: request, content: japanese ? japaneseJSON : validJSON)
                }
            )
            _ = try await service.generate(
                source: MeetingSummarySource(
                    transcript: japanese ? japaneseTranscript : summaryTranscript,
                    calendar: nil,
                    languageContext: MeetingSummaryLanguageContext(
                        requestedOutputLanguage: outputLanguageCode,
                        appliedLanguageCode: outputLanguageCode,
                        resolutionSource: .configured
                    )
                )
            )
            return try canonicalChatRequest(try recorder.requests().only())
                .replacingOccurrences(of: runID, with: "<run>")
        }
        func cloud(_ modelID: String) -> AIProcessingBackendExecutor {
            AIProcessingBackendExecutor(
                choice: .cloud(modelID: modelID),
                cloudBaseURL: "https://api.example.com/openai/v1/\(runID)",
                cloudAPIKey: "test-key"
            )
        }
        func local() -> AIProcessingBackendExecutor {
            let process = MeetingSummaryFakeProcess()
            return AIProcessingBackendExecutor(
                choice: .localAI(modelID: LocalAIModelCatalog.quality.id),
                cloudBaseURL: "https://api.example.com/openai/v1/\(runID)",
                cloudAPIKey: "cloud-secret",
                localServerManager: LocalAIServerManager(
                    launchProcess: { _, _, port, _ in (process, port) },
                    pollHealth: { _ in true },
                    readinessProbe: successfulReadinessProbe,
                    validateModel: { _ in .ready }
                ),
                localAIAvailability: LocalAIProcessingAvailability(
                    isAppleSilicon: true,
                    runnerIsExecutable: true,
                    physicalMemory: 16 * 1024 * 1024 * 1024
                )
            )
        }

        let requests: [(String, String)] = [
            ("cloud", try await captured(cloud("primary/model"), outputLanguageCode: "en")),
            ("cloud default", try await captured(cloud(ModelConfiguration.defaultLLMModelID), outputLanguageCode: "en")),
            ("local en", try await captured(local(), outputLanguageCode: "en")),
            ("local ja", try await captured(local(), outputLanguageCode: "ja"))
        ]
        let pinned: [String: String] = [
            "cloud": #"""
                POST https://api.example.com/openai/v1/<run>/chat/completions
                timeout 120.0
                Authorization: Bearer test-key
                Content-Type: application/json
                {"max_completion_tokens":1024,"messages":[{"content":"<system>","role":"system"},{"content":"<user>","role":"user"}],"model":"primary\/model","temperature":0}
                """#,
            "cloud default": #"""
                POST https://api.example.com/openai/v1/<run>/chat/completions
                timeout 120.0
                Authorization: Bearer test-key
                Content-Type: application/json
                {"include_reasoning":false,"max_completion_tokens":1024,"messages":[{"content":"<system>","role":"system"},{"content":"<user>","role":"user"}],"model":"openai\/gpt-oss-20b","reasoning_effort":"low","temperature":0}
                """#,
            "local en": #"""
                POST http://127.0.0.1:<port>/v1/chat/completions
                timeout 420.0
                Content-Type: application/json
                {"max_completion_tokens":6144,"max_tokens":6144,"messages":[{"content":"<system>","role":"system"},{"content":"<user>","role":"user"}],"model":"local","response_format":"a30ba67e4e9b6018d6935f89d1e270632bddf35b2aa01e4386513a2486277bbd","temperature":0}
                """#,
            "local ja": #"""
                POST http://127.0.0.1:<port>/v1/chat/completions
                timeout 420.0
                Content-Type: application/json
                {"max_completion_tokens":6144,"max_tokens":6144,"messages":[{"content":"<system>","role":"system"},{"content":"<user>","role":"user"}],"model":"local","response_format":"df85aa0aae15c599530d65887470bb83aca718e71ce82face27c816c9e19072f","temperature":0}
                """#
        ]
        for (label, request) in requests {
            try expect(request == pinned[label], "the \(label) request stays the same:\n\(request)")
        }
    }

    /// A schema that isn't a JSON object would leave a broken body.
    private static func testChatCompletionRequestRejectsABadSchema() throws {
        for schema in ["", "{\"type\":", "[]"] {
            do {
                _ = try ChatCompletionRequest(
                    model: "local",
                    system: "system",
                    user: "user",
                    completionCeiling: 16,
                    responseFormatJSON: schema
                ).urlRequest(
                    baseURL: URL(string: "http://127.0.0.1:8080/v1")!,
                    authorizationToken: nil,
                    timeout: 1
                )
                throw MeetingSummaryServiceTestFailure("a bad schema \(schema) is rejected")
            } catch ChatCompletionRequestError.invalidResponseFormat {}
        }
    }

    /// The request as text: method, URL, headers, timeout, then the body
    /// with sorted keys, each message's text replaced by its role, and the
    /// spliced local schema replaced by the digest of its raw bytes.
    private static func canonicalChatRequest(_ request: URLRequest) throws -> String {
        var body = try requestBody(request)
        if let messages = body["messages"] as? [[String: Any]] {
            body["messages"] = messages.map { message in
                var message = message
                if message["content"] is String {
                    message["content"] = "<\(message["role"] as? String ?? "?")>"
                }
                return message
            }
        }
        if body["response_format"] != nil {
            let rawBody = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            guard let start = rawBody.range(of: #","response_format":"#),
                  rawBody.hasSuffix("}") else {
                throw MeetingSummaryServiceTestFailure("Missing spliced response_format")
            }
            let rawFormat = rawBody[start.upperBound..<rawBody.index(before: rawBody.endIndex)]
            body["response_format"] = SHA256.hash(data: Data(rawFormat.utf8))
                .map { String(format: "%02x", $0) }
                .joined()
        }
        var url = request.url?.absoluteString ?? ""
        if let port = request.url?.port, request.url?.host == "127.0.0.1" {
            url = url.replacingOccurrences(of: ":\(port)/", with: ":<port>/")
        }
        let headers = (request.allHTTPHeaderFields ?? [:])
            .sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }
        let bodyText = String(
            data: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]),
            encoding: .utf8
        ) ?? ""
        return ([
            "\(request.httpMethod ?? "") \(url)",
            "timeout \(request.timeoutInterval)"
        ] + headers + [bodyText]).joined(separator: "\n")
    }

    private static func testLocalRequestUsesLoopbackWithoutAuthorization() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let process = MeetingSummaryFakeProcess()
        let manager = LocalAIServerManager(
            launchProcess: { _, _, port, _ in (process, port) },
            pollHealth: { _ in true },
            readinessProbe: successfulReadinessProbe,
            validateModel: { _ in .ready }
        )
        let service = MeetingSummaryService(
            backendExecutor: AIProcessingBackendExecutor(
                choice: .localAI(modelID: LocalAIModelCatalog.quality.id),
                cloudBaseURL: "https://api.example.com/openai/v1",
                cloudAPIKey: "cloud-secret",
                localServerManager: manager,
                localAIAvailability: LocalAIProcessingAvailability(
                    isAppleSilicon: true,
                    runnerIsExecutable: true,
                    physicalMemory: 16 * 1024 * 1024 * 1024
                )
            ),
            fallbackExecutor: nil,
            transport: { request in
                recorder.record(request)
                return try successResponse(request: request, content: validJSON)
            }
        )

        let start = Date(timeIntervalSince1970: 1_000)
        _ = try await service.generate(
            source: MeetingSummarySource(
                transcript: summaryTranscript,
                calendar: MeetingSummaryCalendarContext(
                    title: "Product Weekly",
                    start: start,
                    end: start.addingTimeInterval(1_800),
                    attendees: ["Ada", "Lin"]
                ),
                languageContext: summaryLanguage
            )
        )

        let request = try recorder.requests().only()
        let body = try requestBody(request)
        // #529: a local model still gets the calendar event.
        try expect(try userMessage(request).contains("Product Weekly"), "a local request keeps the calendar")
        // The same object the cloud check looks for, escaped in the body.
        try expect(try userMessage(request).contains("\"calendar\":{"), "the calendar object's shape")
        let requestText = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        try expect(requestText.contains("\\\"calendar\\\":{"), "the escaped shape the cloud check uses")
        try expect(request.url?.host == "127.0.0.1", "local loopback host")
        try expect(
            request.value(forHTTPHeaderField: "Authorization") == nil,
            "local authorization omitted"
        )
        try expect(body["model"] as? String == "local", "local request model")
        let ceiling = try int(body["max_completion_tokens"])
        try expect(
            (4_096...6_144).contains(ceiling),
            "local Summary leaves 4,096 to 6,144 tokens for the response"
        )
        try expect(request.timeoutInterval == 420, "a local Summary request waits up to 420 seconds")
        // #611: llama-server samples only JSON in the decoder's shape.
        let format = try dictionary(body["response_format"])
        try expect(format["type"] as? String == "json_schema", "a local Summary request constrains its JSON")
        let schema = try dictionary(try dictionary(format["json_schema"])["schema"])
        try expect(
            Set(try array(schema["required"]).compactMap { $0 as? String })
                == ["overview", "keyPoints", "decisions", "actionItems", "openQuestions"],
            "the schema requires every Summary key"
        )
        let actionItem = try dictionary(
            try dictionary(try dictionary(schema["properties"])["actionItems"])["items"]
        )
        try expect(
            Set(try array(actionItem["required"]).compactMap { $0 as? String })
                == ["task", "owner", "dueDate", "sourceQuote"],
            "an action item must carry its nullable owner and due date"
        )
        try expect(actionItem["additionalProperties"] as? Bool == false, "an action item allows no other keys")
        // llama-server makes the model write keys in schema order, so it
        // must be the prompt's order on every launch.
        let rawBody = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        guard let formatStart = rawBody.range(of: #""response_format":"#) else {
            throw MeetingSummaryServiceTestFailure("Missing response_format")
        }
        let rawFormat = String(rawBody[formatStart.upperBound...])
        func offsets(_ keys: [String], in text: String) -> [Int] {
            keys.map { key in
                text.range(of: "\"\(key)\":{").map {
                    text.distance(from: text.startIndex, to: $0.lowerBound)
                } ?? -1
            }
        }
        let summaryKeys = offsets(
            ["overview", "keyPoints", "decisions", "actionItems", "openQuestions"],
            in: rawFormat
        )
        try expect(!summaryKeys.contains(-1) && summaryKeys == summaryKeys.sorted(), "the schema lists Summary keys in prompt order")
        guard let actionStart = rawFormat.range(of: #""actionItems":"#) else {
            throw MeetingSummaryServiceTestFailure("Missing actionItems schema")
        }
        let actionKeys = offsets(
            ["task", "owner", "dueDate", "sourceQuote"],
            in: String(rawFormat[actionStart.upperBound...])
        )
        try expect(!actionKeys.contains(-1) && actionKeys == actionKeys.sorted(), "the schema lists action item keys in prompt order")
        try expect(body["max_tokens"] as? Int == ceiling, "local Summary sends the legacy completion key too")
    }

    private static func testUnknownTopLevelKeyIsRejected() throws {
        let invalid = validJSON.dropLast() + #", "unexpected": true}"#
        try expectFailure("unknown top-level key") {
            _ = try MeetingSummaryStrictDecoder.decode(String(invalid))
        }
    }

    private static func testOwnerAndDueDateMayBeNull() throws {
        let decoded = try MeetingSummaryStrictDecoder.decode(validJSON)
        try expect(decoded.actionItems.count == 1, "one action item")
        try expect(decoded.actionItems[0].owner == nil, "null owner")
        try expect(decoded.actionItems[0].dueDate == nil, "null due date")
    }

    /// The iPhone's small local model wraps overview quotes one level
    /// deeper; only the iPhone asks to unwrap them.
    private static func testNestedOverviewQuotesAreUnwrappedOnlyWhenAsked() throws {
        let nested = #"{"overview":{"text":"Release review","sourceQuotes":[["Release review."]]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
        try expectFailure("nested overview quotes without unwrapping") {
            _ = try MeetingSummaryStrictDecoder.decode(nested)
        }
        let decoded = try MeetingSummaryStrictDecoder.decode(
            nested,
            unwrapsNestedSourceQuotes: true
        )
        try expect(
            decoded.overview.sourceQuotes == ["Release review."],
            "one level of overview quotes is unwrapped"
        )
        // #643: a single inner array is unwrapped, dropping null and blank
        // quotes as usual; other shapes are rejected as a schema error, as on
        // the Mac.
        func reply(_ shape: String) -> String {
            #"{"overview":{"text":"Release review","sourceQuotes":"# + shape
                + #"},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
        }
        for (shape, quotes) in [
            (#"[[]]"#, [String]()),
            (#"[[null]]"#, []),
            (#"[["Release review.",null,"  "]]"#, ["Release review."]),
        ] {
            let decoded = try MeetingSummaryStrictDecoder.decode(reply(shape), unwrapsNestedSourceQuotes: true)
            try expect(decoded.overview.sourceQuotes == quotes, "overview quotes shaped \(shape)")
        }
        for shape in [
            #"[["Release review."],"Release review."]"#,
            #"[["Release review."],["Release review."]]"#,
            #"[[["Release review."]]]"#,
        ] {
            do {
                _ = try MeetingSummaryStrictDecoder.decode(reply(shape), unwrapsNestedSourceQuotes: true)
                throw MeetingSummaryServiceTestFailure("overview quotes shaped \(shape) should be rejected")
            } catch let error as MeetingSummaryError where error == .invalidResponse(.jsonSchema) {
            }
        }
    }

    /// #643: when the extraction room isn't smaller than the merge room (the
    /// iPhone and Mac cloud summaries use one value for both), the compact merge pass can't
    /// fit anything new, so it isn't tried. The failure is the same, with half
    /// the merge prompts counted.
    private static func testCompactMergeIsSkippedWithTheSameRoom() async throws {
        func run(extractionRoom: Int) async throws -> (error: MeetingSummaryError?, mergeCounts: Int) {
            let counter = MeetingSummaryMergeCountingTokenCounter()
            let budgeter = LocalAITokenBudgeter(
                contextWindow: 8_192,
                tokenCounter: counter,
                summaryCompletionTokens: extractionRoom,
                summaryMergeCompletionTokens: 2_048
            )
            var thrown: MeetingSummaryError?
            do {
                _ = try await MeetingSummaryGenerator(
                    requester: MeetingSummaryCountingRequester(),
                    tokenBudgeter: budgeter,
                    chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16),
                    joinsPartialsWhenMergeFails: false
                ).generate(source: MeetingSummarySource(
                    transcript: "First line here.\n\nSecond line here.\n\nThird line here.",
                    calendar: nil,
                    languageContext: summaryLanguage
                ))
            } catch let failure as MeetingSummaryMergeFailure {
                thrown = failure.cause
            }
            return (thrown, counter.mergeCounts())
        }
        let sameRoom = try await run(extractionRoom: 2_048)
        let smallerRoom = try await run(extractionRoom: 1_024)
        try expect(sameRoom.error == .invalidResponse(.mergeBudget), "the same room still ends with mergeBudget")
        try expect(smallerRoom.error == .invalidResponse(.mergeBudget), "a smaller room tries the compact pass, then ends the same way")
        try expect(sameRoom.mergeCounts > 0, "merge prompts are counted")
        try expect(sameRoom.mergeCounts < smallerRoom.mergeCounts, "the same room skips the compact pass")
    }

    /// The 266-byte transcript counts as 140 tokens, about 1.9 bytes a
    /// token, with 40 tokens of source room. Flooring the ratio to 1 used to
    /// cut 20-byte chunks (40 * 1 / 2) on the Mac; the exact ratio cuts
    /// 38-byte chunks (40 * 266 / 140 / 2), as the iPhone did (#643).
    private static func testExactChunkSizingKeepsTheFractionalByteRatio() async throws {
        let transcript = (1...12).map { "Line \($0) of the review." }.joined(separator: "\n")
        let requester = MeetingSummaryCountingRequester()
        let budgeter = LocalAITokenBudgeter(
            // 40 tokens of source room after a 1,000-token prompt.
            contextWindow: 1_000 + 1_024 + LocalAITokenBudgeter.safetyMarginTokens + 40,
            tokenCounter: MeetingSummaryRatioTokenCounter()
        )
        _ = try await MeetingSummaryGenerator(
            requester: requester,
            tokenBudgeter: budgeter
        ).generate(source: MeetingSummarySource(
            transcript: transcript,
            calendar: nil,
            languageContext: summaryLanguage
        ))
        let extractions = requester.extractionCount()
        try expect(transcript.utf8.count == 266, "the transcript is 266 bytes")
        try expect(
            extractions == MeetingSummaryTextChunker(maximumSourceBytes: 38).chunks(for: transcript).count
                && extractions == 12,
            "exact sizing cuts 38-byte chunks (got \(extractions) extractions)"
        )
    }

    /// 532 tokens for 266 bytes is half a byte a token; that counts as 1, so
    /// the 40 tokens of source room cut 20-byte chunks (40 * 1 / 2), not
    /// 10-byte ones.
    private static func testChunkSizingCountsARatioBelowOneAsOne() async throws {
        let transcript = (1...12).map { "Line \($0) of the review." }.joined(separator: "\n")
        let requester = MeetingSummaryCountingRequester()
        let budgeter = LocalAITokenBudgeter(
            contextWindow: 1_000 + 1_024 + LocalAITokenBudgeter.safetyMarginTokens + 40,
            tokenCounter: MeetingSummaryDenseTokenCounter()
        )
        _ = try await MeetingSummaryGenerator(
            requester: requester,
            tokenBudgeter: budgeter
        ).generate(source: MeetingSummarySource(
            transcript: transcript,
            calendar: nil,
            languageContext: summaryLanguage
        ))
        let extractions = requester.extractionCount()
        try expect(
            extractions == MeetingSummaryTextChunker(maximumSourceBytes: 20).chunks(for: transcript).count
                && extractions == 24,
            "a ratio below 1 cuts 20-byte chunks (got \(extractions) extractions)"
        )
    }

    /// A context window with `room` tokens of source room after the empty
    /// extraction prompt, by `counter`.
    private static func extractionWindow(
        room: Int,
        counter: any LocalAITokenCounting
    ) async throws -> Int {
        let empty = try MeetingSummaryPromptFactory.singlePass(
            source: MeetingSummarySource(transcript: "", calendar: nil, languageContext: summaryLanguage),
            outputLanguage: MeetingSummaryPromptLanguage.name(for: "en")
        )
        let tokens = try await counter.tokenCount(
            forRenderedChatPrompt: "[System]\n\(empty.system)\n\n[User]\n\(empty.user)"
        )
        return tokens + 1_024 + LocalAITokenBudgeter.safetyMarginTokens + room
    }

    /// #716: one emoji paragraph in an English meeting counts far denser
    /// than the transcript's average, so its byte-cut chunk doesn't fit.
    /// That chunk is split again until each extraction prompt fits; the
    /// summary no longer fails with contextBudget.
    private static func testDenseChunkIsSplitAgainUntilItsPromptFits() async throws {
        let english = (1...30).map { "Line \($0) of the review." }.joined(separator: "\n")
        let dense = String(repeating: "\u{1F642}", count: 60)
        let transcript = english + "\n\n" + dense + "\n\n" + english
        let counter = MeetingSummaryEmojiDenseTokenCounter()
        let window = try await extractionWindow(room: 600, counter: counter)
        let requester = MeetingSummaryCountingRequester()
        _ = try await MeetingSummaryGenerator(
            requester: requester,
            tokenBudgeter: LocalAITokenBudgeter(contextWindow: window, tokenCounter: counter)
        ).generate(source: MeetingSummarySource(
            transcript: transcript,
            calendar: nil,
            languageContext: summaryLanguage
        ))
        let prompts = requester.extractionPrompts()
        for prompt in prompts {
            let tokens = try await counter.tokenCount(
                forRenderedChatPrompt: "[System]\n\(prompt.system)\n\n[User]\n\(prompt.user)"
            )
            try expect(
                tokens + 1_024 + LocalAITokenBudgeter.safetyMarginTokens < window,
                "every extraction prompt fits (\(tokens) tokens)"
            )
        }
        // The pieces cover the transcript in order; only whitespace between
        // them may be left out.
        let pieces = try prompts.map(extractionTranscript)
        var cursor = transcript.startIndex
        for piece in pieces {
            let found = try transcript.range(of: piece, range: cursor..<transcript.endIndex)
                .unwrap("piece in order")
            try expect(
                transcript[cursor..<found.lowerBound].allSatisfy(\.isWhitespace),
                "no text is skipped between pieces"
            )
            cursor = found.upperBound
        }
        try expect(
            transcript[cursor...].allSatisfy(\.isWhitespace),
            "no text is skipped at the end"
        )
        try expect(
            pieces.joined().filter { $0 == "\u{1F642}" }.count == 60,
            "every dense character is summarized once"
        )
        // The same transcript's byte cut, as before #716.
        let transcriptTokens = try await counter.tokenCount(forRenderedChatPrompt: transcript)
        let byteLimit = 600 * max(transcript.utf8.count, transcriptTokens) / transcriptTokens / 2
        let byteChunks = MeetingSummaryTextChunker(maximumSourceBytes: byteLimit).chunks(for: transcript)
        try expect(
            prompts.count > byteChunks.count,
            "the dense chunk is split again (\(prompts.count) vs \(byteChunks.count))"
        )
    }

    /// #716: a single character whose prompt can't fit can't be split
    /// further, so the summary fails as an over-budget prompt and sends no
    /// extraction request.
    private static func testUnsplittableDenseChunkFailsAsOverBudget() async throws {
        let counter = MeetingSummaryEmojiDenseTokenCounter(extraTokensPerEmoji: 10_000)
        let window = try await extractionWindow(room: 600, counter: counter)
        let requester = MeetingSummaryCountingRequester()
        var thrown: MeetingSummaryError?
        do {
            _ = try await MeetingSummaryGenerator(
                requester: requester,
                tokenBudgeter: LocalAITokenBudgeter(contextWindow: window, tokenCounter: counter)
            ).generate(source: MeetingSummarySource(
                transcript: "\u{1F642}",
                calendar: nil,
                languageContext: summaryLanguage
            ))
        } catch let error as MeetingSummaryError {
            thrown = error
        }
        try expect(thrown == .invalidResponse(.contextBudget), "an unsplittable chunk fails with contextBudget")
        try expect(requester.extractionCount() == 0, "no extraction is requested")
    }

    /// #716: re-splitting "🙂  " at half its bytes leaves a piece of two
    /// spaces. It is dropped, as cleanup's splitter drops one, instead of
    /// being sent as an empty transcript.
    private static func testWhitespaceOnlyResplitPieceIsDropped() async throws {
        // "🙂" counts 16 tokens and fits 17 tokens of room; "🙂  " counts 18.
        let counter = MeetingSummaryEmojiDenseTokenCounter()
        let window = try await extractionWindow(room: 17, counter: counter)
        let requester = MeetingSummaryCountingRequester()
        // The two partials can't be merged in 17 tokens and are joined; only
        // the extractions matter here.
        _ = try await MeetingSummaryGenerator(
            requester: requester,
            tokenBudgeter: LocalAITokenBudgeter(contextWindow: window, tokenCounter: counter)
        ).generate(source: MeetingSummarySource(
            transcript: "\u{1F642}  \u{1F642}",
            calendar: nil,
            languageContext: summaryLanguage
        ))
        let pieces = try requester.extractionPrompts().map(extractionTranscript)
        try expect(
            pieces == ["\u{1F642}", "\u{1F642}"],
            "only the two emoji are summarized (got \(pieces.map(\.unicodeScalars.count)))"
        )
    }

    /// The `data.transcript` an extraction prompt sends.
    private static func extractionTranscript(_ prompt: MeetingSummaryPrompt) throws -> String {
        let json = try prompt.user.range(of: "\n\n").unwrap("envelope").upperBound
        let object = try JSONSerialization.jsonObject(with: Data(prompt.user[json...].utf8))
        let data = (object as? [String: Any])?["data"] as? [String: Any]
        return try (data?["transcript"] as? String).unwrap("data.transcript")
    }

    /// #716: without a dense section, a counter that counts this ASCII
    /// transcript one token a byte, as the Mac's cloud byte counter does,
    /// gets exactly the chunks it got before the recheck.
    private static func testChunksWithoutADenseSectionStayTheByteCut() async throws {
        let transcript = (1...40).map { "Line \($0) of the review, \"quoted\"." }
            .joined(separator: "\n")
        let counter = MeetingSummaryEmojiDenseTokenCounter()
        let window = try await extractionWindow(room: 600, counter: counter)
        let requester = MeetingSummaryCountingRequester()
        _ = try await MeetingSummaryGenerator(
            requester: requester,
            tokenBudgeter: LocalAITokenBudgeter(contextWindow: window, tokenCounter: counter)
        ).generate(source: MeetingSummarySource(
            transcript: transcript,
            calendar: nil,
            languageContext: summaryLanguage
        ))
        // One byte a token, so the byte cut is half the source room.
        let expected = try MeetingSummaryTextChunker(maximumSourceBytes: 300)
            .chunks(for: transcript)
            .map {
                try MeetingSummaryPromptFactory.chunkExtraction(
                    chunk: $0,
                    calendar: nil,
                    outputLanguage: MeetingSummaryPromptLanguage.name(for: "en")
                )
            }
        try expect(expected.count > 1, "the transcript needs several chunks")
        try expect(
            requester.extractionPrompts() == expected,
            "the chunks are the byte cut's"
        )
    }

    private static func testRateLimitUsesConfiguredFallback() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeCloudService(fallbackModel: "fallback/model") { request in
            recorder.record(request)
            let model = try string(try requestBody(request)["model"])
            if model == "primary/model" {
                return rateLimitedResponse(request: request)
            }
            return try successResponse(request: request, content: validJSON)
        }

        let start = Date(timeIntervalSince1970: 1_000)
        let calendar = MeetingSummaryCalendarContext(
            title: "Quarterly Planning",
            start: start,
            end: start.addingTimeInterval(1_800),
            attendees: ["Adaeze Okafor", "linnea@example.com"]
        )
        let result = try await service.generate(
            source: MeetingSummarySource(
                transcript: summaryTranscript,
                calendar: calendar,
                languageContext: summaryLanguage
            )
        )
        let models = try recorder.requests().map {
            try string(try requestBody($0)["model"])
        }

        try expect(models == ["primary/model", "fallback/model"], "fallback request order")
        try expect(result.modelID == "fallback/model", "fallback result model")
        // #529: the fallback cloud model doesn't get the calendar either.
        try expectNoCalendar(in: recorder.requests(), calendar: calendar)
    }

    /// As cleanup does: a daily limit is saved however short it is, one a
    /// minute away isn't.
    private static func testDailyLimitUnderAnHourIsKeptAcrossARelaunch() async throws {
        for (headers, isKept) in [
            (["x-ratelimit-remaining-requests": "0", "x-ratelimit-reset-requests": "10m"], true),
            (["Retry-After": "600"], false)
        ] {
            // Its own path, so a cooldown left by another test can't block it.
            let baseURL = "https://api.example.com/openai/v1/\(UUID().uuidString)"
            let identity = LLMCooldownIdentity(baseURL: baseURL, model: "primary/model")
            defer { UserDefaults.standard.removeObject(forKey: identity.storageKey) }
            let service = MeetingSummaryService(
                backendExecutor: AIProcessingBackendExecutor(
                    choice: .cloud(modelID: "primary/model"), cloudBaseURL: baseURL, cloudAPIKey: "test-key"
                ),
                fallbackExecutor: nil,
                transport: { request in
                    (Data(), HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: headers)!)
                }
            )
            _ = try? await service.generate(
                source: MeetingSummarySource(transcript: summaryTranscript, calendar: nil, languageContext: summaryLanguage)
            )
            let relaunched = LLMCooldownManager()
            let afterRelaunch = await relaunched.isInCooldown(identity)
            let now = await LLMCooldownManager.shared.isInCooldown(identity)
            try expect(now, "the model rests now")
            try expect(afterRelaunch == isKept, "kept: \(isKept)")
        }
    }

    private static func testRateLimitRetainsAllowlistedProviderCode() async throws {
        for testCase in [
            (providerCode: "rate_limit_exceeded", expectedCode: "rate_limit_exceeded"),
            (providerCode: "sk-secret-api-key", expectedCode: Optional<String>.none)
        ] {
            let service = makeCloudService { request in
                try providerErrorResponse(
                    request: request,
                    statusCode: 429,
                    code: testCase.providerCode
                )
            }

            do {
                _ = try await service.generate(
                    source: MeetingSummarySource(
                        transcript: summaryTranscript,
                        calendar: nil,
                        languageContext: summaryLanguage
                    )
                )
                throw MeetingSummaryServiceTestFailure("Expected rate limit")
            } catch let failure as MeetingSummaryServiceTestFailure {
                throw failure
            } catch let error as MeetingSummaryError {
                let issue = error.userIssue(
                    providerHost: "api.example.com",
                    modelID: "primary/model",
                    localBackend: nil
                )
                let attempt = MeetingSummaryAttempt(
                    occurredAt: Date(timeIntervalSince1970: 2_000),
                    outcome: .failed,
                    backendKind: .cloud,
                    modelID: "primary/model",
                    providerHost: "api.example.com",
                    language: nil,
                    issue: issue
                )
                let encoded = String(
                    data: try JSONEncoder().encode(attempt),
                    encoding: .utf8
                )!

                try expect(
                    issue.context.providerCode == testCase.expectedCode,
                    "429 preserves only an allowlisted provider code"
                )
                try expect(
                    issue.presentation().detailsRows.contains {
                        $0.label == "Provider code" && $0.value == testCase.expectedCode
                    } == (testCase.expectedCode != nil),
                    "429 Details preserve only an allowlisted provider code"
                )
                if let expectedCode = testCase.expectedCode {
                    try expect(
                        encoded.contains(expectedCode),
                        "429 attempt persists its allowlisted provider code"
                    )
                } else {
                    try expect(
                        !encoded.contains(testCase.providerCode),
                        "429 attempt excludes its unsafe provider code"
                    )
                }
            }
        }
    }

    private static func testFallbackTerminalFailureReportsPrimaryModel() async throws {
        let service = makeCloudService(fallbackModel: "fallback/model") { request in
            let model = try string(try requestBody(request)["model"])
            if model == "primary/model" {
                return rateLimitedResponse(request: request)
            }
            return try providerErrorResponse(
                request: request,
                statusCode: 503,
                code: "service_unavailable"
            )
        }

        do {
            _ = try await service.generate(
                source: MeetingSummarySource(
                    transcript: summaryTranscript,
                    calendar: nil,
                    languageContext: summaryLanguage
                )
            )
            throw MeetingSummaryServiceTestFailure("Expected fallback failure")
        } catch let failure as MeetingSummaryServiceTestFailure {
            throw failure
        } catch let error as MeetingSummaryError {
            let issue = error.userIssue(
                providerHost: "api.example.com",
                modelID: "primary/model",
                localBackend: nil
            )
            // When the fallback fails too, the primary's error is reported.
            try expect(
                issue.context.modelID == "primary/model",
                "terminal fallback failure reports the primary model's error"
            )
        }
    }

    private static func testTraditionalChineseSameAsSpokenUsesTraditionalPromptAndValidator() async throws {
        let sourceQuote = "團隊決定下週二發布產品，並在今天完成說明文件。"
        for engineLanguageCode in ["zh-Hant", "zh-HK"] {
            let spoken = SpokenLanguageResolver.resolve(
                requestedLanguageCode: "auto",
                engineLanguageCode: engineLanguageCode,
                transcript: sourceQuote
            )
            let source = MeetingSummarySource(
                transcript: sourceQuote,
                calendar: nil,
                languageContext: MeetingSummaryLanguageContext(
                    requestedOutputLanguage: "",
                    appliedLanguageCode: spoken.languageCode ?? "",
                    resolutionSource: spoken.source
                )
            )
            let traditionalJSON = #"{"overview":{"text":"團隊決定下週二發布產品。","sourceQuotes":["團隊決定下週二發布產品，並在今天完成說明文件。"]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
            let recorder = MeetingSummaryRequestRecorder()
            let service = makeCloudService { request in
                recorder.record(request)
                return try successResponse(request: request, content: traditionalJSON)
            }

            _ = try await service.generate(source: source)
            let messages = try array(try requestBody(try recorder.requests().only())["messages"])
            let system = try string(try dictionary(messages[0])["content"])
            try expect(
                spoken == SpokenLanguageResolution(
                    languageCode: "zh-Hant",
                    source: .engineDetected
                ),
                "Traditional Chinese engine result is preserved for \(engineLanguageCode)"
            )
            try expect(
                system.contains("Write generated summary prose in Traditional Chinese."),
                "Traditional Chinese Same-as-spoken uses a script-specific prompt"
            )
        }
    }

    private static func testLongTranscriptExtractsEveryChunkThenMerges() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeCloudService(
            chunker: MeetingSummaryTextChunker(maxCharacters: 35)
        ) { request in
            recorder.record(request)
            let user = try userMessage(request)
            if user.contains("validatedPartials") {
                return try successResponse(request: request, content: mergedJSON)
            }
            let content = user.contains("First paragraph")
                ? partialJSON
                : partialSecondJSON
            return try successResponse(request: request, content: content)
        }
        let transcript = [
            "First paragraph has a decision.",
            "Second paragraph has an action."
        ].joined(separator: "\n\n")

        _ = try await service.generate(
            source: MeetingSummarySource(
                transcript: transcript,
                calendar: nil,
                languageContext: summaryLanguage
            )
        )
        let requests = recorder.requests()

        try expect(requests.count == 3, "two extraction requests and one merge")
        let extractionPrompts = try requests.prefix(2).map(userMessage)
        try expect(extractionPrompts[0].contains("First paragraph"), "first chunk included")
        try expect(extractionPrompts[1].contains("Second paragraph"), "second chunk included")
        try expect(try userMessage(requests[2]).contains("validatedPartials"), "merge prompt")
    }

    private static func testHierarchyUsesBoundedIntermediateMergesAndCompletionCeiling() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let tokenCounter = MeetingSummaryRecordingTokenCounter()
        let budgeter = LocalAITokenBudgeter(
            contextWindow: 5_200,
            tokenCounter: tokenCounter
        )
        let service = makeCloudService(
            chunker: MeetingSummaryTextChunker(maximumSourceBytes: 24),
            tokenBudgeter: budgeter
        ) { request in
            recorder.record(request)
            return try successResponse(request: request, content: largeEvidenceJSON)
        }

        _ = try await service.generate(
            source: MeetingSummarySource(
                transcript: String(repeating: "Evidence line. ", count: 10),
                calendar: nil,
                languageContext: summaryLanguage
            )
        )

        let requests = recorder.requests()
        let mergeCount = try requests
            .map(userMessage)
            .filter { $0.contains("validatedPartials") }
            .count
        try expect(mergeCount >= 2, "long summaries use at least two bounded intermediate merge requests")
        for request in requests {
            let body = try requestBody(request)
            try expect(
                body["max_completion_tokens"] as? Int == 1_024,
                "every Summary request reserves the 1,024-token completion ceiling"
            )
        }
        for request in requests {
            let messages = try array(try requestBody(request)["messages"])
            let system = try string(try dictionary(messages[0])["content"])
            let user = try string(try dictionary(messages[1])["content"])
            let rendered = "[System]\n\(system)\n\n[User]\n\(user)"
            try expect(
                rendered.utf8.count + 1_024 + 512 <= 5_200,
                "every generated Summary request stays inside the injected context budget"
            )
        }
    }

    private static func testHierarchyCarriesSingletonTailIntoNextMergeRound() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeCloudService(
            chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16),
            tokenBudgeter: LocalAITokenBudgeter(
                contextWindow: 2_000,
                tokenCounter: SingletonTailTokenCounter()
            )
        ) { request in
            recorder.record(request)
            return try successResponse(request: request, content: largeEvidenceJSON)
        }

        _ = try await service.generate(
            source: MeetingSummarySource(
                transcript: "Evidence line.\n\nEvidence line.\n\nEvidence line.",
                calendar: nil,
                languageContext: summaryLanguage
            )
        )

        let mergeRequests = try recorder.requests().filter {
            try userMessage($0).contains("validatedPartials")
        }
        try expect(
            recorder.requests().count == 5,
            "three extractions, one intermediate merge, and one final merge"
        )
        try expect(mergeRequests.count == 2, "singleton tails do not create merge requests")
    }

    private static func testUnresolvedCitationReturnsUnverifiedSummaryWithoutExtraModelCall() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeCloudService { request in
            recorder.record(request)
            return try successResponse(
                request: request,
                content: #"{"overview":{"text":"Release review","sourceQuotes":["Invented citation."]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
            )
        }

        let result = try await service.generate(
            source: MeetingSummarySource(
                transcript: summaryTranscript,
                calendar: nil,
                languageContext: summaryLanguage
            )
        )

        try expect(
            result.evidenceVerification == .unverified,
            "unresolved citation saves an unverified summary instead of a hard failure"
        )
        try expect(
            recorder.requests().count == 1,
            "unresolved citation does not cause an extra model call"
        )
    }

    private static func testMissingCitationReturnsUnverifiedSummary() async throws {
        let service = makeCloudService { request in
            try successResponse(
                request: request,
                content: #"{"overview":{"text":"Release review","sourceQuotes":[]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
            )
        }

        let result = try await service.generate(
            source: MeetingSummarySource(
                transcript: summaryTranscript,
                calendar: nil,
                languageContext: summaryLanguage
            )
        )

        try expect(
            result.evidenceVerification == .unverified,
            "missing citations are saved as unverified evidence instead of a schema failure"
        )
    }

    private static func testNullPointCitationReturnsUnverifiedSummary() async throws {
        let service = makeCloudService { request in
            try successResponse(
                request: request,
                content: #"{"overview":{"text":"Release review","sourceQuotes":["Release review."]},"keyPoints":[{"text":"Launch remains on schedule.","sourceQuote":null}],"decisions":[],"actionItems":[],"openQuestions":[]}"#
            )
        }

        let result = try await service.generate(
            source: MeetingSummarySource(
                transcript: summaryTranscript,
                calendar: nil,
                languageContext: summaryLanguage
            )
        )

        try expect(
            result.evidenceVerification == .unverified,
            "missing point citations are saved as unverified evidence instead of a schema failure"
        )
    }

    private static func testNullOverviewCitationReturnsUnverifiedSummary() async throws {
        let service = makeCloudService { request in
            try successResponse(
                request: request,
                content: #"{"overview":{"text":"Release review","sourceQuotes":[null]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
            )
        }

        let result = try await service.generate(
            source: MeetingSummarySource(
                transcript: summaryTranscript,
                calendar: nil,
                languageContext: summaryLanguage
            )
        )

        try expect(
            result.evidenceVerification == .unverified,
            "missing overview citations are saved as unverified evidence instead of a schema failure"
        )
    }

    private static func testChunkFailureDoesNotReturnPartialSummary() async throws {
        let requestCount = MeetingSummaryRequestRecorder()
        let service = makeCloudService(
            chunker: MeetingSummaryTextChunker(maxCharacters: 35)
        ) { request in
            requestCount.record(request)
            if requestCount.requests().count == 2 {
                return try successResponse(request: request, content: #"{"overview":""}"#)
            }
            return try successResponse(request: request, content: partialJSON)
        }
        let transcript = [
            "First paragraph has a decision.",
            "Second paragraph has an action."
        ].joined(separator: "\n\n")

        do {
            _ = try await service.generate(
                source: MeetingSummarySource(
                transcript: transcript,
                calendar: nil,
                languageContext: summaryLanguage
            )
            )
            throw MeetingSummaryServiceTestFailure("Expected chunk failure")
        } catch let failure as MeetingSummaryServiceTestFailure {
            throw failure
        } catch {
            try expect(requestCount.requests().count == 2, "merge not attempted after chunk failure")
        }
    }

    /// A response cut off at the token limit is not reported as a bad
    /// format (#609).
    private static func testTruncatedResponseReportsOutputTruncated() async throws {
        // Cut off mid-JSON, or with no content when reasoning used it all.
        let messages: [Any] = [
            ["content": String(validJSON.prefix(40))],
            ["content": NSNull()]
        ]
        for message in messages {
            let service = makeCloudService { request in
                let data = try JSONSerialization.data(withJSONObject: [
                    "choices": [["message": message, "finish_reason": "length"]]
                ])
                return (
                    data,
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            }

            do {
                _ = try await service.generate(source: fallbackSource())
                throw MeetingSummaryServiceTestFailure("Expected truncated response failure")
            } catch let failure as MeetingSummaryServiceTestFailure {
                throw failure
            } catch MeetingSummaryError.invalidResponse(let subtype, _) {
                try expect(subtype == .outputTruncated, "a length-limited response reports outputTruncated")
            }
        }
    }

    /// A local model's prompt is counted by its own tokenizer, and the
    /// response gets all the context the prompt leaves (#609).
    private static func testLocalSummaryCountsTokensWithLocalServer() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = MeetingSummaryService(
            backendExecutor: makeLocalExecutor(),
            fallbackExecutor: nil,
            transport: { request in
                recorder.record(request)
                if request.url?.path == "/tokenize" {
                    // Four bytes to a token, as for a Korean transcript.
                    let body = try requestBody(request)
                    let content = try string(body["content"])
                    let tokens = Array(repeating: 1, count: content.utf8.count / 4)
                    return (
                        try JSONSerialization.data(withJSONObject: ["tokens": tokens]),
                        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    )
                }
                return try successResponse(request: request, content: validJSON)
            }
        )

        _ = try await service.generate(source: fallbackSource())

        let tokenize = recorder.allRequests().filter { $0.url?.path == "/tokenize" }
        try expect(!tokenize.isEmpty, "the local server counts the prompt's tokens")
        try expect(
            tokenize.allSatisfy { $0.url?.host == "127.0.0.1" },
            "token counting stays on this Mac"
        )
        let request = try recorder.requests().only()
        let body = try requestBody(request)
        let messages = try array(body["messages"])
        let system = try string(try dictionary(messages[0])["content"])
        let user = try string(try dictionary(messages[1])["content"])
        let promptTokens = "[System]\n\(system)\n\n[User]\n\(user)".utf8.count / 4
        try expect(
            body["max_completion_tokens"] as? Int == min(16_384 - promptTokens - 512, 6_144),
            "the response may use the context the prompt leaves, up to 6,144 tokens"
        )
    }

    /// A local merge batch leaves the full 6,144-token response room, so a
    /// long meeting's merge isn't cut off (#610).
    private static func testLocalMergeLeavesTheFullResponseRoom() async throws {
        // Three partials fit beside a 4,096-token response but not a
        // 6,144-token one.
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeLocalMergeService(tokensPerPartial: 3_000, chunks: 3, recorder: recorder)

        _ = try await service.generate(source: localMergeSource(chunks: 3))

        let merges = try recorder.requests().filter {
            try userMessage($0).contains("validatedPartials")
        }
        try expect(merges.count == 2, "three partials merge in two steps")
        for merge in merges {
            try expect(partialCount(in: try userMessage(merge)) <= 2, "a merge batch leaves the full response room")
            try expect(
                try requestBody(merge)["max_completion_tokens"] as? Int == 6_144,
                "a local merge may write up to 6,144 tokens"
            )
        }
    }

    /// Two partials too large to merge beside the full room still merge
    /// beside the extraction room, as before #610.
    private static func testLocalMergeFallsBackToTheExtractionRoom() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeLocalMergeService(tokensPerPartial: 5_000, chunks: 2, recorder: recorder)

        _ = try await service.generate(source: localMergeSource(chunks: 2))

        let merge = try recorder.requests().filter {
            try userMessage($0).contains("validatedPartials")
        }.only()
        try expect(partialCount(in: try userMessage(merge)) == 2, "both partials merge at once")
        try expect(
            try requestBody(merge)["max_completion_tokens"] as? Int == 16_384 - 11_000 - 512,
            "the merge uses the context the prompt leaves"
        )
    }

    // MARK: A merge that repeats itself or can't be read (#1050)

    private static func partial(_ number: Int) -> String {
        #"{"overview":{"text":"Part \#(number) overview.","sourceQuotes":["Evidence line."]},"keyPoints":[{"text":"Shared point","sourceQuote":"Evidence line."},{"text":"Point \#(number)","sourceQuote":"Evidence line."}],"decisions":[],"actionItems":[{"task":"Send the draft","owner":null,"dueDate":null,"sourceQuote":"Evidence line."}],"openQuestions":[]}"#
    }

    /// Three chunks whose partial summaries differ; `merge` answers the merge
    /// requests.
    private static func numberedPartialsRequester(
        merge: @escaping @Sendable () throws -> String
    ) -> MeetingSummaryScriptedRequester {
        MeetingSummaryScriptedRequester(
            extraction: { partial($0) },
            merge: merge
        )
    }

    private static func generateThreeChunks(
        _ requester: any MeetingSummaryDraftRequesting,
        budgeter: LocalAITokenBudgeter = LocalAITokenBudgeter(
            contextWindow: 16_384,
            tokenCounter: MeetingSummaryRatioTokenCounter()
        )
    ) async throws -> MeetingSummaryGenerationResult {
        try await MeetingSummaryGenerator(
            requester: requester,
            tokenBudgeter: budgeter,
            chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16)
        ).generate(source: localMergeSource(chunks: 3))
    }

    private static func testLocalSchemaLimitsEachListButNotTheQuotes() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeLocalMergeService(tokensPerPartial: 10, chunks: 1, recorder: recorder)
        _ = try await service.generate(source: localMergeSource(chunks: 1))
        let body = try requestBody(try recorder.requests().only())
        let format = try dictionary(try dictionary(body["response_format"])["json_schema"])
        let properties = try dictionary(try dictionary(format["schema"])["properties"])
        for list in ["keyPoints", "decisions", "actionItems", "openQuestions"] {
            try expect(
                try dictionary(properties[list])["maxItems"] as? Int == 30,
                "\(list) stops at 30 items"
            )
        }
        let overview = try dictionary(try dictionary(properties["overview"])["properties"])
        try expect(
            try dictionary(overview["sourceQuotes"])["maxItems"] == nil,
            "the overview's quotes have no limit"
        )
    }

    private static func testMergeDropsRepeatedItems() async throws {
        let point = #"{"text":"Venue is booked","sourceQuote":"Evidence line."}"#
        let padded = #"{"text":" Venue is booked ","sourceQuote":"Evidence line."}"#
        let other = #"{"text":"Budget is open","sourceQuote":"Evidence line."}"#
        let settled = #"{"text":"Open at nine","sourceQuote":"Evidence line."}"#
        let question = #"{"text":"Who opens the door?","sourceQuote":"Evidence line."}"#
        // An owner stays only when its quote names it, so these are its words.
        let first = #"{"task":"Call","owner":"Evidence","dueDate":null,"sourceQuote":"Evidence line."}"#
        let second = #"{"task":"Call","owner":"line","dueDate":null,"sourceQuote":"Evidence line."}"#
        let merged = #"{"overview":{"text":"Merged review","sourceQuotes":["Evidence line."]},"keyPoints":[\#(point),\#(other),\#(padded)],"decisions":[\#(settled),\#(settled)],"actionItems":[\#(first),\#(second),\#(first)],"openQuestions":[\#(question),\#(question)]}"#
        let draft = try await generateThreeChunks(
            numberedPartialsRequester { merged }
        ).draft
        try expect(
            draft.keyPoints.map(\.text) == ["Venue is booked", "Budget is open"],
            "a repeated point is kept once, in its first place"
        )
        try expect(draft.decisions.count == 1, "a repeated decision is kept once")
        try expect(draft.openQuestions.count == 1, "a repeated question is kept once")
        try expect(
            draft.actionItems.map(\.owner) == ["Evidence", "line"],
            "the same task for another person is another item"
        )
    }

    /// #1052: a small model writes one sentence in several lists.
    private static func testSameSentenceShowsInOneList() async throws {
        func point(_ text: String) -> String {
            #"{"text":"\#(text)","sourceQuote":"Evidence line."}"#
        }
        let task = #"{"task":"Send the poster","owner":null,"dueDate":null,"sourceQuote":"Evidence line."}"#
        let merged = #"{"overview":{"text":"Merged review","sourceQuotes":["Evidence line."]},"keyPoints":[\#(point("Send the poster")),\#(point("Open at nine")),\#(point("Who pays?")),\#(point("Send the poster early"))],"decisions":[\#(point("Open at nine")),\#(point("Send the poster"))],"actionItems":[\#(task)],"openQuestions":[\#(point("Who pays?")),\#(point("Open at nine"))]}"#
        let draft = try await generateThreeChunks(
            numberedPartialsRequester { merged }
        ).draft
        try expect(draft.actionItems.map(\.task) == ["Send the poster"], "an action item stays")
        try expect(draft.decisions.map(\.text) == ["Open at nine"], "a decision that is also an action item shows once")
        try expect(draft.openQuestions.map(\.text) == ["Who pays?"], "a question that is also a decision shows once")
        try expect(
            draft.keyPoints.map(\.text) == ["Send the poster early"],
            "a key point stays only when no other list has the same words"
        )
    }

    /// #1052: also for a meeting of one chunk, which has no merge, and for
    /// partial summaries joined because the merge was cut off.
    private static func testSameSentenceShowsInOneListWithoutAMerge() async throws {
        func reply(keyPoints: String, decisions: String) -> String {
            #"{"overview":{"text":"Review","sourceQuotes":["Evidence line."]},"keyPoints":[\#(keyPoints)],"decisions":[\#(decisions)],"actionItems":[],"openQuestions":[]}"#
        }
        let single = try await MeetingSummaryGenerator(
            requester: MeetingSummaryScriptedRequester(
                extraction: { _ in reply(keyPoints: points(["Open at nine", "Rain is likely"]), decisions: points(["Open at nine"])) },
                merge: { throw MeetingSummaryServiceTestFailure("one chunk isn't merged") }
            ),
            tokenBudgeter: LocalAITokenBudgeter(
                contextWindow: 16_384,
                tokenCounter: MeetingSummaryRatioTokenCounter()
            ),
            chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16)
        ).generate(source: localMergeSource(chunks: 1)).draft
        try expect(single.decisions.map(\.text) == ["Open at nine"], "one chunk keeps the decision")
        try expect(single.keyPoints.map(\.text) == ["Rain is likely"], "one chunk drops the same key point")

        let joined = try await generateThreeChunks(
            MeetingSummaryScriptedRequester(
                extraction: { number in
                    number == 3
                        ? reply(keyPoints: "", decisions: points(["Open at nine"]))
                        : reply(keyPoints: points(["Open at nine", "Point \(number)"]), decisions: "")
                },
                merge: { throw MeetingSummaryError.invalidResponse(.outputTruncated) }
            )
        ).draft
        try expect(joined.decisions.map(\.text) == ["Open at nine"], "joined partials keep the decision")
        try expect(
            joined.keyPoints.map(\.text) == ["Point 1", "Point 2"],
            "a key point from another partial with the decision's words is dropped"
        )
    }

    /// An item without a quote takes the dropped item's, and only the quote.
    private static func testKeptItemTakesTheDroppedItemsQuote() async throws {
        let quoted = #"{"text":"Send the poster","sourceQuote":"Evidence line."}"#
        let ownQuote = #"{"text":"Open at nine","sourceQuote":"Evidence"}"#
        let otherQuote = #"{"text":"Open at nine","sourceQuote":"Evidence line."}"#
        let task = #"{"task":"Send the poster","owner":null,"dueDate":null,"sourceQuote":null}"#
        let merged = #"{"overview":{"text":"Merged review","sourceQuotes":["Evidence line."]},"keyPoints":[\#(quoted),\#(otherQuote)],"decisions":[\#(ownQuote)],"actionItems":[\#(task)],"openQuestions":[]}"#
        let draft = try await generateThreeChunks(
            numberedPartialsRequester { merged }
        ).draft
        let action = try draft.actionItems.only()
        try expect(action.sourceQuote == "Evidence line.", "the dropped key point's quote is kept")
        try expect(action.owner == nil && action.dueDate == nil, "an owner or due date is never added")
        try expect(try draft.decisions.only().sourceQuote == "Evidence", "an item's own quote stays")
        try expect(draft.keyPoints.isEmpty, "the repeated key points are dropped")
    }

    /// #1052: the prompt says what belongs in each list, and a saved summary
    /// says which prompt made it.
    private static func testPromptSaysWhatBelongsInEachList() async throws {
        let system = try MeetingSummaryPromptFactory.singlePass(
            source: localMergeSource(chunks: 1),
            outputLanguage: nil
        ).system
        for rule in [
            "rephrased for someone who was not there",
            "A proposal, opinion, or request is not a decision.",
            "Put each matter in the one list that fits best.",
            "When nobody agreed or was asked to do anything, actionItems is []",
            "Never leave a text or task empty",
            "Write the overview in at most four full sentences",
            "end every such line with a noun",
            #""task": "the thing to do next""#
        ] {
            try expect(system.contains(rule), "the prompt says: \(rule)")
        }
        let result = try await generateThreeChunks(numberedPartialsRequester { partial(1) })
        try expect(result.promptVersion == 4, "a new prompt has its own version")
    }

    /// #1055: every written field loses the space before a Korean unit, and
    /// a quote is the transcript's own words.
    private static func testSummaryJoinsKoreanUnits() async throws {
        struct Requester: MeetingSummaryDraftRequesting {
            var backendKind: MeetingSummaryBackendKind { .local }
            func requestDraft(_ request: MeetingSummaryDraftRequest) async throws -> MeetingSummaryDraftReply {
                let quote = "전시는 11 월 26 일에 3 조가 열어요"
                func point(_ text: String) -> MeetingSummaryPoint {
                    MeetingSummaryPoint(id: UUID(), text: text, sourceQuote: quote)
                }
                return MeetingSummaryDraftReply(
                    draft: MeetingSummaryDraftContentV2(
                        overview: MeetingSummaryEvidenceText(text: "11 월 전시 준비를 이야기했어요.", sourceQuotes: [quote]),
                        // Alike but for the space, so shown once.
                        keyPoints: [point("포스터는 3 장이에요"), point("포스터는 3장이에요")],
                        decisions: [point("11 월 26 일에 열기")],
                        actionItems: [MeetingSummaryActionItem(
                            id: UUID(), task: "의자 25 개 빌리기", owner: "3 조", dueDate: "11 월 26 일",
                            sourceQuote: quote, isCompleted: false
                        )],
                        openQuestions: [point("2 회의실을 쓸 수 있나요"), point("오류 14 시 재시도하나요"), point("시즌 2 회 준비는 되나요")]
                    ),
                    modelID: "local",
                    backendKind: .local
                )
            }
        }
        let draft = try await MeetingSummaryGenerator(
            requester: Requester(),
            tokenBudgeter: LocalAITokenBudgeter(contextWindow: 131_072, tokenCounter: MeetingSummaryRatioTokenCounter())
        ).generate(source: MeetingSummarySource(
            transcript: "전시는 11월 26일에 3조가 열어요. 포스터는 3장이고 의자는 25개예요. 오류 14 시 재시도해요.",
            calendar: MeetingSummaryCalendarContext(
                title: "시즌 2 회 준비", start: Date(timeIntervalSince1970: 0),
                end: Date(timeIntervalSince1970: 3_600), attendees: []
            ),
            languageContext: MeetingSummaryLanguageContext(
                requestedOutputLanguage: "", appliedLanguageCode: "ko", resolutionSource: .configured
            )
        )).draft
        let quote = "전시는 11월 26일에 3조가 열어요."
        try expect(draft.overview.text == "11월 전시 준비를 이야기했어요.", "overview")
        try expect(draft.overview.sourceQuotes == [quote], "overview quote")
        try expect(draft.keyPoints.map(\.text) == ["포스터는 3장이에요"], "the same item once")
        try expect(draft.decisions.map(\.text) == ["11월 26일에 열기"], "decision")
        try expect(draft.actionItems.map(\.task) == ["의자 25개 빌리기"], "task")
        try expect(draft.actionItems.map(\.dueDate) == ["11월 26일"], "due date")
        try expect(draft.openQuestions.map(\.text) == ["2 회의실을 쓸 수 있나요", "오류 14 시 재시도하나요", "시즌 2 회 준비는 되나요"],
            "a room number and the spaces of the transcript and the event stay")
        try expect(draft.actionItems.map(\.owner) == ["3조"], "owner")
        try expect(draft.decisions.map(\.sourceQuote) == [quote], "the quote is the transcript's")
    }

    /// #1056: a small model can write a right overview and then every item
    /// in another language. It is asked once more, with the language last.
    private static func testWrongLanguageIsAskedOnceMore() async throws {
        let reminder = "Write the overview and every item in English."
        let good = summary(keyPoints: ["The team agreed to open at nine."])
        let foreign = summary(keyPoints: ["전시는 아홉 시에 엽니다.", "포스터는 금요일까지 인쇄소에 보냅니다.", "주차 자리는 아직 정하지 못했습니다."])
        func run(
            chunks: Int,
            extraction: @escaping @Sendable (Int) throws -> String,
            merge: @escaping @Sendable () throws -> String = { throw MeetingSummaryServiceTestFailure("no merge") }
        ) async -> (result: Result<MeetingSummaryGenerationResult, any Error>, requester: MeetingSummaryScriptedRequester) {
            let requester = MeetingSummaryScriptedRequester(extraction: extraction, merge: merge)
            do {
                return (.success(try await MeetingSummaryGenerator(
                    requester: requester,
                    tokenBudgeter: LocalAITokenBudgeter(
                        contextWindow: 16_384,
                        tokenCounter: MeetingSummaryRatioTokenCounter()
                    ),
                    chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16)
                ).generate(source: localMergeSource(chunks: chunks))), requester)
            } catch {
                return (.failure(error), requester)
            }
        }

        let fine = await run(chunks: 1) { _ in good }
        _ = try fine.result.get()
        try expect(fine.requester.extractionCount() == 1, "a reply in the right language is asked for once")
        try expect(!fine.requester.userPrompts().contains { $0.contains(reminder) }, "the first request has no reminder")

        let second = await run(chunks: 1) { $0 == 1 ? foreign : good }
        try expect(
            try second.result.get().draft.keyPoints.map(\.text) == ["The team agreed to open at nine."],
            "the second reply is the summary"
        )
        let prompts = second.requester.userPrompts()
        try expect(prompts.count == 2, "one more request")
        try expect(
            prompts[1].hasPrefix(prompts[0]) && prompts[1].contains(reminder),
            "the same request with the language named last"
        )

        // Asked once more at most; then the first refusal is the error, so a
        // chosen fallback model is tried as before.
        let secondReplies: [@Sendable () throws -> String] = [
            { foreign },
            { throw MeetingSummaryError.rateLimited(model: "local", retryAfter: 5) },
            { throw MeetingSummaryError.invalidResponse(.outputTruncated) }
        ]
        for reply in secondReplies {
            let failed = await run(chunks: 1) { $0 == 1 ? foreign : try reply() }
            guard case .failure(MeetingSummaryError.outputRejected(.languageMismatch, _)) = failed.result else {
                throw MeetingSummaryServiceTestFailure("the language refusal is reported, not \(failed.result)")
            }
            try expect(failed.requester.extractionCount() == 2, "never a third request")
        }

        let cancelled = await run(chunks: 1) { number in
            guard number > 1 else { return foreign }
            throw CancellationError()
        }
        guard case .failure(is CancellationError) = cancelled.result else {
            throw MeetingSummaryServiceTestFailure("a cancellation still ends the summary")
        }

        // A merge is asked once more too, and then the partials, which are
        // in the right language, are joined.
        let partials: @Sendable (Int) -> String = { summary(keyPoints: ["The team reviewed part \($0)."]) }
        let merges = MeetingSummaryReplyQueue([foreign, good])
        let merged = await run(chunks: 3, extraction: partials, merge: { merges.next() })
        try expect(
            try merged.result.get().draft.keyPoints.map(\.text) == ["The team agreed to open at nine."],
            "the second merge is the summary"
        )
        try expect(merged.requester.mergeCount() == 2, "one more merge request")
        let joined = await run(chunks: 3, extraction: partials, merge: { foreign })
        try expect(
            try joined.result.get().draft.keyPoints.count == 3,
            "a merge that stays in the wrong language joins the partials"
        )
        try expect(joined.requester.mergeCount() == 4, "twice for the merge, twice for the overviews alone")
    }

    private static func points(_ texts: [String]) -> String {
        texts.map { #"{"text":"\#($0)","sourceQuote":"Evidence line."}"# }.joined(separator: ",")
    }

    private static func summary(keyPoints: [String]) -> String {
        #"{"overview":{"text":"Merged review","sourceQuotes":["Evidence line."]},"keyPoints":[\#(points(keyPoints))],"decisions":[],"actionItems":[],"openQuestions":[]}"#
    }

    private static let venue = "The venue is booked for the whole team."
    private static let budget = "The budget is still open for review."

    /// A list that repeats itself, or that the 30-item limit stopped, has left
    /// real items out, so the partials are joined.
    private static func testMergeThatRepeatsItselfJoinsThePartialSummaries() async throws {
        let joined = ["Shared point", "Point 1", "Point 2", "Point 3"]
        let distinct = (1...40).map { "The team reviewed topic \($0)." }
        let cases: [(name: String, listed: [String], kept: [String])] = [
            ("two repeats", [venue, budget, venue, budget], [venue, budget]),
            ("three repeats", [venue, budget, venue, budget, venue], joined),
            ("a loop up to the limit", Array(repeating: venue, count: 30), joined),
            ("a list stopped at the limit", Array(distinct.prefix(30)), joined),
            ("a full list below the limit", Array(distinct.prefix(29)), Array(distinct.prefix(29))),
            ("a longer list from a model without the limit", distinct, distinct)
        ]
        for test in cases {
            let draft = try await generateThreeChunks(
                numberedPartialsRequester { summary(keyPoints: test.listed) }
            ).draft
            try expect(draft.keyPoints.map(\.text) == test.kept, "\(test.name)")
        }
    }

    /// A chunk that repeats itself is split once; its pieces aren't split
    /// again, and its own summary stays when a piece can't be read.
    private static func testChunkThatRepeatsItselfIsSplitOnce() async throws {
        func run(
            transcript: String,
            _ extraction: @escaping @Sendable (Int) throws -> String
        ) async throws -> (points: [String], extractions: Int, merges: Int, isIncomplete: Bool) {
            let requester = MeetingSummaryScriptedRequester(extraction: extraction) {
                throw MeetingSummaryError.invalidResponse(.outputTruncated)
            }
            let result = try await MeetingSummaryGenerator(
                requester: requester,
                tokenBudgeter: LocalAITokenBudgeter(
                    contextWindow: 16_384,
                    tokenCounter: MeetingSummaryRatioTokenCounter()
                ),
                minimumSplitBytes: 1
            ).generate(source: MeetingSummarySource(
                transcript: transcript,
                calendar: nil,
                languageContext: summaryLanguage
            ))
            return (
                result.draft.keyPoints.map(\.text), requester.extractionCount(), requester.mergeCount(), result.isIncomplete
            )
        }
        let two = "Evidence line.\n\nEvidence line."
        let loop = summary(keyPoints: [venue, venue, venue, venue])

        let split = try await run(transcript: two) { number in
            number == 1 ? loop : summary(keyPoints: ["The team reviewed piece \(number).", "The team reviewed piece \(number)."])
        }
        try expect(split.points == ["The team reviewed piece 2.", "The team reviewed piece 3."], "the pieces replace the looping chunk")
        try expect(split.extractions == 3 && split.merges == 1, "one split, then a merge")
        try expect(!split.isIncomplete, "the pieces cover the whole chunk")

        // Both pieces repeat the venue: the chunk's budget item stays, and
        // the pieces' own items join it.
        let chunkLoop = summary(keyPoints: [venue, budget, venue, venue, venue])
        let loopingPieces = try await run(transcript: two) { number in
            number == 1
                ? chunkLoop
                : summary(keyPoints: [venue, venue, venue, venue, "The team reviewed piece \(number)."])
        }
        try expect(
            loopingPieces.points == [
                venue, budget, "The team reviewed piece 2.", "The team reviewed piece 3."
            ],
            "a looping piece leaves none of the chunk's items out"
        )
        try expect(loopingPieces.extractions == 3, "a piece isn't split again")
        try expect(loopingPieces.merges == 0, "the chunk stays one partial")

        // The chunk's summary is usable, so a piece's failure doesn't matter.
        let failures: [any Error] = [
            MeetingSummaryError.invalidResponse(.jsonSchema),
            MeetingSummaryError.rateLimited(model: "local", retryAfter: 5),
            MeetingSummaryError.requestTimedOut(420),
            MeetingSummaryError.emptyOutput(),
            MeetingSummaryError.outputRejected(.languageMismatch),
            MeetingSummaryError.requestFailed(statusCode: 500, providerCode: nil),
            URLError(.cannotConnectToHost)
        ]
        for failure in failures {
            let result = try await run(transcript: two) { number in
                guard number < 3 else { throw failure }
                return number == 1 ? chunkLoop : summary(keyPoints: ["The team reviewed piece 2."])
            }
            try expect(result.points == [venue, budget], "\(failure) in a piece keeps the chunk's own summary")
            try expect(result.isIncomplete, "and says that the repeats pushed something out")
        }

        // A cancellation still ends the summary, also when the request
        // reports it as another error.
        for cancelsTask in [false, true] {
            let cancelled = Task {
                try await run(transcript: two) { number in
                    guard number > 1 else { return chunkLoop }
                    guard cancelsTask else { throw CancellationError() }
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw MeetingSummaryError.requestFailed(statusCode: 0, providerCode: nil)
                }
            }
            do {
                _ = try await cancelled.value
            } catch is CancellationError {
                continue
            }
            throw MeetingSummaryServiceTestFailure("a cancelled piece should cancel the summary")
        }

        let harmless = try await run(transcript: two) { _ in summary(keyPoints: [venue, budget, venue]) }
        try expect(harmless.points == [venue, budget], "one repeat is dropped from a single chunk")
        try expect(harmless.extractions == 1 && harmless.merges == 0, "one repeat isn't a loop")
    }

    /// A local model that only repeats itself is stopped there; its chunk then
    /// goes the way of one that was cut off.
    private static func testLocalReplyThatRepeatsItselfIsStopped() async throws {
        let read = WrittenCounter()
        let service = MeetingSummaryService(
            backendExecutor: makeLocalExecutor(),
            fallbackExecutor: nil,
            transport: { _ in throw URLError(.unsupportedURL) },
            streamingTransport: { request in
                let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
                guard body?["stream"] as? Bool == true, body?["response_format"] != nil else { throw URLError(.badURL) }
                let lines = ChatCompletionStream.Lines {
                    let start = read.next() == 0 ? #"{\"overview\":{\"text\":\""# : ""
                    return #"data: {"choices":[{"delta":{"content":""# + start + #"same words "}}]}"#
                }
                return (lines, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        )
        do {
            _ = try await service.generate(source: MeetingSummarySource(
                transcript: summaryTranscript, calendar: nil, languageContext: summaryLanguage
            ))
            throw MeetingSummaryServiceTestFailure("a reply that only repeats itself makes no summary")
        } catch MeetingSummaryError.invalidResponse(.outputTruncated, _) {}
        try expect(read.value < 1_000, "it isn't read to its limit")
    }

    /// The same request, read as it is written.
    private static func testLocalReplyIsReadAsItIsWritten() async throws {
        let service = MeetingSummaryService(
            backendExecutor: makeLocalExecutor(),
            fallbackExecutor: nil,
            transport: { _ in throw URLError(.unsupportedURL) },
            streamingTransport: { request in
                let text = Array(validJSON)
                let pieces = stride(from: 0, to: text.count, by: 7).map { String(text[$0..<min($0 + 7, text.count)]) }
                return writtenReply(request, pieces, finish: "stop")
            }
        )
        let result = try await service.generate(source: MeetingSummarySource(
            transcript: summaryTranscript, calendar: nil, languageContext: summaryLanguage
        ))
        try expect(result.draft.keyPoints.map(\.text) == ["Launch remains on schedule."], "the whole reply is read")
    }

    /// A local model gives the same cut-off reply every time, so the chunk is
    /// halved, three times at most.
    private static func testLocalChunkWithAnUnusableReplyIsHalved() async throws {
        func run(
            _ transcript: String,
            _ extraction: @escaping @Sendable (Int) throws -> String
        ) async throws -> (points: [String], extractions: Int) {
            let requester = MeetingSummaryScriptedRequester(extraction: extraction) {
                throw MeetingSummaryError.invalidResponse(.outputTruncated)
            }
            let draft = try await MeetingSummaryGenerator(
                requester: requester,
                tokenBudgeter: LocalAITokenBudgeter(
                    contextWindow: 16_384,
                    tokenCounter: MeetingSummaryRatioTokenCounter()
                ),
                minimumSplitBytes: 1
            ).generate(source: MeetingSummarySource(
                transcript: transcript, calendar: nil, languageContext: summaryLanguage
            )).draft
            return (draft.keyPoints.map(\.text), requester.extractionCount())
        }
        let transcript = Array(repeating: "Evidence line.", count: 4).joined(separator: "\n\n")
        let piece: @Sendable (Int) -> String = { summary(keyPoints: ["The team reviewed piece \($0)."]) }
        // The chunker can cut two or three pieces, so only their order is fixed.
        func pieces(_ numbers: ClosedRange<Int>) -> [String] {
            numbers.map { "The team reviewed piece \($0)." }
        }

        for subtype in [MeetingSummaryFailureSubtype.outputTruncated, .jsonSchema] {
            let once = try await run(transcript) { number in
                guard number > 1 else { throw MeetingSummaryError.invalidResponse(subtype) }
                return piece(number)
            }
            try expect(once.extractions >= 3, "\(subtype): the chunk is split")
            try expect(once.points == pieces(2...once.extractions), "\(subtype): every piece, in order")
        }

        // The first half is cut off too: its quarters come before the second half.
        let twice = try await run(transcript) { number in
            guard number > 2 else { throw MeetingSummaryError.invalidResponse(.outputTruncated) }
            return piece(number)
        }
        try expect(twice.extractions > 4, "a cut-off half is split again")
        try expect(twice.points == pieces(3...twice.extractions), "its quarters stay in order")

        // A half that repeats itself pushed items out, so its quarters join
        // it; when they fail, its own summary stays.
        let loop = summary(keyPoints: [venue, venue, venue, venue])
        for quartersFail in [false, true] {
            let looping = try await run(transcript) { number in
                if number == 1 || (quartersFail && number == 3) {
                    throw MeetingSummaryError.invalidResponse(.outputTruncated)
                }
                return number == 2 ? loop : piece(number)
            }
            let rest = pieces((quartersFail ? 4 : 3)...looping.extractions)
            try expect(looping.points == [venue] + rest, "a looping half, quarters fail: \(quartersFail)")
        }

        let attempts = MeetingSummaryLastNumber()
        do {
            _ = try await run(transcript) { number in
                attempts.set(number)
                throw MeetingSummaryError.invalidResponse(number == 1 ? .outputTruncated : .jsonSchema)
            }
            throw MeetingSummaryServiceTestFailure("a part that can't be summarized should fail the summary")
        } catch MeetingSummaryError.invalidResponse(let subtype, _) {
            try expect(subtype == .outputTruncated, "the chunk's own failure is reported")
            // More than half the meeting is gone before the last piece.
            try expect(attempts.value > 4, "the chunk is split down to eighths")
        }

        // A failure that halving can't help with ends at once.
        do {
            _ = try await run(transcript) { number in
                guard number == 1 else { throw MeetingSummaryError.requestTimedOut(420) }
                throw MeetingSummaryError.invalidResponse(.outputTruncated)
            }
            throw MeetingSummaryServiceTestFailure("a timeout in a half should fail the summary")
        } catch MeetingSummaryError.requestTimedOut {}
    }

    private static func testLocalSummaryFailureDoesNotBlameAProvider() throws {
        let localize = QuillUserIssueLocalizer(string: { $0 }, seconds: { "\($0)" })
        func body(local: String?) -> String {
            MeetingSummaryError.invalidResponse(.outputTruncated).userIssue(
                providerHost: nil, modelID: "local", localBackend: local
            ).presentation(localize: localize).body
        }
        try expect(!body(local: "Local AI").contains("provider"), "an on-device failure names no provider")
        try expect(body(local: nil).contains("provider"), "a cloud failure still does")
    }

    private static func testUnreadableMergeJoinsThePartialSummaries() async throws {
        for subtype in [MeetingSummaryFailureSubtype.outputTruncated, .jsonSchema] {
            let requester = numberedPartialsRequester {
                throw MeetingSummaryError.invalidResponse(subtype)
            }
            let result = try await generateThreeChunks(requester)
            let draft = result.draft
            try expect(requester.mergeCount() == 2, "the merge isn't asked again, only its overviews")
            try expect(
                draft.overview.text == "Part 1 overview. Part 2 overview. Part 3 overview.",
                "the partial overviews follow one another"
            )
            try expect(draft.overview.sourceQuotes == ["Evidence line."], "a repeated quote is kept once")
            try expect(
                draft.keyPoints.map(\.text) == ["Shared point", "Point 1", "Point 2", "Point 3"],
                "every partial's points stay, in order and without repeats"
            )
            try expect(draft.actionItems.count == 1, "a repeated action item is kept once")
            try expect(result.evidenceVerification == .verified, "checked partials stay checked")
        }
    }

    /// #1066: a long meeting's joined partials get one overview, and keep
    /// every item.
    private static func testJoinedPartialsGetOneOverview() async throws {
        let failed: @Sendable () throws -> String = { throw MeetingSummaryError.invalidResponse(.jsonSchema) }
        let replies = MeetingSummaryLastNumber()
        let requester = numberedPartialsRequester {
            replies.set(replies.value + 1)
            // The overviews' merge may list items too; they aren't used, nor
            // is what their quotes say.
            return replies.value == 1
                ? try failed()
                : summary(keyPoints: ["From the overviews"]).replacingOccurrences(
                    of: #""text":"From the overviews","sourceQuote":"Evidence line.""#,
                    with: #""text":"From the overviews","sourceQuote":"Never said.""#
                )
        }
        let result = try await generateThreeChunks(requester)
        try expect(result.evidenceVerification == .verified, "an unused item's quote doesn't count")
        let draft = result.draft
        try expect(draft.overview.text == "Merged review", "one overview, not three")
        try expect(
            draft.keyPoints.map(\.text) == ["Shared point", "Point 1", "Point 2", "Point 3"],
            "every partial's points stay"
        )
        let prompt = requester.userPrompts().last ?? ""
        try expect(prompt.contains("Part 3 overview.") && !prompt.contains("Point 3"), "only overviews are sent")
    }

    /// Three partials that merge two at a time: when the first of those is cut
    /// off, the third partial is still in the summary.
    private static func testUnreadableIntermediateMergeJoinsEveryPartial() async throws {
        let requester = numberedPartialsRequester {
            throw MeetingSummaryError.invalidResponse(.outputTruncated)
        }
        let draft = try await generateThreeChunks(
            requester,
            budgeter: LocalAITokenBudgeter(
                contextWindow: 2_000,
                tokenCounter: MeetingSummaryPartialTokenCounter()
            )
        ).draft
        try expect(
            requester.mergedPartialCounts().first == 2,
            "the first two of three partials merge first, and one cut-off merge is enough"
        )
        try expect(
            draft.keyPoints.map(\.text) == ["Shared point", "Point 1", "Point 2", "Point 3"],
            "no partial is lost"
        )
    }

    /// #1060: partials that don't fit a merge two at a time, or even alone,
    /// are joined without asking for one.
    private static func testPartialsTooBigToMergeAreJoined() async throws {
        for partialsThatFit in [0, 1] {
            let requester = numberedPartialsRequester { mergedJSON }
            let draft = try await generateThreeChunks(
                requester,
                budgeter: LocalAITokenBudgeter(
                    contextWindow: 8_192,
                    tokenCounter: MeetingSummaryMergeRoomTokenCounter(partialsThatFit: partialsThatFit)
                )
            ).draft
            try expect(requester.mergeCount() == 0, "no merge is requested")
            try expect(
                draft.keyPoints.map(\.text) == ["Shared point", "Point 1", "Point 2", "Point 3"],
                "every partial's points stay when \(partialsThatFit) fit"
            )
        }
    }

    private static func testOtherMergeFailuresStillFail() async throws {
        let failures: [any Error] = [
            MeetingSummaryError.requestFailed(statusCode: 500, providerCode: nil),
            MeetingSummaryError.emptyOutput(),
            CancellationError()
        ]
        for failure in failures {
            do {
                _ = try await generateThreeChunks(numberedPartialsRequester { throw failure })
            } catch {
                try expect(
                    String(describing: error) == String(describing: failure),
                    "\(failure) is thrown as it came"
                )
                continue
            }
            throw MeetingSummaryServiceTestFailure("\(failure) in a merge should fail the summary")
        }
    }

    /// #1066: one part that can't be read doesn't fail the rest. What it
    /// wrote completely is kept, and the summary says something is missing.
    private static func testUnreadablePartsAreLeftOutAndMarked() async throws {
        let cut = MeetingSummaryError.invalidResponse(.outputTruncated)
        func requester(from first: Int, _ failure: any Error) -> MeetingSummaryScriptedRequester {
            MeetingSummaryScriptedRequester(
                extraction: { number in
                    guard number < first else { throw failure }
                    return partial(number)
                },
                merge: { throw cut }
            )
        }
        // The last of three chunks never gives a readable reply.
        let lost = requester(from: 3, cut)
        let result = try await generateThreeChunks(lost)
        try expect(result.isIncomplete, "a left-out part is marked")
        try expect(
            result.draft.keyPoints.map(\.text) == ["Shared point", "Point 1", "Point 2"],
            "the other parts stay"
        )
        let prompts = lost.userPrompts().filter { !$0.contains("validatedPartials") }
        try expect(!prompts[2].contains("Keep the answer short"), "the first request is unchanged")
        try expect(
            prompts.count > 3 && prompts.dropFirst(3).allSatisfy { $0.contains("Keep the answer short: at most 5 items") },
            "pieces ask for a short answer"
        )

        let items = MeetingSummaryStrictDecoder.decodeCompleteItems(
            #"{"overview":{"text":"Kept overview.","sourceQuotes":["Evidence line."]},"keyPoints":[{"text":"The kept item.","sourceQuote":null},{"text":"The cut"#
        )
        let salvaged = try await generateThreeChunks(requester(from: 3, MeetingSummaryUnreadableReply(
            cause: cut, completeItems: items, modelID: "local"
        )))
        try expect(salvaged.isIncomplete, "a partly read part is marked too")
        try expect(
            salvaged.draft.keyPoints.map(\.text) == ["Shared point", "Point 1", "Point 2", "The kept item."],
            "what was written completely stays"
        )

        // Mostly missing is a failure, with the reason the part gave.
        for failure in [cut, MeetingSummaryUnreadableReply(cause: cut, completeItems: nil, modelID: "local")] as [any Error] {
            do {
                _ = try await generateThreeChunks(requester(from: 2, failure))
                throw MeetingSummaryServiceTestFailure("a summary of a third of the meeting should fail")
            } catch MeetingSummaryError.invalidResponse(.outputTruncated, _) {}
        }

        // Pieces that leave nothing give way to what the part itself wrote.
        let parent = try await generateThreeChunks(MeetingSummaryScriptedRequester(
            extraction: { number in
                guard number >= 3 else { return partial(number) }
                throw number == 3
                    ? MeetingSummaryUnreadableReply(cause: cut, completeItems: items, modelID: "local")
                    : cut
            },
            merge: { throw cut }
        ))
        try expect(parent.isIncomplete && parent.draft.keyPoints.last?.text == "The kept item.", "the part's own items stay")

        // A few sentences aren't split: they are asked for a short answer once.
        for answers in [false, true] {
            let short = MeetingSummaryScriptedRequester(
                extraction: { number in
                    guard answers, number == 2 else { throw cut }
                    return partial(number)
                },
                merge: { throw cut }
            )
            let result = try? await MeetingSummaryGenerator(
                requester: short,
                tokenBudgeter: LocalAITokenBudgeter(contextWindow: 16_384, tokenCounter: MeetingSummaryRatioTokenCounter())
            ).generate(source: MeetingSummarySource(
                transcript: "Evidence line.\n\nEvidence line.", calendar: nil, languageContext: summaryLanguage
            ))
            try expect(short.extractionCount() == 2, "one more request")
            try expect(short.userPrompts()[1].contains("Keep the answer short"), "for a short answer")
            try expect(answers ? result?.isIncomplete == false : result == nil, "a whole second answer is a whole summary")
        }

        // A piece that repeats itself keeps its own summary when asking about
        // its halves fails in another way, and that is marked.
        for minimum in [1, 600] {
            let loop = summary(keyPoints: [venue, venue, venue, venue])
            let looping = try await MeetingSummaryGenerator(
                requester: MeetingSummaryScriptedRequester(
                    extraction: { number in
                        switch number {
                        case 1: throw cut
                        case 2: return loop
                        case 3 where minimum == 1: throw MeetingSummaryError.requestTimedOut(420)
                        default: return partial(number)
                        }
                    },
                    merge: { throw cut }
                ),
                tokenBudgeter: LocalAITokenBudgeter(contextWindow: 16_384, tokenCounter: MeetingSummaryRatioTokenCounter()),
                minimumSplitBytes: minimum
            ).generate(source: MeetingSummarySource(
                transcript: Array(repeating: "Evidence line.", count: 4).joined(separator: "\n\n"),
                calendar: nil, languageContext: summaryLanguage
            ))
            try expect(looping.draft.keyPoints.first?.text == venue, "the looping piece's own summary stays")
            try expect(looping.isIncomplete == (minimum == 1), "marked only when something was left unread")
        }

        // Each chunk of a long meeting may be split once, however many there are.
        let count = 20
        let long = try await MeetingSummaryGenerator(
            requester: MeetingSummaryScriptedRequester(
                extraction: { number in
                    // Every chunk is cut off, and its pieces are fine.
                    guard number % 3 != 1 else { throw cut }
                    return partial(number)
                },
                merge: { throw cut }
            ),
            tokenBudgeter: LocalAITokenBudgeter(contextWindow: 16_384, tokenCounter: MeetingSummaryRatioTokenCounter()),
            chunker: MeetingSummaryTextChunker(maximumSourceBytes: 32),
            minimumSplitBytes: 1
        ).generate(source: MeetingSummarySource(
            transcript: Array(repeating: "Evidence line.\nEvidence line.", count: count).joined(separator: "\n\n"),
            calendar: nil, languageContext: summaryLanguage
        ))
        try expect(!long.isIncomplete, "nothing is missing after one split each")
        try expect(long.draft.keyPoints.count == 1 + count * 2, "both pieces of every chunk stay")

        let whole = try await generateThreeChunks(requester(from: 4, cut))
        try expect(!whole.isIncomplete, "a cut-off merge loses nothing")

        // A piece that stays empty or in the wrong language is left out too.
        for failure in [MeetingSummaryError.emptyOutput(), .outputRejected(.languageMismatch)] {
            let result = try await generateThreeChunks(MeetingSummaryScriptedRequester(
                extraction: { number in
                    guard number < 3 else { throw number == 3 ? cut : failure }
                    return partial(number)
                },
                merge: { throw cut }
            ))
            try expect(result.isIncomplete, "\(failure) in a piece doesn't fail the rest")
        }
    }

    private static func testCompleteItemsOfAnUnreadableReplyAreRead() throws {
        func read(_ text: String) -> MeetingSummaryDraftContentV2? {
            MeetingSummaryStrictDecoder.decodeCompleteItems(text)
        }
        let head = #"{"overview":{"text":"Talked it over.","sourceQuotes":["a {quote}]"]},"keyPoints":[{"text":"First","sourceQuote":"x"},{"text":"Second \"named\"","sourceQuote":null}"#
        let overviewOnly = read(#"{"overview":{"text":"Talked it over.","sourceQuotes":[]},"keyPoints":[{"te"#)
        try expect(overviewOnly?.overview.text == "Talked it over." && overviewOnly?.keyPoints.isEmpty == true, "an overview alone")
        for tail in ["", ",", #",{"text":"Thi"#, #"],"decisions":[{"text":"#, #",{"text":"","sourceQuote":null}],"decisions":[]"#] {
            let draft = read(head + tail)
            try expect(draft?.keyPoints.map(\.text) == ["First", "Second \"named\""], "both items before \(tail)")
            try expect(draft?.overview.sourceQuotes == ["a {quote}]"], "brackets inside text aren't structure")
        }
        // A quotation mark left open breaks everything after it.
        let broken = read(head + #"],"decisions":[],"actionItems":[{"task":"Call","owner":null,"dueDate":null,"sourceQuote":null},{"task":"Send","owner": "null,"dueDate":null,"sourceQuote":"x"},{"task":"Later","owner":null,"dueDate":null,"sourceQuote":null}],"openQuestions":[]}"#)
        try expect(broken?.actionItems.map(\.task) == ["Call"], "items before the broken one")
        try expect(broken?.keyPoints.count == 2, "earlier lists stay whole")
        for text in ["", "Sorry, I can't.", #"{"overview":{"text":"Half"#, #"{"keyPoints":[{"text":"a","sourceQuote":null}],"#] {
            try expect(read(text) == nil, "nothing to keep in \(text)")
        }
    }

    /// A cloud model's failed merge has a chosen local fallback redo the
    /// whole summary first; without one, or when it fails too, the partial
    /// summaries are joined.
    private static func testFailedMergeUsesTheFallbackThenThePartials() async throws {
        enum Fallback: CaseIterable { case none, works, offline, cancelled }
        let looping = #"{"overview":{"text":"Merged review","sourceQuotes":["Evidence line."]},"keyPoints":[\#(points(Array(repeating: venue, count: 30)))],"decisions":[],"actionItems":[],"openQuestions":[]}"#
        for merge in [#"{"overview":"#, looping] {
            for fallback in Fallback.allCases {
                let local = makeLocalExecutor()
                let recorder = MeetingSummaryRequestRecorder()
                let service = MeetingSummaryService(
                    backendExecutor: local.replacingChoice(.cloud(modelID: "cloud/join-\(fallback)")),
                    fallbackExecutor: fallback == .none ? nil : local,
                    chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16),
                    transport: { request in
                        recorder.record(request)
                        if request.url?.path == "/tokenize" { return try tokenizeResponse(request) }
                        if request.url?.host == "127.0.0.1" {
                            switch fallback {
                            case .offline: throw URLError(.cannotConnectToHost)
                            case .cancelled: throw CancellationError()
                            case .none, .works:
                                return try successResponse(request: request, content: largeEvidenceJSON)
                            }
                        }
                        let isMerge = try userMessage(request).contains("validatedPartials")
                        return try successResponse(request: request, content: isMerge ? merge : partial(1))
                    }
                )
                let source = localMergeSource(chunks: 2)
                if fallback == .cancelled {
                    do {
                        _ = try await service.generate(source: source)
                    } catch is CancellationError {
                        continue
                    }
                    throw MeetingSummaryServiceTestFailure("a cancelled fallback stays cancelled")
                }
                let result = try await service.generate(source: source)
                try expect(
                    result.backendKind == (fallback == .works ? .local : .cloud),
                    "\(fallback): the fallback's summary when it works, else the cloud's partials"
                )
                if fallback != .works {
                    try expect(
                        result.draft.keyPoints.map(\.text) == ["Shared point", "Point 1"],
                        "\(fallback): the partial summaries are joined"
                    )
                }
                try expect(
                    recorder.requests().contains { $0.url?.host == "127.0.0.1" } == (fallback != .none),
                    "a local model runs only as the chosen fallback"
                )
            }
        }
    }

    /// #1068: a local model is asked only for the overview, so no item is
    /// lost when it can't write one, and a cloud fallback isn't needed.
    private static func testLocalSummaryJoinsItsItemsWithoutTheModel() async throws {
        for overviewFails in [false, true] {
            let local = makeLocalExecutor()
            let recorder = MeetingSummaryRequestRecorder()
            let result = try await MeetingSummaryService(
                backendExecutor: local,
                fallbackExecutor: local.replacingChoice(.cloud(modelID: "cloud/unused")),
                chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16),
                transport: { request in
                    recorder.record(request)
                    if request.url?.path == "/tokenize" { return try tokenizeResponse(request) }
                    guard try userMessage(request).contains("validatedPartials") else {
                        return try successResponse(request: request, content: partial(recorder.requests().count))
                    }
                    return try successResponse(
                        request: request,
                        content: overviewFails ? #"{"overview":"# : largeEvidenceJSON
                    )
                }
            ).generate(source: localMergeSource(chunks: 2))
            try expect(result.backendKind == .local, "the summary stays on this Mac")
            try expect(recorder.requests().allSatisfy { $0.url?.host == "127.0.0.1" }, "nothing goes to the cloud")
            try expect(result.draft.keyPoints.map(\.text) == ["Shared point", "Point 1", "Point 2"], "every part's points stay")
            try expect(
                overviewFails == (result.draft.overview.text == "Part 1 overview. Part 2 overview."),
                "one overview, or every part's when the model fails"
            )
            let merge = try recorder.requests().filter { try userMessage($0).contains("validatedPartials") }.only()
            let prompt = try userMessage(merge)
            try expect(prompt.contains("Write only its overview") && !prompt.contains("Shared point"), "no item is sent")
            func lists(limitedTo count: Int, in request: URLRequest) throws -> Int {
                let format = try JSONSerialization.data(withJSONObject: try requestBody(request)["response_format"] ?? [:])
                return String(decoding: format, as: UTF8.self).components(separatedBy: #""maxItems":\#(count),"#).count
                    + String(decoding: format, as: UTF8.self).components(separatedBy: #""maxItems":\#(count)}"#).count - 2
            }
            try expect(try lists(limitedTo: 0, in: merge) == 4, "the reply's lists stay empty")
            try expect(try lists(limitedTo: 2, in: merge) == 1, "the overview keeps two quotes at most")
            let part = recorder.requests()[0]
            try expect(try lists(limitedTo: 0, in: part) + lists(limitedTo: 2, in: part) == 0, "a part's reply isn't limited")
        }
    }

    private static func tokenizeResponse(_ request: URLRequest) throws -> (Data, URLResponse) {
        (
            try JSONSerialization.data(withJSONObject: ["tokens": [1, 1, 1]]),
            HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        )
    }

    /// Partials appear in a merge prompt as compact JSON; the system
    /// prompt's shape has a space after each colon.
    private static func partialCount(in prompt: String) -> Int {
        prompt.components(separatedBy: #""sourceQuotes":["#).count - 1
    }

    private static func localMergeSource(chunks: Int) -> MeetingSummarySource {
        MeetingSummarySource(
            transcript: Array(repeating: "Evidence line.", count: chunks).joined(separator: "\n\n"),
            calendar: nil,
            languageContext: summaryLanguage
        )
    }

    /// A local service whose server counts 1,000 tokens a prompt plus
    /// `tokensPerPartial` for each partial it carries.
    private static func makeLocalMergeService(
        tokensPerPartial: Int,
        chunks: Int,
        recorder: MeetingSummaryRequestRecorder
    ) -> MeetingSummaryService {
        MeetingSummaryService(
            backendExecutor: makeLocalExecutor(),
            fallbackExecutor: nil,
            chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16),
            transport: { request in
                recorder.record(request)
                if request.url?.path == "/tokenize" {
                    let content = try string(try requestBody(request)["content"])
                    let tokens = Array(
                        repeating: 1,
                        count: 1_000 + tokensPerPartial * partialCount(in: content)
                    )
                    return (
                        try JSONSerialization.data(withJSONObject: ["tokens": tokens]),
                        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    )
                }
                return try successResponse(request: request, content: largeEvidenceJSON)
            }
        )
    }

    /// #1068: the model writes one overview; the app joins the items itself.
    private static func testOnlyOverviewsAreMergedAndNoItemIsLost() async throws {
        for mergeFails in [false, true] {
            let requester = numberedPartialsRequester {
                guard !mergeFails else { throw MeetingSummaryError.invalidResponse(.outputTruncated) }
                return summary(keyPoints: [])
            }
            let draft = try await MeetingSummaryGenerator(
                requester: requester,
                tokenBudgeter: LocalAITokenBudgeter(contextWindow: 100_000, tokenCounter: MeetingSummaryPartialTokenCounter()),
                chunker: MeetingSummaryTextChunker(maximumSourceBytes: 16),
                mergesOnlyOverviews: true
            ).generate(source: MeetingSummarySource(
                transcript: "Evidence line.\nEvidence line.",
                calendar: nil,
                languageContext: .init(requestedOutputLanguage: "", appliedLanguageCode: "en", resolutionSource: .configured)
            )).draft
            try expect(requester.extractionCount() == 2 && requester.mergeCount() == 1, "two parts and one overview")
            let prompt = requester.userPrompts().last ?? ""
            try expect(prompt.contains("Write only its overview") && !prompt.contains("Point 1"), "no item is sent")
            try expect(
                draft.overview.text == (mergeFails ? "Part 1 overview. Part 2 overview." : "Merged review"),
                "one overview, or every part's when the model fails"
            )
            try expect(draft.keyPoints.map(\.text) == ["Shared point", "Point 1", "Point 2"], "every part's points stay")
        }
        let overviewOnly = MeetingSummaryResponseSchema.json(limitsOverviewQuotes: true, onlyOverview: true)
        try expect(overviewOnly.components(separatedBy: #""maxItems":0"#).count == 5, "every list stays empty")
        let plain = MeetingSummaryResponseSchema.json()
        try expect(!plain.contains(#""maxItems":2,"#) && plain.components(separatedBy: #""maxItems":30"#).count == 5, "the schema is unchanged without them")
    }

    /// #1068: a key point goes only when another item tells all of it from
    /// the same place.
    private static func testRestatedKeyPointsGoOnlyWhenAnotherItemTellsAll() throws {
        let cake = "민수가 케이크를 주문하고 서연이 풍선을 삽니다."
        let banner = "현수막은 13만 원에 하기로 했습니다."
        let transcript = [
            banner, "천막은 작년에 118명이 썼습니다.", cake, "그건 다시 봅시다.", "램프도 13만 원입니다.",
            "회의는 세 시에 합니다.", "참가비는 30% 줄입니다.", "구매하기로 했지만 하린은 비싸다며 반대했습니다.", "그건 다시 봅시다."
        ].joined(separator: " ")
        func point(_ text: String, _ quote: String?) -> MeetingSummaryPoint {
            MeetingSummaryPoint(id: UUID(), text: text, sourceQuote: quote)
        }
        let kept = [
            // More than the decision says.
            point("현수막 견적은 작년보다 올랐으나 13만 원으로 확정", banner),
            // One sentence, two facts.
            point("서연 풍선 구매", cake),
            // Another place, or no place that is sure.
            point("램프 13만 원", "램프도 13만 원입니다."),
            point("다시 검토", "그건 다시 봅시다."),
            point("현수막 13만 원", nil),
            // A number in words, and one with another unit.
            point("회의 세 시", "회의는 세 시에 합니다."),
            point("참가비 30% 인하", "참가비는 30% 줄입니다."),
            point("하린 반대", "구매하기로 했지만 하린은 비싸다며 반대했습니다.")
        ]
        let draft = MeetingSummaryDraftContentV2(
            overview: MeetingSummaryEvidenceText(text: "준비 회의", sourceQuotes: []),
            keyPoints: [
                point("현수막 견적 확정", "현수막은 13만 원에"),
                point("현수막은 13만 원으로 확정됨", banner),
                point("케이크 주문 담당자는 민수", cake)
            ] + kept,
            decisions: [
                point("현수막 비용 13만 원 확정", banner),
                point("현수막 비용 13만 원 확정", "하기로 했습니다."),
                point("검토", "그건 다시 봅시다."),
                point("회의 시간 확정", "회의는 세 시에 합니다."),
                point("참가비 30명 인하", "참가비는 30% 줄입니다."),
                point("구매 확정", "구매하기로 했지만 하린은 비싸다며 반대했습니다.")
            ],
            actionItems: [("민수", "3월 6일"), ("민수 님", "3월 6일"), ("민수", nil), ("서연", "3월 6일")].map {
                MeetingSummaryActionItem(
                    id: UUID(), task: "케이크 주문", owner: $0.0, dueDate: $0.1, sourceQuote: cake, isCompleted: false
                )
            },
            openQuestions: []
        ).withoutRestatedItems(in: transcript)
        try expect(draft.keyPoints.map(\.text) == kept.map(\.text), "only points another item tells completely go")
        try expect(draft.decisions.count == 5, "the same line shows once")
        try expect(
            draft.actionItems.map(\.owner) == ["민수", "민수", "서연"],
            "a task shows once for the same owner and due date"
        )
    }

    /// A model copies the partials' shape, so they carry every response
    /// key, null included, and nothing else (#612).
    private static func testMergePromptUsesSummaryResponseShape() throws {
        let partial = try MeetingSummaryStrictDecoder.decode(validJSON)
        let prompt = try MeetingSummaryPromptFactory.merge(
            validatedPartials: [partial],
            outputLanguage: "English"
        )
        guard let start = prompt.user.firstIndex(of: "{") else {
            throw MeetingSummaryServiceTestFailure("Missing merge envelope")
        }
        let envelope = try dictionary(
            try JSONSerialization.jsonObject(with: Data(prompt.user[start...].utf8))
        )
        let data = try dictionary(envelope["data"])
        let encoded = try dictionary(try array(data["validatedPartials"]).only())

        try expect(
            Set(encoded.keys) == ["overview", "keyPoints", "decisions", "actionItems", "openQuestions"],
            "a merge partial has only the response's top-level keys"
        )
        let action = try dictionary(try array(encoded["actionItems"]).only())
        try expect(
            Set(action.keys) == ["task", "owner", "dueDate", "sourceQuote"],
            "an action item keeps its null owner and due date, without app-only fields"
        )
        try expect(action["owner"] is NSNull, "a missing owner is written as null")
        try expect(action["dueDate"] is NSNull, "a missing due date is written as null")
        let point = try dictionary(try array(encoded["keyPoints"]).only())
        try expect(Set(point.keys) == ["text", "sourceQuote"], "a point has only its response keys")
        // The response decoder accepts the merge input's own shape.
        let reencoded = String(
            data: try JSONSerialization.data(withJSONObject: encoded),
            encoding: .utf8
        )!
        _ = try MeetingSummaryStrictDecoder.decode(reencoded)
    }

    /// A small local model can drift into Chinese mid-summary, so prose in a
    /// language that doesn't write Han can't contain it; quotes stay as
    /// spoken (#613).
    private static func testLocalSchemaKeepsHanOutOfProseUnlessTheLanguageWritesIt() async throws {
        for (code, excludesHan) in [("ko", true), ("en", true), ("ja", false), ("zh-Hant", false)] {
            let recorder = MeetingSummaryRequestRecorder()
            let service = MeetingSummaryService(
                backendExecutor: makeLocalExecutor(),
                fallbackExecutor: nil,
                chunker: MeetingSummaryTextChunker(maxCharacters: 35),
                transport: { request in
                    recorder.record(request)
                    let user = (try? userMessage(request)) ?? ""
                    if user.contains("validatedPartials") {
                        return try successResponse(request: request, content: mergedJSON)
                    }
                    let content = user.contains("First paragraph")
                        ? partialJSON
                        : partialSecondJSON
                    return try successResponse(request: request, content: content)
                }
            )
            // Only the requests matter; the English fixtures fail the
            // language check for other languages before the merge.
            _ = try? await service.generate(
                source: MeetingSummarySource(
                    transcript: [
                        "First paragraph has a decision.",
                        "Second paragraph has an action."
                    ].joined(separator: "\n\n"),
                    calendar: nil,
                    languageContext: MeetingSummaryLanguageContext(
                        requestedOutputLanguage: code,
                        appliedLanguageCode: code,
                        resolutionSource: .configured
                    )
                )
            )

            let requests = recorder.requests()
            try expect(!requests.isEmpty, "\(code) summary request")
            if code == "en" {
                try expect(
                    try userMessage(try requests.last.unwrap("merge request")).contains("validatedPartials"),
                    "the merge request is checked too"
                )
            }
            for request in requests {
                let body = try requestBody(request)
                let schema = try dictionary(
                    try dictionary(try dictionary(body["response_format"])["json_schema"])["schema"]
                )
                let properties = try dictionary(schema["properties"])
                let overview = try dictionary(try dictionary(properties["overview"])["properties"])
                let point = try dictionary(
                    try dictionary(try dictionary(properties["keyPoints"])["items"])["properties"]
                )
                let action = try dictionary(
                    try dictionary(try dictionary(properties["actionItems"])["items"])["properties"]
                )
                for (label, field) in [
                    ("overview text", overview["text"]),
                    ("point text", point["text"]),
                    ("action task", action["task"])
                ] {
                    let pattern = try dictionary(field)["pattern"] as? String
                    if excludesHan {
                        let pattern = try pattern.unwrap("\(code) \(label) pattern")
                        let regex = try NSRegularExpression(pattern: pattern)
                        // The pattern sees the raw JSON text inside the quotes.
                        func matches(_ text: String) -> Bool {
                            regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
                        }
                        try expect(matches("다음 주 월요일까지 공유"), "\(code) \(label) allows Hangul")
                        try expect(!matches("回顾会议"), "\(code) \(label) excludes Han")
                        try expect(matches(#"이름은 \"새벽\"으로"#), "\(code) \(label) allows an escaped quote")
                        try expect(matches(#"A\\B\nC"#), "\(code) \(label) allows other escapes")
                        try expect(!matches(#"say "done"#), "\(code) \(label) keeps a bare quote out")
                        try expect(!matches(#"path \q"#), "\(code) \(label) keeps a bare backslash out")
                    } else {
                        try expect(pattern == nil, "\(code) \(label) may write Han")
                    }
                }
                try expect(try dictionary(point["sourceQuote"])["pattern"] == nil, "\(code) quotes stay unconstrained")
                try expect(
                    try dictionary(try dictionary(overview["sourceQuotes"])["items"])["pattern"] == nil,
                    "\(code) overview quotes stay unconstrained"
                )
            }
        }
    }

    // MARK: - Fallback triggers (#580)

    private static let fallbackCalendar = MeetingSummaryCalendarContext(
        title: "Roadmap Sync",
        start: Date(timeIntervalSince1970: 1_000),
        end: Date(timeIntervalSince1970: 2_800),
        attendees: ["Ines Varga", "kofi@example.com"]
    )

    private static func fallbackSource(
        calendar: MeetingSummaryCalendarContext? = nil
    ) -> MeetingSummarySource {
        MeetingSummarySource(
            transcript: summaryTranscript,
            calendar: calendar,
            languageContext: summaryLanguage
        )
    }

    private static func makeLocalExecutor(
        localAIAvailability: LocalAIProcessingAvailability = LocalAIProcessingAvailability(
            isAppleSilicon: true,
            runnerIsExecutable: true,
            physicalMemory: 16 * 1024 * 1024 * 1024
        )
    ) -> AIProcessingBackendExecutor {
        let process = MeetingSummaryFakeProcess()
        let manager = LocalAIServerManager(
            launchProcess: { _, _, port, _ in (process, port) },
            pollHealth: { _ in true },
            readinessProbe: successfulReadinessProbe,
            validateModel: { _ in .ready }
        )
        return AIProcessingBackendExecutor(
            choice: .localAI(modelID: LocalAIModelCatalog.quality.id),
            cloudBaseURL: "https://api.example.com/openai/v1/\(UUID().uuidString)",
            cloudAPIKey: "test-key",
            localServerManager: manager,
            localAIAvailability: localAIAvailability
        )
    }

    private static func requestModels(_ recorder: MeetingSummaryRequestRecorder) throws -> [String] {
        try recorder.requests().map { try string(try requestBody($0)["model"]) }
    }

    private static func testCloudFallbackRunsOnServerErrorButNotNetworkFailure() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeCloudService(fallbackModel: "fallback/model") { request in
            recorder.record(request)
            if try string(try requestBody(request)["model"]) == "primary/model" {
                return try providerErrorResponse(request: request, statusCode: 502, code: "bad_gateway")
            }
            return try successResponse(request: request, content: validJSON)
        }
        let result = try await service.generate(source: fallbackSource())
        let models = try requestModels(recorder)
        try expect(models == ["primary/model", "fallback/model"], "5xx: fallback order")
        try expect(result.modelID == "fallback/model", "5xx: fallback result model")

        // Offline or timed out: no cloud-to-cloud retry, a local one runs.
        let failures: [(String, @Sendable (URLRequest) throws -> (Data, URLResponse))] = [
            ("offline", { _ in throw URLError(.notConnectedToInternet) }),
            ("timeout", { _ in throw URLError(.timedOut) })
        ]
        for (label, failure) in failures {
            let cloudRecorder = MeetingSummaryRequestRecorder()
            let cloud = makeCloudService(fallbackModel: "fallback/model") { request in
                cloudRecorder.record(request)
                return try failure(request)
            }
            do {
                _ = try await cloud.generate(source: fallbackSource())
                throw MeetingSummaryServiceTestFailure("\(label): expected failure")
            } catch let failure as MeetingSummaryServiceTestFailure {
                throw failure
            } catch {}
            try expect(cloudRecorder.requests().count == 1, "\(label): no cloud-to-cloud retry")

            let localRecorder = MeetingSummaryRequestRecorder()
            let local = makeCloudService(fallbackExecutor: makeLocalExecutor()) { request in
                localRecorder.record(request)
                if request.url?.host == "127.0.0.1" {
                    return try successResponse(request: request, content: validJSON)
                }
                return try failure(request)
            }
            let localResult = try await local.generate(source: fallbackSource())
            try expect(localResult.backendKind == .local, "\(label): the local fallback runs")
        }
    }

    private static func testFailedSummaryFallbackReportsPrimaryError() async throws {
        let local = makeLocalExecutor(
            localAIAvailability: LocalAIProcessingAvailability(
                isAppleSilicon: false,
                runnerIsExecutable: false
            )
        )
        let service = MeetingSummaryService(
            backendExecutor: local,
            fallbackExecutor: local.replacingChoice(.cloud(modelID: "cloud/fallback")),
            transport: { request in
                try providerErrorResponse(request: request, statusCode: 503, code: "unavailable")
            }
        )
        do {
            _ = try await service.generate(source: fallbackSource())
            throw MeetingSummaryServiceTestFailure("Expected both models to fail")
        } catch let error as AIProcessingBackendError {
            try expect(
                error == .localRuntimeUnavailable(LocalAIModelCatalog.quality.id),
                "the local primary's failure is reported, not the fallback's"
            )
        }
    }

    private static func testCloudPrimaryFallsBackToLocalModel() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeCloudService(fallbackExecutor: makeLocalExecutor()) { request in
            recorder.record(request)
            if request.url?.host == "127.0.0.1" {
                return try successResponse(request: request, content: validJSON)
            }
            throw URLError(.cannotConnectToHost)
        }

        let result = try await service.generate(source: fallbackSource(calendar: fallbackCalendar))

        let hosts = recorder.requests().map { $0.url?.host }
        try expect(hosts == ["api.example.com", "127.0.0.1"], "cloud first, then the local fallback")
        try expect(result.backendKind == .local, "the summary comes from the local fallback")
        try expect(result.providerHost == nil, "a local summary has no provider host")
        try expect(result.modelID == LocalAIModelCatalog.quality.id, "local fallback model")
        try expectNoCalendar(in: [recorder.requests()[0]], calendar: fallbackCalendar)
    }

    private static func testLocalPrimaryFallsBackToCloudWithoutCalendar() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let local = makeLocalExecutor(
            localAIAvailability: LocalAIProcessingAvailability(
                isAppleSilicon: false,
                runnerIsExecutable: false
            )
        )
        let service = MeetingSummaryService(
            backendExecutor: local,
            fallbackExecutor: local.replacingChoice(.cloud(modelID: "cloud/fallback")),
            transport: { request in
                recorder.record(request)
                return try successResponse(request: request, content: validJSON)
            }
        )

        let result = try await service.generate(source: fallbackSource(calendar: fallbackCalendar))

        let models = try requestModels(recorder)
        try expect(models == ["cloud/fallback"], "the cloud fallback runs once")
        try expect(result.backendKind == .cloud, "the summary comes from the cloud fallback")
        try expect(result.providerHost == "api.example.com", "the result names the fallback's host")
        try expect(
            recorder.requests().allSatisfy { $0.url?.host == "api.example.com" },
            "the fallback uses the cloud base URL"
        )
        // #529: a cloud fallback never gets the calendar event either.
        try expectNoCalendar(in: recorder.requests(), calendar: fallbackCalendar)
    }

    private static func testLocalPrimaryWithoutFallbackNeverCallsCloud() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = MeetingSummaryService(
            backendExecutor: makeLocalExecutor(),
            fallbackExecutor: nil,
            transport: { request in
                recorder.record(request)
                if request.url?.host == "127.0.0.1" {
                    throw URLError(.networkConnectionLost)
                }
                throw MeetingSummaryServiceTestFailure("A cloud request was made")
            }
        )

        do {
            _ = try await service.generate(source: fallbackSource(calendar: fallbackCalendar))
            throw MeetingSummaryServiceTestFailure("Expected the local failure")
        } catch let failure as MeetingSummaryServiceTestFailure {
            throw failure
        } catch {}
        let hosts = recorder.requests().map { $0.url?.host }
        try expect(hosts == ["127.0.0.1"], "a local summary without a fallback stays on this Mac")
    }

    private static func testCancelledSummaryNeverFallsBack() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let local = makeLocalExecutor()
        let service = MeetingSummaryService(
            backendExecutor: local,
            fallbackExecutor: local.replacingChoice(.cloud(modelID: "cloud/fallback")),
            transport: { request in
                recorder.record(request)
                throw CancellationError()
            }
        )

        do {
            _ = try await service.generate(source: fallbackSource())
            throw MeetingSummaryServiceTestFailure("Expected cancellation")
        } catch let failure as MeetingSummaryServiceTestFailure {
            throw failure
        } catch {
            try expect(error is CancellationError, "the cancellation is reported as is")
        }
        let hosts = recorder.allRequests().map { $0.url?.host }
        try expect(
            !hosts.isEmpty && hosts.allSatisfy { $0 == "127.0.0.1" },
            "a cancelled summary is not retried"
        )
    }

    private static func testSummaryFallbackEqualToPrimaryIsNotRetried() async throws {
        let recorder = MeetingSummaryRequestRecorder()
        let service = makeCloudService(fallbackModel: "primary/model") { request in
            recorder.record(request)
            return try providerErrorResponse(request: request, statusCode: 503, code: "unavailable")
        }

        do {
            _ = try await service.generate(source: fallbackSource())
            throw MeetingSummaryServiceTestFailure("Expected the server error")
        } catch let failure as MeetingSummaryServiceTestFailure {
            throw failure
        } catch {}
        try expect(recorder.requests().count == 1, "the same model is not retried")
    }

    private static func makeCloudService(
        fallbackModel: String? = nil,
        fallbackExecutor: AIProcessingBackendExecutor? = nil,
        chunker: MeetingSummaryTextChunker = MeetingSummaryTextChunker(),
        tokenBudgeter: LocalAITokenBudgeter? = nil,
        transport: @escaping MeetingSummaryService.Transport
    ) -> MeetingSummaryService {
        let baseURL = "https://api.example.com/openai/v1/\(UUID().uuidString)"
        let primary = AIProcessingBackendExecutor(
            choice: .cloud(modelID: "primary/model"),
            cloudBaseURL: baseURL,
            cloudAPIKey: "test-key"
        )
        return MeetingSummaryService(
            backendExecutor: primary,
            fallbackExecutor: fallbackExecutor
                ?? fallbackModel.map { primary.replacingChoice(.cloud(modelID: $0)) },
            chunker: chunker,
            tokenBudgeter: tokenBudgeter,
            transport: transport
        )
    }

    /// No part of the calendar event: title, attendees, or the object
    /// that carries its times.
    private static func expectNoCalendar(in requests: [URLRequest], calendar: MeetingSummaryCalendarContext) throws {
        for request in requests {
            let requestText = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            try expect(!requestText.contains(calendar.title), "a cloud request leaves the calendar title out")
            for attendee in calendar.attendees {
                try expect(!requestText.contains(attendee), "a cloud request leaves attendees out")
            }
            try expect(!requestText.contains("\\\"calendar\\\":{"), "a cloud request has no calendar object")
        }
    }

    private static func userMessage(_ request: URLRequest) throws -> String {
        let messages = try array(try requestBody(request)["messages"])
        return try string(try dictionary(messages[1])["content"])
    }

    private static func requestBody(_ request: URLRequest) throws -> [String: Any] {
        guard let data = request.httpBody,
              let body = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MeetingSummaryServiceTestFailure("Invalid request body")
        }
        return body
    }

    private static func successResponse(
        request: URLRequest,
        content: String
    ) throws -> (Data, URLResponse) {
        let data = try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": content]]]
        ])
        return (
            data,
            HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
        )
    }

    private static func providerErrorResponse(
        request: URLRequest,
        statusCode: Int,
        code: String
    ) throws -> (Data, URLResponse) {
        let data = try JSONSerialization.data(withJSONObject: [
            "error": [
                "code": code,
                "message": "provider response body"
            ]
        ])
        return (
            data,
            HTTPURLResponse(
                url: request.url!,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: nil
            )!
        )
    }

    private static func rateLimitedResponse(
        request: URLRequest
    ) -> (Data, URLResponse) {
        (
            Data(#"{"error":{"code":"rate_limit"}}"#.utf8),
            HTTPURLResponse(
                url: request.url!,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "1"]
            )!
        )
    }

    private static func expectFailure(
        _ label: String,
        operation: () throws -> Void
    ) throws {
        do {
            try operation()
            throw MeetingSummaryServiceTestFailure("Expected \(label)")
        } catch let failure as MeetingSummaryServiceTestFailure {
            throw failure
        } catch {}
    }

    private static func expect(
        _ condition: @autoclosure () throws -> Bool,
        _ label: String
    ) throws {
        guard try condition() else {
            throw MeetingSummaryServiceTestFailure(label)
        }
    }

    private static func dictionary(_ value: Any?) throws -> [String: Any] {
        guard let value = value as? [String: Any] else {
            throw MeetingSummaryServiceTestFailure("Expected dictionary")
        }
        return value
    }

    private static func array(_ value: Any?) throws -> [Any] {
        guard let value = value as? [Any] else {
            throw MeetingSummaryServiceTestFailure("Expected array")
        }
        return value
    }

    private static func int(_ value: Any?) throws -> Int {
        guard let value = value as? Int else {
            throw MeetingSummaryServiceTestFailure("Expected integer")
        }
        return value
    }

    private static func string(_ value: Any?) throws -> String {
        guard let value = value as? String else {
            throw MeetingSummaryServiceTestFailure("Expected string")
        }
        return value
    }

    private static let summaryTranscript = "Release review. Launch remains on schedule. Decision: ship Friday. Write release notes."

    private static let validJSON = #"{"overview":{"text":"Release review","sourceQuotes":["Release review."]},"keyPoints":[{"text":"Launch remains on schedule.","sourceQuote":"Launch remains on schedule."}],"decisions":[{"text":"Ship Friday.","sourceQuote":"Decision: ship Friday."}],"actionItems":[{"task":"Write release notes","owner":null,"dueDate":null,"sourceQuote":"Write release notes."}],"openQuestions":[]}"#

    private static let partialJSON = #"{"overview":{"text":"Chunk findings","sourceQuotes":["First paragraph has a decision."]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
    private static let partialSecondJSON = #"{"overview":{"text":"Chunk findings","sourceQuotes":["Second paragraph has an action."]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
    private static let mergedJSON = #"{"overview":{"text":"Merged review","sourceQuotes":["First paragraph has a decision."]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
    private static let largeEvidenceJSON = #"{"overview":{"text":"The team reviewed the evidence and recorded the agreed release plan. The team reviewed the evidence and recorded the agreed release plan. The team reviewed the evidence and recorded the agreed release plan. The team reviewed the evidence and recorded the agreed release plan. The team reviewed the evidence and recorded the agreed release plan. The team reviewed the evidence and recorded the agreed release plan.","sourceQuotes":["Evidence line."]},"keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
}

private struct SingletonTailTokenCounter: LocalAITokenCounting {
    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        let evidenceCount = prompt.components(separatedBy: "Evidence line.").count - 1
        return evidenceCount >= 3 ? 465 : 1
    }
}

private actor MeetingSummaryRecordingTokenCounter: LocalAITokenCounting {
    private(set) var prompts: [String] = []

    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        prompts.append(prompt)
        return prompt.utf8.count
    }
}

private final class MeetingSummaryRequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedRequests: [URLRequest] = []

    func record(_ request: URLRequest) {
        lock.lock()
        storedRequests.append(request)
        lock.unlock()
    }

    /// Summary requests, without a local model's token counting.
    func requests() -> [URLRequest] {
        allRequests().filter { $0.url?.path != "/tokenize" }
    }

    func allRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return storedRequests
    }
}

private extension Optional {
    func unwrap(_ label: String) throws -> Wrapped {
        guard let self else { throw MeetingSummaryServiceTestFailure("Missing \(label)") }
        return self
    }
}

private extension Array {
    func only() throws -> Element {
        guard count == 1, let first else {
            throw MeetingSummaryServiceTestFailure("Expected one element")
        }
        return first
    }
}

/// Counts every prompt as small except merge prompts, which never fit, and
/// counts how many merge prompts were measured.
private final class MeetingSummaryMergeCountingTokenCounter: LocalAITokenCounting, @unchecked Sendable {
    private let lock = NSLock()
    private var merges = 0

    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        guard prompt.contains("validatedPartials") else { return 100 }
        lock.withLock { merges += 1 }
        return 100_000
    }

    func mergeCounts() -> Int { lock.withLock { merges } }
}

/// Counts a rendered prompt as 1,000 tokens and other text at about 1.9
/// bytes a token.
/// Twice as many tokens as bytes, as a byte-fallback tokenizer might count.
private struct MeetingSummaryDenseTokenCounter: LocalAITokenCounting {
    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        prompt.hasPrefix("[System]") ? 1_000 : prompt.utf8.count * 2
    }
}

/// A merge prompt fits only with this many partials in it.
private struct MeetingSummaryMergeRoomTokenCounter: LocalAITokenCounting {
    let partialsThatFit: Int

    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        guard prompt.contains("validatedPartials") else { return 100 }
        let partials = prompt.components(separatedBy: " overview.").count - 1
        return partials > partialsThatFit ? 100_000 : 100
    }
}

private struct MeetingSummaryRatioTokenCounter: LocalAITokenCounting {
    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        prompt.hasPrefix("[System]") ? 1_000 : prompt.utf8.count * 10 / 19
    }
}

/// One token a byte, except each U+1F642 counts 16 tokens instead of its
/// four bytes, as a tokenizer might count a rare symbol byte by byte.
private struct MeetingSummaryEmojiDenseTokenCounter: LocalAITokenCounting {
    var extraTokensPerEmoji = 12

    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        prompt.utf8.count
            + prompt.unicodeScalars.filter { $0 == "\u{1F642}" }.count * extraTokensPerEmoji
    }
}

private final class MeetingSummaryCountingRequester: MeetingSummaryDraftRequesting, @unchecked Sendable {
    private let lock = NSLock()
    private var extractions = 0
    private var prompts: [MeetingSummaryPrompt] = []

    var backendKind: MeetingSummaryBackendKind { .local }

    func requestDraft(
        _ request: MeetingSummaryDraftRequest
    ) async throws -> MeetingSummaryDraftReply {
        if case .summaryExtraction = request.role {
            recordExtraction(request.prompt)
        }
        return MeetingSummaryDraftReply(
            draft: MeetingSummaryDraftContentV2(
                overview: MeetingSummaryEvidenceText(text: "The team reviewed the lines.", sourceQuotes: []),
                keyPoints: [],
                decisions: [],
                actionItems: [],
                openQuestions: []
            ),
            modelID: "counting/model",
            backendKind: .local
        )
    }

    private func recordExtraction(_ prompt: MeetingSummaryPrompt) {
        lock.lock()
        extractions += 1
        prompts.append(prompt)
        lock.unlock()
    }

    func extractionPrompts() -> [MeetingSummaryPrompt] {
        lock.withLock { prompts }
    }

    func extractionCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return extractions
    }
}

private final class MeetingSummaryFakeProcess: LocalAIServerProcess, @unchecked Sendable {
    private let lock = NSLock()
    private var running = true

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    func terminate() {
        lock.lock()
        running = false
        lock.unlock()
    }

    func forceTerminate() {
        terminate()
    }

    func setTerminationHandler(_ handler: @escaping () -> Void) {}
}

private struct MeetingSummaryServiceTestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

private final class MeetingSummaryLastNumber: @unchecked Sendable {
    private let lock = NSLock()
    private var number = 0
    func set(_ value: Int) { lock.withLock { number = value } }
    var value: Int { lock.withLock { number } }
}

/// Gives the replies in order, one for each request.
private final class MeetingSummaryReplyQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [String]
    init(_ replies: [String]) { self.replies = replies }
    func next() -> String { lock.withLock { replies.removeFirst() } }
}

/// Answers each extraction by its number, from 1, and each merge with `merge`.
private final class MeetingSummaryScriptedRequester: MeetingSummaryDraftRequesting, @unchecked Sendable {
    let backendKind = MeetingSummaryBackendKind.local
    private let extraction: @Sendable (Int) throws -> String
    private let merge: @Sendable () throws -> String
    private let lock = NSLock()
    private var extractions = 0
    private var mergedPartials: [Int] = []
    private var users: [String] = []

    init(
        extraction: @escaping @Sendable (Int) throws -> String,
        merge: @escaping @Sendable () throws -> String
    ) {
        self.extraction = extraction
        self.merge = merge
    }

    func requestDraft(
        _ request: MeetingSummaryDraftRequest
    ) async throws -> MeetingSummaryDraftReply {
        let text: String
        lock.withLock { users.append(request.prompt.user) }
        if request.prompt.user.contains("validatedPartials") {
            let partials = request.prompt.user
                .components(separatedBy: #""sourceQuotes":["#).count - 1
            lock.withLock { mergedPartials.append(partials) }
            text = try merge()
        } else {
            text = try extraction(lock.withLock { extractions += 1; return extractions })
        }
        return MeetingSummaryDraftReply(
            draft: try MeetingSummaryStrictDecoder.decode(text),
            modelID: "local",
            backendKind: .local
        )
    }

    func userPrompts() -> [String] { lock.withLock { users } }
    func extractionCount() -> Int { lock.withLock { extractions } }
    func mergeCount() -> Int { lock.withLock { mergedPartials.count } }
    /// How many partials each merge request carried.
    func mergedPartialCounts() -> [Int] { lock.withLock { mergedPartials } }
}

/// Room for two partials in a merge, not three.
private struct MeetingSummaryPartialTokenCounter: LocalAITokenCounting {
    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        prompt.components(separatedBy: #""sourceQuotes":["#).count > 3 ? 1_000 : 1
    }
}

/// A local server's reply as it writes it: `pieces`, then the reason it ended.
/// Without one it goes on with the last piece for as long as someone reads.
private func writtenReply(_ request: URLRequest, _ pieces: [String], finish: String?) -> (ChatCompletionStream.Lines, URLResponse) {
    func line(_ choice: [String: Any]) -> String {
        "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: ["choices": [choice]]), as: UTF8.self)
    }
    let next = WrittenCounter()
    let lines = ChatCompletionStream.Lines {
        let index = next.next()
        if index < pieces.count { return line(["delta": ["content": pieces[index]]]) }
        guard let finish else { return line(["delta": ["content": pieces.last ?? ""]]) }
        return index == pieces.count ? line(["delta": [String: Any](), "finish_reason": finish]) : nil
    }
    return (lines, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
}

private final class WrittenCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func next() -> Int { lock.withLock { defer { count += 1 }; return count } }
}
