import Foundation
import QuillAITextCore

#if !QUILL_GROUPED_TEST_RUNNER
@main
#endif
struct PostProcessingChunkingTests {
    static func main() async throws {
        try testParagraphsArePreferredAndRemainOrdered()
        try testSentencesSplitWhenParagraphExceedsBudget()
        try testDotsInsideNumbersAndAddressesDoNotSplit()
        try await testLongVocabularyUsesTheModelsOwnWindow()
        try testLongTokenFallsBackToSafeByteBoundaries()
        try testMultibyteCharactersRespectSafeBoundaries()
        try testLargeUnbrokenTokenPreservesOrderAndBudget()
        try await testRunnerSizesChunksFromItsWindowAndByteRatio()
        try await testRunnerReportsChunkProgress()
        try await testTokenCounterResplitsChunksThatDoNotFit()
        try await testTokenCounterKeepsChunksThatFit()
        try await testResplitParagraphKeepsItsSeparators()
        try await testOversizedFixedPromptFailsFast()
        try await testThrowingCounterFallsBackToByteChunks()
        try await testUnsplittableChunkOverTheCountedBudgetFails()
        try testFallbackPolicyByErrorAndHosts()
        try await testOnlyAFailedChunkKeepsItsOriginalText()
        try await testEveryChunkFailingThrowsTheFirstFailure()
        try await testMissingItemsAreAskedAboutOnce()
        try await testMissingItemsAreAskedAboutForOneChunkInFour()
        try await testMissingItemsReaskMustFitThePromptBudget()
        try await testALeakedPromptNeverReachesTheTranscript()
        try await testCleanedChunksJoinKoreanUnitsAndOriginalsStay()
        try await testRequestErrorsStillEndTheRun()
        try await testShortChunksAreJudgedTogether()
        try testCutsStayOutsideProtectedAtoms()
        try await testAnAtomThatHadToBeCutKeepsItsOriginal()
        try await testALeakCompletedByJoiningKeepsOnlyItsChunksOriginal()
        try await testAnOriginalChunkKeepsItsExactWhitespace()
        print("PostProcessingChunkingTests passed")
    }

    private static func testParagraphsArePreferredAndRemainOrdered() throws {
        let splitter = PostProcessingTranscriptSplitter(maximumSourceBytes: 32)
        let source = "First paragraph.\n\nSecond paragraph.\n\nThird paragraph."

        let chunks = splitter.chunks(for: source)

        try expect(
            chunks.map(\.text) == ["First paragraph.", "Second paragraph.", "Third paragraph."],
            "paragraph chunks preserve source order"
        )
    }

    private static func testSentencesSplitWhenParagraphExceedsBudget() throws {
        let splitter = PostProcessingTranscriptSplitter(maximumSourceBytes: 20)
        let source = "First sentence. Second sentence."

        let chunks = splitter.chunks(for: source)

        try expect(
            chunks.map(\.text) == ["First sentence.", "Second sentence."],
            "sentence chunks avoid splitting within a sentence"
        )
    }

    /// A period inside a number or an address ends no sentence (#1004).
    private static func testDotsInsideNumbersAndAddressesDoNotSplit() throws {
        let last = "We ship version 3.5 from https://example.com today."
        let source = (1...24).map { "This is made-up sentence number \($0) of the plan." }.joined(separator: " ") + " " + last
        for bytes in [80, 200, 700] {
            let chunks = PostProcessingTranscriptSplitter(maximumSourceBytes: bytes).chunks(for: source).map(\.text)
            try expect(chunks.joined(separator: " ") == source, "nothing changes at \(bytes) bytes")
            try expect(chunks.allSatisfy { $0.utf8.count <= bytes }, "each chunk fits \(bytes) bytes")
        }
        let korean = PostProcessingTranscriptSplitter(maximumSourceBytes: 40)
            .chunks(for: "첫 문장이에요。둘째 문장이에요！셋째예요.").map(\.text)
        try expect(korean == ["첫 문장이에요。", "둘째 문장이에요！ 셋째예요."], "full-width marks end a sentence: \(korean)")
        // Chinese often has half-width marks and no spaces.
        let chinese = PostProcessingTranscriptSplitter(maximumSourceBytes: 22)
            .chunks(for: "你好吗?我很好!今天去公园.版本3.5好").map(\.text)
        try expect(chinese == ["你好吗? 我很好!", "今天去公园.", "版本3.5好"], "\(chinese)")
        let summaryChinese = MeetingSummaryTextChunker(maximumSourceBytes: 24).chunks(for: "你好吗?我很好!今天去公园.明天见")
        try expect(summaryChinese.first?.text == "你好吗?我很好!", "\(summaryChinese.map(\.text))")
        // The summary's chunker cuts at the same kind of end.
        let summary = MeetingSummaryTextChunker(maximumSourceBytes: 40).chunks(for: "One is done. Now version 3.5 from example.com ships.")
        try expect(summary.map(\.text).allSatisfy { !$0.hasSuffix("3.") && !$0.hasSuffix("example.") }, "\(summary.map(\.text))")
    }

    /// Enough vocabulary used to turn cleanup off: the careful byte count
    /// left no room, whatever the model really reads (#1003).
    private static func testLongVocabularyUsesTheModelsOwnWindow() async throws {
        let vocabulary = (0..<400).map { "Synthetic\($0)" }
        func run(_ runner: PostProcessingChunkRunner, terms: [String]) async throws -> EchoCleanupRequester {
            let requester = EchoCleanupRequester()
            _ = try await runner.run(
                transcript: "hello there", contextSummary: "", customVocabulary: terms, customSystemPrompt: "",
                outputLanguage: "", expectedSourceLanguage: "en", requester: requester
            )
            return requester
        }
        do {
            _ = try await run(PostProcessingChunkRunner(), terms: vocabulary)
            throw PostProcessingChunkingTestFailure("without the model's window it still fails")
        } catch PostProcessingError.contextBudgetExceeded {}
        let cloud = try await run(
            PostProcessingChunkRunner(modelWindow: PostProcessingChunkRunner.cloudModelWindow), terms: vocabulary
        )
        try expect(cloud.prompts.count == 1, "one request")
        try expect(cloud.budgets.map(\.sourceTokenLimit) == [2_048], "only the room it needs: \(cloud.budgets)")

        // On the device the model's own count decides, in its own window.
        let fits = SetTokenCounter(tokens: 4_000)
        let local = try await run(PostProcessingChunkRunner(modelWindow: 16_384, modelTokenCounter: fits), terms: vocabulary)
        try expect(local.prompts.count == 1, "the real count fits")
        do {
            let full = SetTokenCounter(tokens: 16_000)
            _ = try await run(PostProcessingChunkRunner(modelWindow: 16_384, modelTokenCounter: full), terms: vocabulary)
            throw PostProcessingChunkingTestFailure("a prompt the model can't read must fail")
        } catch PostProcessingError.contextBudgetExceeded {}

        // An ordinary vocabulary is counted as before, without asking.
        let unused = DenseTokenCounter(fixedCost: 0)
        _ = try await run(PostProcessingChunkRunner(modelWindow: 16_384, modelTokenCounter: unused), terms: [])
        try expect(unused.calls == 0, "not asked while the careful count leaves room")
    }

    private static func testLongTokenFallsBackToSafeByteBoundaries() throws {
        let splitter = PostProcessingTranscriptSplitter(maximumSourceBytes: 8)
        let source = "abcdefghijklmno"

        let chunks = splitter.chunks(for: source)

        try expect(
            chunks.map(\.text) == ["abcdefgh", "ijklmno"],
            "oversized token splits at safe byte boundaries"
        )
        try expect(chunks.allSatisfy { $0.text.utf8.count <= 8 }, "every chunk respects the byte budget")
    }

    private static func testMultibyteCharactersRespectSafeBoundaries() throws {
        let splitter = PostProcessingTranscriptSplitter(maximumSourceBytes: 7)
        let source = "가나다🙂라마"

        let chunks = splitter.chunks(for: source)

        try expect(
            chunks.map(\.text).joined() == source,
            "multibyte chunks preserve every Character in order"
        )
        try expect(
            chunks.allSatisfy { chunk in
                chunk.text.count == 1 || chunk.text.utf8.count <= 7
            },
            "multibyte chunks stay within budget unless one Character exceeds it"
        )
    }

    private static func testLargeUnbrokenTokenPreservesOrderAndBudget() throws {
        let splitter = PostProcessingTranscriptSplitter(maximumSourceBytes: 1_024)
        let source = String(repeating: "abcdefghij", count: 10_000)

        let chunks = splitter.chunks(for: source)

        try expect(chunks.map(\.text).joined() == source, "large token preserves source order")
        try expect(chunks.count > 1, "large token is split")
        try expect(
            chunks.allSatisfy { $0.text.utf8.count <= 1_024 },
            "every ASCII chunk respects the byte budget"
        )
    }

    /// The Mac defaults leave 6,144 response tokens. The iPhone passes its
    /// own window, bytes per token, and input reservation, and a chunk then
    /// holds that many more bytes.
    private static func testRunnerSizesChunksFromItsWindowAndByteRatio() async throws {
        let transcript = (0..<200)
            .map { "Sentence \($0) keeps the synthetic release plan on track." }
            .joined(separator: " ")

        let mac = EchoCleanupRequester()
        let macResult = try await PostProcessingChunkRunner().run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: mac
        )
        let phone = EchoCleanupRequester()
        _ = try await PostProcessingChunkRunner(
            contextWindow: 8_192, bytesPerToken: 2, inputReservation: 1_536
        ).run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: phone
        )

        try expect(mac.budgets.count > 1, "the long paragraph is split")
        try expect(
            macResult.transcript.replacingOccurrences(of: "\n\n", with: " ") == transcript,
            "cleaned chunks are joined by blank lines in order"
        )
        try expect(macResult.prompts.count == mac.budgets.count, "one prompt per accepted chunk")
        try expect(Set(mac.budgets.map(\.maxCompletionTokens)) == [6_144], "Mac response room")
        try expect(Set(phone.budgets.map(\.maxCompletionTokens)) == [2_048], "reservation plus 512")
        try expect(phone.budgets.count < mac.budgets.count, "two bytes a token makes larger chunks")
    }

    /// The runner reports 0 of N once split, then each chunk in order, so
    /// both apps can advance one bar through cleanup (#697).
    private static func testRunnerReportsChunkProgress() async throws {
        let transcript = (0..<200)
            .map { "Sentence \($0) keeps the synthetic release plan on track." }
            .joined(separator: " ")
        let log = ChunkProgressLog()
        let requester = EchoCleanupRequester()
        _ = try await PostProcessingChunkRunner().run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: requester,
            progress: { log.record($0, $1) }
        )
        let total = requester.budgets.count
        try expect(total > 1, "several chunks")
        try expect(log.values.map(\.0) == Array(0...total), "0, then each chunk once, in order")
        try expect(log.values.allSatisfy { $0.1 == total }, "the total stays the chunk count")

        let single = ChunkProgressLog()
        _ = try await PostProcessingChunkRunner().run(
            transcript: "One short synthetic sentence.", contextSummary: "", customVocabulary: [],
            customSystemPrompt: "", outputLanguage: "", expectedSourceLanguage: "en",
            requester: EchoCleanupRequester(), progress: { single.record($0, $1) }
        )
        try expect(single.values.map(\.0) == [0, 1] && single.values.allSatisfy { $0.1 == 1 }, "one chunk: 0 then 1 of 1")
    }

    /// A dense model (one token a byte, as for emoji or CJK text) on a
    /// two-bytes-a-token estimate, as the iPhone uses: the counted check
    /// splits the byte-cut chunks again until every prompt fits the window,
    /// with the empty-reply reminder the runner counts (#162).
    private static func testTokenCounterResplitsChunksThatDoNotFit() async throws {
        let transcript = denseTestTranscript
        let runner = PostProcessingChunkRunner(
            contextWindow: 16_384, bytesPerToken: 2, inputReservation: 8_000,
            tokenCounter: DenseTokenCounter()
        )
        let promptLimit = try await promptTokenLimit(contextWindow: 16_384, inputReservation: 8_000)

        let byteOnly = EchoCleanupRequester()
        let byteOnlyResult = try await PostProcessingChunkRunner(
            contextWindow: 16_384, bytesPerToken: 2, inputReservation: 8_000
        ).run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: byteOnly
        )
        let counted = EchoCleanupRequester()
        let result = try await runner.run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: counted
        )

        try expect(
            byteOnly.prompts.contains { $0.utf8.count >= promptLimit },
            "the byte estimate alone overfills a dense model's window"
        )
        try expect(counted.prompts.count > byteOnly.prompts.count, "the counted check splits again")
        try expect(
            counted.promptsWithReminder.allSatisfy { $0.utf8.count < promptLimit },
            "no chunk's counted prompt, with the empty-reply reminder, exceeds the window minus the response room"
        )
        try expect(
            result.transcript == byteOnlyResult.transcript,
            "re-split pieces rejoin with the space they were split at"
        )
        try expect(
            counted.transcripts.allSatisfy { $0.hasSuffix(".") },
            "re-splitting keeps sentence boundaries"
        )
    }

    /// Chunks whose counted prompts fit are sent as the bytes cut them, the
    /// same as with no counter.
    private static func testTokenCounterKeepsChunksThatFit() async throws {
        let transcript = (0..<200)
            .map { "Sentence \($0) keeps the synthetic release plan on track." }
            .joined(separator: " ")
        let byteOnly = EchoCleanupRequester()
        _ = try await PostProcessingChunkRunner().run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: byteOnly
        )
        let counted = EchoCleanupRequester()
        let counter = DenseTokenCounter()
        _ = try await PostProcessingChunkRunner(tokenCounter: counter).run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: counted
        )

        try expect(byteOnly.transcripts.count > 1, "the long paragraph is split by bytes")
        try expect(counted.transcripts == byteOnly.transcripts, "fitting chunks aren't split again")
        try expect(counted.prompts == byteOnly.prompts, "the same prompts are sent")
        try expect(
            counter.calls == byteOnly.transcripts.count + 1,
            "the fixed prompt and each chunk's prompt are counted once"
        )
    }

    /// One paragraph that fits the byte cut but not the model's count is
    /// split at sentences and rejoined with the source's own spaces: no
    /// paragraph breaks are added.
    private static func testResplitParagraphKeepsItsSeparators() async throws {
        let transcript = (0..<20)
            .map { "Item \($0) 🙂 ships with the synthetic plan." }
            .joined(separator: " ")
        let byteOnly = EchoCleanupRequester()
        _ = try await PostProcessingChunkRunner().run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: byteOnly
        )
        let counted = EchoCleanupRequester()
        let result = try await PostProcessingChunkRunner(
            tokenCounter: DenseTokenCounter(costlyMarker: "🙂", cost: 500)
        ).run(
            transcript: transcript, contextSummary: "", customVocabulary: [], customSystemPrompt: "",
            outputLanguage: "", expectedSourceLanguage: "en", requester: counted
        )

        try expect(byteOnly.transcripts == [transcript], "the bytes keep the paragraph whole")
        try expect(counted.transcripts.count > 1, "the counted check splits it")
        try expect(result.transcript == transcript, "the cleaned paragraph matches the source exactly")
        try expect(!result.transcript.contains("\n"), "no paragraph break is added")
    }

    /// A fixed prompt that can't fit by the model's count fails right away,
    /// with the error the byte check uses, before any chunk is counted or sent.
    private static func testOversizedFixedPromptFailsFast() async throws {
        let requester = EchoCleanupRequester()
        let counter = DenseTokenCounter(fixedCost: 100_000)
        do {
            _ = try await PostProcessingChunkRunner(tokenCounter: counter).run(
                transcript: denseTestTranscript, contextSummary: "", customVocabulary: [],
                customSystemPrompt: "", outputLanguage: "", expectedSourceLanguage: "en",
                requester: requester
            )
            throw PostProcessingChunkingTestFailure("an oversized fixed prompt must fail")
        } catch PostProcessingError.contextBudgetExceeded {
            try expect(requester.prompts.isEmpty, "no request is sent")
            try expect(counter.calls == 1, "only the fixed prompt is counted")
        }
    }

    /// A counter that throws doesn't fail cleanup: the run sends the
    /// byte-cut chunks, as with no counter.
    private static func testThrowingCounterFallsBackToByteChunks() async throws {
        let byteOnly = EchoCleanupRequester()
        let byteOnlyResult = try await PostProcessingChunkRunner(
            contextWindow: 16_384, bytesPerToken: 2, inputReservation: 8_000
        ).run(
            transcript: denseTestTranscript, contextSummary: "", customVocabulary: [],
            customSystemPrompt: "", outputLanguage: "", expectedSourceLanguage: "en",
            requester: byteOnly
        )
        for failAfter in [0, 1, 3] {
            let counted = EchoCleanupRequester()
            let result = try await PostProcessingChunkRunner(
                contextWindow: 16_384, bytesPerToken: 2, inputReservation: 8_000,
                tokenCounter: DenseTokenCounter(failAfter: failAfter)
            ).run(
                transcript: denseTestTranscript, contextSummary: "", customVocabulary: [],
                customSystemPrompt: "", outputLanguage: "", expectedSourceLanguage: "en",
                requester: counted
            )
            try expect(counted.prompts == byteOnly.prompts, "same chunks as no counter (fails after \(failAfter))")
            try expect(result == byteOnlyResult, "same result as no counter (fails after \(failAfter))")
        }
    }

    /// A single character whose counted prompt can't fit fails as an
    /// over-budget prompt, and no request is sent.
    private static func testUnsplittableChunkOverTheCountedBudgetFails() async throws {
        let requester = EchoCleanupRequester()
        do {
            _ = try await PostProcessingChunkRunner(
                tokenCounter: DenseTokenCounter(costlyMarker: "🙂", cost: 100_000)
            ).run(
                transcript: "🙂", contextSummary: "", customVocabulary: [], customSystemPrompt: "",
                outputLanguage: "", expectedSourceLanguage: "en", requester: requester
            )
            throw PostProcessingChunkingTestFailure("an unsplittable oversized chunk must fail")
        } catch PostProcessingError.contextBudgetExceeded {
            try expect(requester.prompts.isEmpty, "no request is sent")
        }
    }

    private static let denseTestTranscript = (0..<120)
        .map { "Sentence \($0) keeps the synthetic release plan on track." }
        .joined(separator: " ")

    /// The most prompt tokens that fit: the window minus the budgeter's
    /// response room and safety margin.
    private static func promptTokenLimit(contextWindow: Int, inputReservation: Int) async throws -> Int {
        let budget = try await LocalAITokenBudgeter(
            contextWindow: contextWindow,
            tokenCounter: DenseTokenCounter()
        ).budget(forRenderedChatPrompt: "", role: .postProcessing(inputReservation: inputReservation))
        guard let budget else { throw PostProcessingChunkingTestFailure("an empty prompt fits") }
        return budget.sourceTokenLimit
    }

    /// Which cleanup errors try the fallback model, for each pair of hosts
    /// (cloud to cloud, local to cloud, cloud to local, local to local) and
    /// with an empty cloud reply retried or not. The table is the Mac's rule
    /// from #580.
    private static func testFallbackPolicyByErrorAndHosts() throws {
        // Per host pair: [without, with] retrying an empty cloud reply.
        let cases: [(PostProcessingError, [[Bool]])] = [
            (.rateLimited(model: "m", retryAfter: 1), [[true, true], [false, false], [true, true], [false, false]]),
            (.requestFailed(statusCode: 429, providerCode: nil), [[true, true], [false, false], [true, true], [false, false]]),
            (.requestFailed(statusCode: 500, providerCode: nil), [[true, true], [true, true], [true, true], [true, true]]),
            (.requestFailed(statusCode: 503, providerCode: nil), [[true, true], [true, true], [true, true], [true, true]]),
            (.requestFailed(statusCode: 400, providerCode: nil), [[false, false], [false, false], [false, false], [false, false]]),
            (.requestFailed(statusCode: 401, providerCode: nil), [[false, false], [false, false], [false, false], [false, false]]),
            (.requestTimedOut(30), [[false, false], [true, true], [true, true], [true, true]]),
            (.emptyOutput, [[false, true], [true, true], [false, true], [true, true]]),
            (.invalidResponse("synthetic"), [[false, false], [true, true], [false, false], [true, true]]),
            (.invalidInput("synthetic"), [[false, false], [false, false], [false, false], [false, false]]),
            (.contextBudgetExceeded, [[false, false], [false, false], [false, false], [false, false]]),
            (.suspectedInstructionExecution, [[false, false], [false, false], [false, false], [false, false]]),
            (.outputRejected(.languageMismatch), [[false, false], [false, false], [false, false], [false, false]]),
        ]
        let hosts: [(fromLocal: Bool, toLocal: Bool)] = [(false, false), (true, false), (false, true), (true, true)]
        for (error, expected) in cases {
            for (index, host) in hosts.enumerated() {
                for (retryIndex, retries) in [false, true].enumerated() {
                    try expect(
                        PostProcessingFallbackPolicy.shouldFallBack(
                            after: error,
                            fromLocal: host.fromLocal,
                            toLocal: host.toLocal,
                            retriesEmptyCloudOutput: retries
                        ) == expected[index][retryIndex],
                        "\(error) from local \(host.fromLocal) to local \(host.toLocal) retrying empty \(retries)"
                    )
                }
            }
        }
        let networkFallbacks = hosts.map {
            PostProcessingFallbackPolicy.shouldFallBackAfterNetworkFailure(fromLocal: $0.fromLocal, toLocal: $0.toLocal)
        }
        try expect(networkFallbacks == [false, true, true, true], "a network failure retries only on another host")
        try expect(!PostProcessingFallbackPolicy.isServerError(statusCode: 499), "499 isn't a server error")
        try expect(PostProcessingFallbackPolicy.isServerError(statusCode: 599), "599 is a server error")
        try expect(!PostProcessingFallbackPolicy.isServerError(statusCode: 600), "600 isn't a server error")
    }

    private static func run(
        _ paragraphs: [String],
        language: String? = "en",
        vocabulary: [String] = [],
        runner: PostProcessingChunkRunner = PostProcessingChunkRunner(),
        reply: @escaping @Sendable (ScriptedCleanupRequester.Request) throws -> String
    ) async throws -> (result: Result<PostProcessingChunkResult, PostProcessingError>, requests: [ScriptedCleanupRequester.Request]) {
        let requester = ScriptedCleanupRequester(reply)
        do {
            let result = try await runner.run(
                transcript: paragraphs.joined(separator: "\n\n"), contextSummary: "", customVocabulary: vocabulary,
                customSystemPrompt: "", outputLanguage: "", expectedSourceLanguage: language, requester: requester
            )
            return (.success(result), requester.requests)
        } catch let error as PostProcessingError {
            return (.failure(error), requester.requests)
        }
    }

    private static func meetingParagraphs(_ count: Int) -> [String] {
        (0..<count).map { "um the synthetic team reviewed item \($0 + 100) and agreed on the plan" }
    }

    /// What a good cleanup returns for `meetingParagraphs`.
    @Sendable private static func cleanedMeeting(_ transcript: String) -> String {
        transcript.replacingOccurrences(of: "um the", with: "The") + "."
    }

    private static func testOnlyAFailedChunkKeepsItsOriginalText() async throws {
        let paragraphs = meetingParagraphs(12)
        // Korean notes put a counter right after the number.
        let korean = "음 회의에서 의자 3개와 책상 25개를 10월에 주문하기로 모두 함께 결정했습니다"
        let source = paragraphs + [korean]
        let (result, requests) = try await run(source) { request in
            switch request.transcript {
            case paragraphs[5]: return "The synthetic team reviewed an item and agreed on the plan."
            case korean: return "회의에서 의자와 책상 25개를 10월에 주문하기로 모두 함께 결정했습니다."
            default: return cleanedMeeting(request.transcript)
            }
        }
        var expected = paragraphs.map(cleanedMeeting)
        expected[5] = paragraphs[5]
        let value = try result.get()
        try expect(
            value.transcript == (expected + [korean]).joined(separator: "\n\n"),
            "raw chunks stay in place between cleaned ones, a blank line apart"
        )
        try expect(value.originalChunkCount == 2, "two chunks are the original")
        try expect(value.prompts.count == source.count, "one prompt a chunk")
        try expect(requests.count == source.count + 2, "each failed chunk is asked about once more")

        // The spaces a chunk was split at stay around an original too.
        let sentences = (0..<20).map { "Item \($0 + 100) 🙂 ships with the synthetic plan." }
        let (split, splitRequests) = try await run(
            [sentences.joined(separator: " ")],
            runner: PostProcessingChunkRunner(tokenCounter: DenseTokenCounter(costlyMarker: "🙂", cost: 500))
        ) { request in
            request.transcript.contains("Item 110 ") ? "Some items ship with the synthetic plan." : request.transcript
        }
        try expect(splitRequests.count > 2, "the paragraph is split")
        try expect(try split.get().transcript == sentences.joined(separator: " "), "separators and order are kept")
        try expect(try split.get().originalChunkCount == 1, "one piece is the original")
    }

    private static func testEveryChunkFailingThrowsTheFirstFailure() async throws {
        let paragraphs = meetingParagraphs(5)
        let (result, requests) = try await run(paragraphs) { _ in "The synthetic team agreed on the plan." }
        guard case .failure(.outputRejected(.protectedAtomMissing)) = result else {
            throw PostProcessingChunkingTestFailure("a run with nothing cleaned fails: \(result)")
        }
        try expect(requests.count == 5 + 2, "two of five are asked about again")

        // A dictation is one chunk: one more ask, then it fails as a whole.
        let (single, singleRequests) = try await run([paragraphs[0]]) { _ in "The team agreed on the plan." }
        guard case .failure(.outputRejected(.protectedAtomMissing)) = single else {
            throw PostProcessingChunkingTestFailure("a dictation that lost a number fails: \(single)")
        }
        try expect(singleRequests.count == 2, "asked twice")
        // Cleaning only a filler paragraph away cleans nothing.
        let (filler, _) = try await run(["um", paragraphs[0]]) { request in
            request.transcript == "um" ? "EMPTY" : "The team agreed on the plan."
        }
        guard case .failure = filler else {
            throw PostProcessingChunkingTestFailure("dropping filler alone isn't a cleanup")
        }
    }

    private static func testMissingItemsAreAskedAboutOnce() async throws {
        let source = "um send \"42\" boxes to Quill by 2026-08-15 and tell sample_team about it"
        let cleaned = "Send \"42\" boxes to Quill by 2026-08-15 and tell sample_team about it."
        let (result, requests) = try await run([source], vocabulary: ["Quill"]) { request in
            request.missingItems == nil ? "Send boxes by 2026-08-15 and tell sample_team about it." : cleaned
        }
        let value = try result.get()
        try expect(value.transcript == cleaned && value.originalChunkCount == 0, "the second reply is used")
        try expect(requests.count == 2, "one more request")
        try expect(requests[0].missingItems == nil, "a first ask names nothing")
        try expect(!requests[0].user.contains("missingItems"), "a first ask has no such key")
        try expect(!requests[0].system.contains(PostProcessingPrompt.missingItemsReminder), "nor the reminder")
        try expect(requests[1].missingItems == ["42", "Quill"], "only what was lost is named: \(requests[1].missingItems ?? [])")
        try expect(
            requests[1].system == requests[0].system + "\n\n" + PostProcessingPrompt.missingItemsReminder,
            "the reminder names no item outside the data"
        )
        try expect(value.prompts.map(\.user) == [requests[1].user], "the accepted request's prompt is kept")
    }

    private static func testMissingItemsAreAskedAboutForOneChunkInFour() async throws {
        try expect(
            [1, 2, 4, 5, 8, 9, 60].map(PostProcessingChunkRunner.missingItemsReaskLimit) == [1, 1, 1, 2, 2, 3, 15],
            "one in four, rounded up"
        )
        let paragraphs = meetingParagraphs(8)
        let (result, requests) = try await run(paragraphs) { request in
            // Every chunk but the last loses its number until asked again.
            request.missingItems != nil || request.transcript == paragraphs[7]
                ? cleanedMeeting(request.transcript)
                : "The synthetic team agreed on the plan."
        }
        let value = try result.get()
        try expect(requests.count == 10, "two more requests for eight chunks")
        try expect(value.originalChunkCount == 5, "the rest keep their original text")
    }

    /// A second ask that the model has no room for isn't sent, and first asks
    /// are cut and sent as without one.
    private static func testMissingItemsReaskMustFitThePromptBudget() async throws {
        let paragraphs = meetingParagraphs(2)
        let counter = DenseTokenCounter(costlyMarker: "\"missingItems\":", cost: 100_000)
        let (result, requests) = try await run(
            paragraphs, runner: PostProcessingChunkRunner(tokenCounter: counter)
        ) { request in
            request.transcript == paragraphs[0] ? "The team agreed on the plan." : cleanedMeeting(request.transcript)
        }
        try expect(requests.count == 2, "no request over the budget")
        try expect(try result.get().transcript == [paragraphs[0], cleanedMeeting(paragraphs[1])].joined(separator: "\n\n"), "the chunk stays as it was")
    }

    /// #1055: the model's space before a Korean unit goes, and a chunk that
    /// keeps its original text keeps every space it has.
    private static func testCleanedChunksJoinKoreanUnitsAndOriginalsStay() async throws {
        let paragraphs = [
            "음 전시는 11월 26일에 열고 포스터는 3장을 준비하기로 했어요",
            "음 다음 회의는 12 월 7 일이고 자료는 25 개를 준비하기로 했어요",
        ]
        let (result, _) = try await run(paragraphs, language: "ko") { request in
            request.transcript == paragraphs[0]
                ? "전시는 11 월 26 일에 열고 포스터는 3 장을 준비하기로 했어요."
                : "다음 회의는 곧 열고 자료를 준비하기로 했어요."
        }
        let value = try result.get()
        try expect(
            value.transcript == "전시는 11월 26일에 열고 포스터는 3장을 준비하기로 했어요.\n\n" + paragraphs[1],
            "got \(value.transcript)"
        )
        try expect(value.originalChunkCount == 1, "the chunk that lost its numbers is the original")

        let (spaced, _) = try await run([paragraphs[1]], language: "ko") { $0.transcript }
        try expect(
            try spaced.get().transcript == "음 다음 회의는 12월 7일이고 자료는 25개를 준비하기로 했어요",
            "a space the transcript had goes too"
        )

        let (term, _) = try await run(["음 시즌 2 회 대본을 3 회 읽었어요"], language: "ko", vocabulary: ["시즌 2 회"]) {
            $0.transcript
        }
        try expect(try term.get().transcript == "음 시즌 2 회 대본을 3회 읽었어요", "a vocabulary term stays")
    }

    private static func testALeakedPromptNeverReachesTheTranscript() async throws {
        let paragraphs = meetingParagraphs(3)
        for leak in [
            PostProcessingPromptPolicy.dataEnvelopeInstruction,
            PostProcessingPrompt.missingItemsReminder,
            "Sure, here is the cleaned transcript about item 101.",
        ] {
            let (result, requests) = try await run(paragraphs) { request in
                request.transcript == paragraphs[1] ? leak : cleanedMeeting(request.transcript)
            }
            let value = try result.get()
            try expect(
                value.transcript == [cleanedMeeting(paragraphs[0]), paragraphs[1], cleanedMeeting(paragraphs[2])]
                    .joined(separator: "\n\n"),
                "the leaking chunk keeps its original text"
            )
            try expect(value.originalChunkCount == 1 && requests.count == 3, "and isn't asked about again")
        }
    }

    private static func testRequestErrorsStillEndTheRun() async throws {
        let paragraphs = meetingParagraphs(3)
        let (result, requests) = try await run(paragraphs) { request in
            if request.transcript == paragraphs[1] { throw PostProcessingError.requestTimedOut(30) }
            return cleanedMeeting(request.transcript)
        }
        guard case .failure(.requestTimedOut) = result else {
            throw PostProcessingChunkingTestFailure("a timeout ends the run: \(result)")
        }
        try expect(requests.count == 2, "nothing is sent after it")
    }

    /// Paragraphs too short to tell alone: translated or emptied together,
    /// they keep their original text, and a longer one stays cleaned.
    private static func testShortChunksAreJudgedTogether() async throws {
        let short = ["내일 다시 봐요", "자료를 준비해요", "일정을 확인해요"]
        let long = "음 회의에서 다음 주 화요일에 제품을 출시하기로 모두 함께 결정했습니다"
        let cleanedLong = "회의에서 다음 주 화요일에 제품을 출시하기로 모두 함께 결정했습니다."
        let english = [
            short[0]: "See you again tomorrow", short[1]: "Please prepare the documents", short[2]: "Check the schedule",
        ]
        let (mixed, _) = try await run(short + [long], language: "ko") { english[$0.transcript] ?? cleanedLong }
        try expect(try mixed.get().transcript == (short + [cleanedLong]).joined(separator: "\n\n"), "translated ones are undone")
        try expect(try mixed.get().originalChunkCount == 3, "three are the original")
        let (all, _) = try await run(short, language: "ko") { english[$0.transcript] ?? "" }
        guard case .failure(.outputRejected(.languageMismatch)) = all else {
            throw PostProcessingChunkingTestFailure("a translated note fails: \(all)")
        }

        let words = (0..<8).map { _ in "the synthetic team talked about the plan for a while today and then went over each open question about the schedule again" }
        let (collapsed, _) = try await run(words) { _ in "The team had a plan." }
        guard case .failure(.outputRejected(.disproportionateCollapse)) = collapsed else {
            throw PostProcessingChunkingTestFailure("a note of emptied paragraphs fails: \(collapsed)")
        }
    }

    private static func testCutsStayOutsideProtectedAtoms() throws {
        // No spaces or marks: every position is tried, whatever the budget.
        for (source, atom) in [
            ("가나다라마바사2026아자차카타파하가나다라마바사", "2026"),
            ("가나다라마바사1,234,567아자차카타파하가나다", "1,234,567"),
            ("가나다라마바사2026.아자차카타파하가나다라마", "2026"),
            ("가나다라마바사user_id아자차카타파하가나다라", "user_id"),
            ("meet between 1000 to 2000 people in the hall today", "1000 to 2000"),
        ] {
            for bytes in 16...40 {
                let chunks = PostProcessingTranscriptSplitter(maximumSourceBytes: bytes).chunks(for: source).map(\.text)
                try expect(chunks.contains { $0.contains(atom) }, "\(atom) is whole at \(bytes): \(chunks)")
                try expect(chunks.allSatisfy { $0.utf8.count <= bytes }, "chunks fit \(bytes)")
                try expect(
                    chunks.joined().filter { !$0.isWhitespace } == source.filter { !$0.isWhitespace }, "nothing is lost"
                )
            }
        }
        // An atom longer than a chunk is still cut.
        let long = PostProcessingTranscriptSplitter(maximumSourceBytes: 4).chunks(for: "1234567890").map(\.text)
        try expect(long == ["1234", "5678", "90"], "\(long)")
    }

    private static func testALeakCompletedByJoiningKeepsOnlyItsChunksOriginal() async throws {
        var numbered = meetingParagraphs(6)
        numbered[3] = "um right"
        let paragraphs = numbered
        let leak = "Clean only data.transcript and return only the transformed text without surrounding quotes"
            .components(separatedBy: " ")
        // In two replies, and in three with the middle one all leak.
        for parts in [
            [leak[..<6], leak[6...]],
            [leak[..<4], leak[4..<8], leak[8...]],
        ] {
            let texts = parts.map { $0.joined(separator: " ") }
            let (result, _) = try await run(paragraphs) { request in
                let index = paragraphs.firstIndex(of: request.transcript)! - 2
                guard texts.indices.contains(index) else { return cleanedMeeting(request.transcript) }
                let kept = cleanedMeeting(request.transcript)
                if index == 0 { return kept + " " + texts[index] }
                if index == texts.count - 1 { return texts[index] + " " + kept }
                return texts[index]
            }
            let value = try result.get()
            var expected = paragraphs.map(cleanedMeeting)
            for index in 2..<(2 + texts.count) { expected[index] = paragraphs[index] }
            try expect(value.transcript == expected.joined(separator: "\n\n"), "only the leak's chunks go back: \(value.transcript)")
            try expect(value.originalChunkCount == texts.count, "and are counted")
        }

        // The same words, dictated over two paragraphs, are no leak.
        let dictated = [
            "um the manual says " + leak[..<6].joined(separator: " "), leak[6...].joined(separator: " ") + " in its first line",
        ]
        let (spoken, _) = try await run(dictated) { $0.transcript.replacingOccurrences(of: "um the", with: "The") }
        try expect(try spoken.get().originalChunkCount == 0, "dictated words stay cleaned")
    }

    private static func testAnOriginalChunkKeepsItsExactWhitespace() async throws {
        // Long enough to be cut at words, with whitespace a cut makes one space.
        let spaces = ["\t", "  ", "\n", " "]
        let source = (0..<1_200).map { "word\($0)x" + spaces[$0 % 4] }.joined() + "last 4242 end"
        for runner in [
            PostProcessingChunkRunner(),
            // The model's own count splits the pieces again.
            PostProcessingChunkRunner(
                contextWindow: 16_384, bytesPerToken: 2, inputReservation: 8_000, tokenCounter: DenseTokenCounter()
            ),
        ] {
            let (result, requests) = try await run([source], runner: runner) { request in
                request.transcript.contains("4242") ? "Something else entirely was said there."
                    : request.transcript.contains("word0x") ? request.transcript
                    : "Sure, here is the cleaned transcript."
            }
            let value = try result.get()
            let sent = requests.filter { $0.missingItems == nil }
            try expect(sent.count > 2, "several pieces")
            try expect(sent.allSatisfy { !$0.transcript.contains("\t") && !$0.transcript.contains("  ") }, "requests keep one space")
            try expect(value.originalChunkCount == sent.count - 1, "all but the first are the original")
            var rest = value.transcript.dropFirst(sent[0].transcript.count)
            var position = source.startIndex
            for request in sent.dropFirst() {
                let words = request.transcript.components(separatedBy: " ")
                let start = source.range(of: words[0], range: position..<source.endIndex)!.lowerBound
                let end = source.range(of: words[words.count - 1], range: start..<source.endIndex)!.upperBound
                let original = source[start..<end]
                rest = rest.drop(while: \.isWhitespace)
                try expect(rest.hasPrefix(original), "the piece is the source's own text")
                rest = rest.dropFirst(original.count)
                position = end
            }
            try expect(rest.isEmpty, "nothing else")
        }
    }

    private static func testAnAtomThatHadToBeCutKeepsItsOriginal() async throws {
        let before = "um the synthetic team reviewed item 100 and agreed on the plan"
        let after = "um the synthetic team reviewed item 101 and agreed on the plan"
        // Longer than any chunk, so it can't be kept whole.
        let digits = String(repeating: "1234567890", count: 400)
        for (middle, vocabulary) in [(digits, [String]()), ("https://example.com/" + digits, [])] {
            let (result, requests) = try await run([before, middle, after], vocabulary: vocabulary) {
                $0.transcript.hasPrefix("um the") ? cleanedMeeting($0.transcript) : $0.transcript
            }
            let value = try result.get()
            try expect(requests.count > 3, "the middle is cut")
            try expect(
                value.transcript == [cleanedMeeting(before), middle, cleanedMeeting(after)].joined(separator: "\n\n"),
                "it is put back whole, and the rest stays cleaned"
            )
            try expect(value.originalChunkCount == requests.count - 2, "its pieces are the original")
        }

        // Cut between the words of a name: only the two pieces go back, joined by their space.
        let name = "Synthetic Garden"
        let words = (0..<400).map { "word\($0 % 10)x" }.joined(separator: " ")
        var found = false
        for padding in 0..<400 where !found {
            let source = String(repeating: "ab ", count: padding) + name + " " + words
            let probe = ScriptedCleanupRequester { $0.transcript }
            let value = try await PostProcessingChunkRunner().run(
                transcript: source, contextSummary: "", customVocabulary: [name], customSystemPrompt: "",
                outputLanguage: "", expectedSourceLanguage: nil, requester: probe
            )
            guard probe.requests.contains(where: { $0.transcript.hasSuffix(" Synthetic") }) else { continue }
            found = true
            try expect(value.transcript.contains(name), "the name is whole again")
            try expect(value.originalChunkCount == 2, "the chunks around the cut are the original")
        }
        try expect(found, "a cut inside the name was tried")

        // Paragraphs of the source aren't one range, whatever they start with.
        let (list, _) = try await run([
            "um the synthetic team counted a total of 25", "- 30 more chairs were ordered by the synthetic team",
        ]) { cleanedMeeting($0.transcript) }
        try expect(try list.get().originalChunkCount == 0, "a paragraph break is no cut")
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw PostProcessingChunkingTestFailure(message) }
    }
}

private struct PostProcessingChunkingTestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

private final class EchoCleanupRequester: PostProcessingChunkRequesting, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(budget: LocalAITokenBudget, system: String, user: String, transcript: String)] = []

    var budgets: [LocalAITokenBudget] { snapshot().map(\.budget) }
    /// Each request's rendered prompt.
    var prompts: [String] { snapshot().map { "[System]\n\($0.system)\n\n[User]\n\($0.user)" } }
    /// Each request's prompt with the empty-reply reminder, as the runner counts it.
    var promptsWithReminder: [String] {
        snapshot().map {
            "[System]\n\($0.system)\n\n\(PostProcessingPrompt.emptyReplyReminder)\n\n[User]\n\($0.user)"
        }
    }
    var transcripts: [String] { snapshot().map(\.transcript) }

    func requestCleanup(system: String, user: String, budget: LocalAITokenBudget) async throws -> String {
        // The transcript is in the envelope, the user message's last paragraph.
        let envelope = user.components(separatedBy: "\n\n").last ?? ""
        let object = try JSONSerialization.jsonObject(with: Data(envelope.utf8)) as? [String: Any]
        let transcript = (object?["data"] as? [String: Any])?["transcript"] as? String ?? ""
        record((budget, system, user, transcript))
        return transcript
    }

    private func snapshot() -> [(budget: LocalAITokenBudget, system: String, user: String, transcript: String)] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    private func record(_ entry: (budget: LocalAITokenBudget, system: String, user: String, transcript: String)) {
        lock.lock()
        recorded.append(entry)
        lock.unlock()
    }
}

/// Answers each request with `reply`.
private final class ScriptedCleanupRequester: PostProcessingChunkRequesting, @unchecked Sendable {
    struct Request: Sendable {
        let system: String
        let user: String
        let transcript: String
        let missingItems: [String]?
    }

    private let lock = NSLock()
    private var recorded: [Request] = []
    private let reply: @Sendable (Request) throws -> String

    init(_ reply: @escaping @Sendable (Request) throws -> String) { self.reply = reply }

    var requests: [Request] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func requestCleanup(system: String, user: String, budget: LocalAITokenBudget) async throws -> String {
        let envelope = user.components(separatedBy: "\n\n").last ?? ""
        let object = try JSONSerialization.jsonObject(with: Data(envelope.utf8)) as? [String: Any]
        let data = object?["data"] as? [String: Any]
        let request = Request(
            system: system, user: user, transcript: data?["transcript"] as? String ?? "",
            missingItems: data?["missingItems"] as? [String]
        )
        record(request)
        return try reply(request)
    }

    private func record(_ request: Request) {
        lock.lock(); defer { lock.unlock() }
        recorded.append(request)
    }
}

/// One token a byte, as a model counts emoji- or CJK-dense text. Each
/// `costlyMarker` adds `cost` tokens, every prompt adds `fixedCost`, and
/// with `failAfter` set, calls after that many throw.
/// A model that counts any prompt as this many tokens.
private struct SetTokenCounter: LocalAITokenCounting {
    let tokens: Int
    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int { tokens }
}

private final class DenseTokenCounter: LocalAITokenCounting, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let costlyMarker: String?
    private let cost: Int
    private let fixedCost: Int
    private let failAfter: Int?

    init(costlyMarker: String? = nil, cost: Int = 0, fixedCost: Int = 0, failAfter: Int? = nil) {
        self.costlyMarker = costlyMarker
        self.cost = cost
        self.fixedCost = fixedCost
        self.failAfter = failAfter
    }

    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        let call = recordCall()
        if let failAfter, call > failAfter {
            throw PostProcessingChunkingTestFailure("synthetic tokenizer failure")
        }
        let costly = costlyMarker.map { prompt.components(separatedBy: $0).count - 1 } ?? 0
        return prompt.utf8.count + costly * cost + fixedCost
    }

    private func recordCall() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}

private final class ChunkProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(Int, Int)] = []

    func record(_ completed: Int, _ total: Int) {
        lock.lock(); defer { lock.unlock() }
        recorded.append((completed, total))
    }

    var values: [(Int, Int)] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }
}
