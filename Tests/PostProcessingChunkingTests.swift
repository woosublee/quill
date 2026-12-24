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

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw PostProcessingChunkingTestFailure(message) }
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
