import Foundation

public enum PostProcessingError: Error, Equatable, Sendable {
    case requestFailed(statusCode: Int, providerCode: String?)
    case rateLimited(model: String, retryAfter: TimeInterval)
    case invalidResponse(String)
    case invalidInput(String)
    case contextBudgetExceeded
    case emptyOutput
    case requestTimedOut(TimeInterval, modelID: String? = nil)
    case suspectedInstructionExecution
    case outputRejected(AIValidationFailure)
}

public enum PostProcessingReplySanitizer {
    /// Trims the reply, removes one pair of surrounding quotes, and turns the
    /// prompt's EMPTY sentinel into an empty string.
    public static func postProcessedTranscript(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return "" }

        if result.hasPrefix("\"") && result.hasSuffix("\"") && result.count > 1 {
            result.removeFirst()
            result.removeLast()
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if result == "EMPTY" {
            return ""
        }

        return result
    }
}

/// The system and user message sent for one chunk.
public struct PostProcessingPromptPair: Equatable, Sendable {
    public let system: String
    public let user: String

    public init(system: String, user: String) {
        self.system = system
        self.user = user
    }
}

/// The checked transcript and the prompt of each chunk's last request.
public struct PostProcessingChunkResult: Equatable, Sendable {
    public let transcript: String
    public let prompts: [PostProcessingPromptPair]
    /// How many chunks kept their original text because their cleanup didn't
    /// pass its checks. The rest of the transcript is cleaned.
    public let originalChunkCount: Int

    public init(transcript: String, prompts: [PostProcessingPromptPair], originalChunkCount: Int = 0) {
        self.transcript = transcript
        self.prompts = prompts
        self.originalChunkCount = originalChunkCount
    }
}

/// Sends one chunk's cleanup prompt to a model. Each app keeps its own
/// requests, response format, and reasoning-tag stripping, and chooses the
/// response room from `budget` (a local model) or its model settings.
public protocol PostProcessingChunkRequesting: Sendable {
    /// The reply text with any reasoning tags removed.
    func requestCleanup(
        system: String,
        user: String,
        budget: LocalAITokenBudget
    ) async throws -> String
}

private struct PostProcessingByteTokenCounter: LocalAITokenCounting {
    let bytesPerToken: Int

    func tokenCount(forRenderedChatPrompt prompt: String) async throws -> Int {
        (prompt.utf8.count + bytesPerToken - 1) / bytesPerToken
    }
}

/// Splits a transcript into chunks that fit, cleans each one, and checks its
/// reply. A long chunk that comes back empty, or one that lost numbers or
/// names, is asked about once more. A chunk that still fails keeps its
/// original text; the run fails only when no chunk could be cleaned, or when
/// a request does. The model calls go through `PostProcessingChunkRequesting`.
public struct PostProcessingChunkRunner: Sendable {
    private let contextWindow: Int
    private let bytesPerToken: Int
    private let inputReservation: Int
    private let instructionExecutionGuardEnabled: Bool
    private let tokenCounter: (any LocalAITokenCounting)?
    private let modelWindow: Int?
    private let modelTokenCounter: (any LocalAITokenCounting)?

    /// What every cloud model Quill offers reads at least.
    public static let cloudModelWindow = 131_072
    /// The transcript room, in tokens, kept while the model's window has it.
    static let minimumSourceRoom = 2_048

    /// The defaults are the Mac's: a 16,384-token window counted one token a
    /// byte, and an 8,000-token input reservation (6,144 response tokens).
    ///
    /// `tokenCounter` is the model's own tokenizer, for a model whose real
    /// count can be denser than `bytesPerToken` (#162). Chunks are still cut
    /// by bytes first; then each chunk's rendered prompt is counted, and a
    /// chunk that doesn't fit the window minus the response room is split
    /// again and rechecked. Without one, chunks are cut by bytes only.
    ///
    /// `modelWindow` is what the model really reads, and `modelTokenCounter`
    /// its own count of a prompt (nil counts bytes). They are used only when
    /// the careful count leaves less than `minimumSourceRoom`, so a long
    /// vocabulary or system prompt doesn't turn cleanup off (#1003).
    public init(
        contextWindow: Int = 16_384,
        bytesPerToken: Int = 1,
        inputReservation: Int = 8_000,
        instructionExecutionGuardEnabled: Bool = true,
        tokenCounter: (any LocalAITokenCounting)? = nil,
        modelWindow: Int? = nil,
        modelTokenCounter: (any LocalAITokenCounting)? = nil
    ) {
        self.modelWindow = modelWindow
        self.modelTokenCounter = modelTokenCounter
        self.contextWindow = contextWindow
        self.bytesPerToken = max(bytesPerToken, 1)
        self.inputReservation = inputReservation
        self.instructionExecutionGuardEnabled = instructionExecutionGuardEnabled
        self.tokenCounter = tokenCounter
    }

    /// The room a chunk has beside the fixed prompt: counted carefully, then,
    /// when that leaves too little, by what the model really reads. A counter
    /// that throws leaves the careful count.
    private func budget(for fixedPrompt: String) async throws -> LocalAITokenBudget? {
        let bytes = PostProcessingByteTokenCounter(bytesPerToken: bytesPerToken)
        let role = LocalAITokenBudgetRole.postProcessing(inputReservation: inputReservation)
        let careful = try await LocalAITokenBudgeter(contextWindow: contextWindow, tokenCounter: bytes)
            .budget(forRenderedChatPrompt: fixedPrompt, role: role)
        guard let modelWindow, (careful?.sourceTokenLimit ?? 0) < Self.minimumSourceRoom else {
            return careful
        }
        let real: LocalAITokenBudget?
        do {
            real = try await LocalAITokenBudgeter(contextWindow: modelWindow, tokenCounter: modelTokenCounter ?? bytes)
                .budget(forRenderedChatPrompt: fixedPrompt, role: role)
        } catch {
            // A cancelled request throws its own error, not CancellationError.
            try Task.checkCancellation()
            return careful
        }
        guard let real, real.sourceTokenLimit > (careful?.sourceTokenLimit ?? 0) else { return careful }
        return LocalAITokenBudget(
            sourceTokenLimit: min(real.sourceTokenLimit, Self.minimumSourceRoom),
            maxCompletionTokens: real.maxCompletionTokens
        )
    }

    /// `progress` reports chunks done out of the chunk count: 0 of N once
    /// the transcript is split, then after each chunk (#697). A re-asked
    /// chunk counts once.
    public func run(
        transcript: String,
        contextSummary: String,
        customVocabulary: [String],
        customSystemPrompt: String,
        outputLanguage: String,
        expectedSourceLanguage: String?,
        requester: any PostProcessingChunkRequesting,
        progress: (@Sendable (_ completed: Int, _ total: Int) -> Void)? = nil
    ) async throws -> PostProcessingChunkResult {
        let inputs = PromptInputs(
            contextSummary: contextSummary,
            customVocabulary: customVocabulary,
            customSystemPrompt: customSystemPrompt,
            outputLanguage: outputLanguage,
            cleanupMode: TranscriptCleanupMode.resolve(for: transcript),
            expectedSourceLanguage: expectedSourceLanguage,
            automaticOutputLanguage: AIOutputLanguageValidator.isAutomaticOutputLanguage(
                outputLanguage
            ),
            vocabulary: CustomVocabularyParser.parseEntries(customVocabulary)
        )
        let staticPrompt = try PostProcessingPromptPair(
            system: PostProcessingPrompt.systemPrompt(
                customSystemPrompt: customSystemPrompt,
                outputLanguage: outputLanguage,
                cleanupMode: inputs.cleanupMode,
                dictationLanguageCode: expectedSourceLanguage
            ),
            user: PostProcessingPrompt.userMessage(
                transcript: "",
                contextSummary: contextSummary,
                vocabulary: customVocabulary
            )
        )
        guard let budget = try await budget(for: Self.rendered(staticPrompt)) else {
            throw PostProcessingError.contextBudgetExceeded
        }

        // JSON escaping can double an ASCII character (for example, `"` or
        // `\\`). Reserve half of the byte-derived source budget so the encoded
        // envelope remains within the measured context window.
        let maximumSourceBytes = max(1, budget.sourceTokenLimit * bytesPerToken / 2)
        let byteTexts = PostProcessingTranscriptSplitter(
            maximumSourceBytes: maximumSourceBytes
        ).chunks(for: transcript).map(\.text)
        let byteChunks = zip(byteTexts, Self.passages(of: byteTexts, in: transcript)).map { text, passage in
            // Byte-cut chunks are joined by a blank line, as before #162.
            PlannedChunk(
                text: text,
                original: passage.text,
                separatorBefore: "\n\n",
                originalSeparatorBefore: passage.separatorBefore
            )
        }
        guard !byteChunks.isEmpty else {
            throw PostProcessingError.invalidInput("Transcript must not be empty")
        }

        var chunks = byteChunks
        if let tokenCounter,
           let counted = try await countedChunks(
               byteChunks,
               tokenCounter: tokenCounter,
               inputs: inputs
           ) {
            chunks = counted
        }

        progress?(0, chunks.count)
        var cleaned: [CleanedChunk] = []
        // At most one extra request per run: a long, non-filler chunk that
        // comes back empty or EMPTY is re-asked once with the same model.
        var emptyReplyReaskAvailable = true
        var missingItemsReasksLeft = Self.missingItemsReaskLimit(chunkCount: chunks.count)
        for (index, chunk) in chunks.enumerated() {
            var prompt = try inputs.promptPair(for: chunk.text)
            var reply = try await processChunk(
                chunk.text, prompt: prompt, inputs: inputs, budget: budget, requester: requester
            )
            if case .rejected(.emptyOutput, _) = reply,
               emptyReplyReaskAvailable,
               PostProcessingOutputValidator.shouldReaskAfterEmptyReply(source: chunk.text) {
                emptyReplyReaskAvailable = false
                prompt = try inputs.promptPair(for: chunk.text, reminder: .emptyReply)
                reply = try await processChunk(
                    chunk.text, prompt: prompt, inputs: inputs, budget: budget, requester: requester
                )
            } else if case .rejected(_, let missingItems) = reply,
                      !missingItems.isEmpty,
                      missingItemsReasksLeft > 0 {
                let reaskPrompt = try inputs.promptPair(for: chunk.text, reminder: .missingItems(missingItems))
                if try await reaskFits(reaskPrompt, beside: staticPrompt, budget: budget) {
                    missingItemsReasksLeft -= 1
                    prompt = reaskPrompt
                    let second = try await processChunk(
                        chunk.text, prompt: prompt, inputs: inputs, budget: budget, requester: requester
                    )
                    // A second failure leaves the first one as the reason.
                    if case .accepted = second { reply = second }
                }
            }
            cleaned.append(CleanedChunk(source: chunk, reply: reply, prompt: prompt))
            progress?(index + 1, chunks.count)
        }

        if cleaned.count == 1 {
            try checkOnlyChunk(cleaned[0], transcript: transcript, inputs: inputs)
        } else {
            keepOriginalsOfShortChunksThatFailTogether(&cleaned, inputs: inputs)
            keepOriginalsAroundJoinedLeaks(&cleaned, inputs: inputs)
            keepOriginalsAroundBrokenAtoms(&cleaned, inputs: inputs)
        }

        // Nothing was cleaned: the first failure is the run's.
        if !cleaned.contains(where: { $0.acceptedText?.isEmpty == false }),
           let failure = cleaned.lazy.compactMap(\.failure).first {
            throw failure
        }
        return PostProcessingChunkResult(
            transcript: Self.joined(cleaned),
            prompts: cleaned.map(\.prompt),
            originalChunkCount: cleaned.filter { $0.failure != nil }.count
        )
    }

    /// How many chunks of a run may be asked about again for missing items:
    /// one in four, rounded up. A run then sends at most about a quarter more
    /// requests, so a long one on a local model can't double in time, and a
    /// single chunk still gets its second ask.
    public static func missingItemsReaskLimit(chunkCount: Int) -> Int {
        (chunkCount + 3) / 4
    }

    /// Joins the chunks in order, each cleaned or original.
    private static func joined(_ chunks: [CleanedChunk]) -> String {
        var transcript = ""
        // The separator since the last kept chunk; a dropped chunk's blank
        // line is kept over a sentence space.
        var pendingSeparator = ""
        for (index, chunk) in chunks.enumerated() {
            if index > 0 {
                pendingSeparator = strongerSeparator(pendingSeparator, chunk.separatorBefore)
            }
            guard !chunk.text.isEmpty else { continue }
            if !transcript.isEmpty { transcript += pendingSeparator }
            transcript += chunk.text
            pendingSeparator = ""
        }
        return transcript
    }

    /// A transcript of one chunk is also checked against the language it was
    /// spoken in, which a chunk alone may be too short to tell.
    private func checkOnlyChunk(
        _ chunk: CleanedChunk,
        transcript: String,
        inputs: PromptInputs
    ) throws {
        guard let text = chunk.acceptedText else { return }
        switch PostProcessingOutputValidator().validate(
            source: transcript,
            output: text,
            outputLanguage: inputs.outputLanguage,
            expectedSourceLanguage: inputs.expectedSourceLanguage,
            vocabulary: inputs.vocabulary.terms,
            correctionHeardForms: inputs.vocabulary.outputCheckExemptHeardForms
        ) {
        case .success:
            return
        case .failure(let failure):
            throw Self.error(for: failure)
        }
    }

    /// A chunk can be too short to tell its language or a collapse by itself,
    /// so a note of short paragraphs could be translated or emptied unseen.
    /// Those chunks are judged together, and all of them keep their original
    /// text when they fail. Chunks judged on their own aren't touched.
    private func keepOriginalsOfShortChunksThatFailTogether(
        _ chunks: inout [CleanedChunk],
        inputs: PromptInputs
    ) {
        func texts(_ indices: [Int]) -> (source: String, output: String) {
            (
                indices.map { chunks[$0].source.text }.joined(separator: "\n\n"),
                indices.map { chunks[$0].text }.joined(separator: "\n\n")
            )
        }
        func accepted(where isUnjudged: (String) -> Bool) -> [Int] {
            chunks.indices.filter {
                chunks[$0].acceptedText?.isEmpty == false && isUnjudged(chunks[$0].source.text)
            }
        }

        if inputs.automaticOutputLanguage, let expected = inputs.expectedSourceLanguage {
            let unjudged = accepted { inputs.expectedLanguage(for: $0) == nil }
            let (source, output) = texts(unjudged)
            let validator = AIOutputLanguageValidator(
                outputLanguage: inputs.outputLanguage,
                expectedSourceLanguage: expected
            )
            // Only a language the cleanup changed counts, not one spoken.
            if !unjudged.isEmpty,
               validator.validate(generatedProse: source) == .accepted,
               validator.validate(generatedProse: output) == .mismatch {
                for index in unjudged { chunks[index].reject(.languageMismatch) }
            }
        }

        let short = accepted { !PostProcessingOutputValidator.isLongEnoughToJudgeCollapse($0) }
        let (source, output) = texts(short)
        if PostProcessingOutputValidator.isDisproportionatelyCollapsed(source: source, output: output) {
            for index in short { chunks[index].reject(.disproportionateCollapse) }
        }
    }

    /// Replies can each hold a part of a copied instruction too short to tell,
    /// and complete it where they are joined. The chunks it runs over keep
    /// their original text.
    private func keepOriginalsAroundJoinedLeaks(
        _ chunks: inout [CleanedChunk],
        inputs: PromptInputs
    ) {
        // Putting some chunks back changes what their neighbors join to.
        var changed = true
        while changed {
            changed = false
            for last in chunks.indices.dropFirst() {
                // Short replies between two others can lie inside one leak.
                var wordsBetween = 0
                for first in (0..<last).reversed() {
                    if leaks(chunks[first...last], inputs: inputs) {
                        for index in first...last where chunks[index].failure == nil {
                            chunks[index].reject(.promptLeak)
                        }
                        changed = true
                        break
                    }
                    wordsBetween += PostProcessingOutputValidator.plainWordCount(chunks[first].text)
                    if wordsBetween >= PostProcessingOutputValidator.longestLeakWordCount { break }
                }
            }
        }
    }

    private func leaks(_ chunks: ArraySlice<CleanedChunk>, inputs: PromptInputs) -> Bool {
        guard chunks.contains(where: { $0.acceptedText?.isEmpty == false }) else { return false }
        let output = Self.joined(Array(chunks))
        let source = chunks.map(\.source.text).joined(separator: "\n\n")
        return PostProcessingOutputValidator.containsPostProcessingPromptLeak(output: output, source: source)
            || PostProcessingOutputValidator.copiesPromptPassage(
                output: output,
                source: source,
                promptParts: chunks.flatMap { inputs.copyCheckedParts(for: $0.source.text) }
            )
    }

    /// A number, URL, or name that had to be cut lies in no chunk whole, so no
    /// chunk's check sees it break. When the joined chunks around a cut no
    /// longer have it, they keep their original text, joined as they were.
    private func keepOriginalsAroundBrokenAtoms(
        _ chunks: inout [CleanedChunk],
        inputs: PromptInputs
    ) {
        var source = ""
        var ranges: [Range<Int>] = []
        for (index, chunk) in chunks.enumerated() {
            if index > 0 { source += chunk.source.originalSeparatorBefore }
            let start = source.utf16.count
            source += chunk.source.text
            ranges.append(start..<source.utf16.count)
        }
        var broken = ProtectedAtomScanner.ranges(in: source, vocabulary: inputs.vocabulary.terms)
            .compactMap { atom -> (text: String, chunks: ClosedRange<Int>)? in
                let end = atom.location + atom.length
                guard let first = ranges.firstIndex(where: { $0.upperBound > atom.location }),
                      let last = ranges.lastIndex(where: { $0.lowerBound < end }),
                      first < last,
                      // The source's own paragraphs were never one atom.
                      !chunks[(first + 1)...last].contains(where: {
                          $0.source.originalSeparatorBefore.filter(\.isNewline).count > 1
                      }) else { return nil }
                return ((source as NSString).substring(with: atom), first...last)
            }

        // Putting one pair back can break an atom at the next cut.
        var changed = true
        while changed {
            changed = false
            broken.removeAll { atom in
                guard !isKept(atom.text, across: chunks[atom.chunks], inputs: inputs) else { return false }
                for index in atom.chunks {
                    chunks[index].reject(.protectedAtomMissing)
                    if index > atom.chunks.lowerBound { chunks[index].keepsOriginalSeparator = true }
                }
                changed = true
                return true
            }
        }
    }

    private func isKept(_ atom: String, across chunks: ArraySlice<CleanedChunk>, inputs: PromptInputs) -> Bool {
        let joined = Self.joined(Array(chunks))
        func count(in text: String) -> Int { text.components(separatedBy: atom).count - 1 }
        // The same number whole in one of the chunks isn't the one cut.
        if chunks.contains(where: { $0.source.text.contains(atom) }) {
            return count(in: joined) > chunks.reduce(0) { $0 + count(in: $1.text) }
        }
        return ProtectedAtomScanner.missingAtoms(
            from: atom,
            in: joined,
            vocabulary: inputs.vocabulary.terms,
            exempting: Set(inputs.vocabulary.outputCheckExemptHeardForms.map { $0.lowercased() })
        ).isEmpty
    }

    /// Whether a second ask fits the room the chunk was cut for, which is
    /// what the fixed prompt left, and the model's own count when there is
    /// one. A chunk whose second ask doesn't fit isn't asked again.
    private func reaskFits(
        _ prompt: PostProcessingPromptPair,
        beside staticPrompt: PostProcessingPromptPair,
        budget: LocalAITokenBudget
    ) async throws -> Bool {
        let addedBytes = Self.rendered(prompt).utf8.count - Self.rendered(staticPrompt).utf8.count
        guard addedBytes <= budget.sourceTokenLimit * bytesPerToken else { return false }
        guard let tokenCounter else { return true }
        let budgeter = LocalAITokenBudgeter(contextWindow: contextWindow, tokenCounter: tokenCounter)
        return try await countedFit(prompt, budgeter: budgeter) ?? true
    }

    private static func error(for failure: AIValidationFailure) -> PostProcessingError {
        failure == .nonFillerEmpty ? .emptyOutput : .outputRejected(failure)
    }

    /// A reply after its checks.
    private enum ChunkReply {
        /// Empty for a chunk of only filler.
        case accepted(String)
        /// `missingItems` is what the reply lost, when that is why it failed.
        case rejected(PostProcessingError, missingItems: [String])
    }

    private struct CleanedChunk {
        let source: PlannedChunk
        private(set) var reply: ChunkReply
        let prompt: PostProcessingPromptPair
        /// Joined to the chunk before as in the transcript.
        var keepsOriginalSeparator = false

        init(source: PlannedChunk, reply: ChunkReply, prompt: PostProcessingPromptPair) {
            self.source = source
            self.reply = reply
            self.prompt = prompt
        }

        var separatorBefore: String {
            keepsOriginalSeparator ? source.originalSeparatorBefore : source.separatorBefore
        }

        var acceptedText: String? {
            if case .accepted(let text) = reply { return text }
            return nil
        }

        var failure: PostProcessingError? {
            if case .rejected(let error, _) = reply { return error }
            return nil
        }

        /// The cleaned text, or the original when the cleanup failed.
        var text: String { acceptedText ?? source.original }

        mutating func reject(_ failure: AIValidationFailure) {
            reply = .rejected(.outputRejected(failure), missingItems: [])
        }
    }

    /// Why a chunk is asked about again.
    private enum Reminder {
        case emptyReply
        case missingItems([String])
    }

    /// One chunk to clean and the text that separated it from the one before.
    private struct PlannedChunk {
        /// What is sent. Splitting at words leaves one space between them.
        let text: String
        /// The same passage as the transcript has it, line breaks and all.
        let original: String
        let separatorBefore: String
        /// What the transcript has there: nothing where a word was cut.
        let originalSeparatorBefore: String
    }

    /// What every chunk's prompt is built from. `promptPair` is the one place
    /// a chunk's prompt is assembled, for both the counted check and the
    /// request, so the two can't drift apart.
    private struct PromptInputs {
        let contextSummary: String
        let customVocabulary: [String]
        let customSystemPrompt: String
        let outputLanguage: String
        let cleanupMode: TranscriptCleanupMode
        let expectedSourceLanguage: String?
        let automaticOutputLanguage: Bool
        let vocabulary: ParsedVocabulary

        /// The language a chunk's output is checked against.
        func expectedLanguage(for chunk: String) -> String? {
            automaticOutputLanguage
                ? AIOutputLanguageValidator.inferredSourceLanguage(for: chunk)
                : expectedSourceLanguage
        }

        /// What a reply must not copy: Quill's own instructions in this
        /// request, and the screen context.
        func copyCheckedParts(for chunk: String) -> [String] {
            PostProcessingPrompt.appInstructions(
                customSystemPrompt: customSystemPrompt,
                outputLanguage: outputLanguage,
                cleanupMode: cleanupMode,
                dictationLanguageCode: expectedLanguage(for: chunk) ?? expectedSourceLanguage
            ) + [contextSummary]
        }

        func promptPair(
            for chunk: String,
            reminder: Reminder? = nil
        ) throws -> PostProcessingPromptPair {
            // A chunk too short to recognize falls back to the whole
            // transcript's language.
            let baseSystemPrompt = PostProcessingPrompt.systemPrompt(
                customSystemPrompt: customSystemPrompt,
                outputLanguage: outputLanguage,
                cleanupMode: cleanupMode,
                dictationLanguageCode: expectedLanguage(for: chunk) ?? expectedSourceLanguage
            )
            let systemPrompt: String
            var missingItems: [String] = []
            switch reminder {
            case nil:
                systemPrompt = baseSystemPrompt
            case .emptyReply:
                systemPrompt = baseSystemPrompt + "\n\n" + PostProcessingPrompt.emptyReplyReminder
            case .missingItems(let items):
                systemPrompt = baseSystemPrompt + "\n\n" + PostProcessingPrompt.missingItemsReminder
                missingItems = items
            }
            let userMessage = try PostProcessingPrompt.userMessage(
                transcript: chunk,
                contextSummary: contextSummary,
                vocabulary: customVocabulary,
                missingItems: missingItems
            )
            return PostProcessingPromptPair(system: systemPrompt, user: userMessage)
        }
    }

    private static func rendered(_ prompt: PostProcessingPromptPair) -> String {
        "[System]\n\(prompt.system)\n\n[User]\n\(prompt.user)"
    }

    /// The separator with more line breaks, or `next` on a tie.
    private static func strongerSeparator(_ current: String, _ next: String) -> String {
        current.filter(\.isNewline).count > next.filter(\.isNewline).count ? current : next
    }

    /// Counts the fixed prompt once, then each byte-cut chunk's prompt, with
    /// the model's tokenizer, and splits a chunk that doesn't fit again: at
    /// half its bytes with the same paragraph, sentence, word, and character
    /// boundaries, until every piece fits. The prompt counted is the longest
    /// one a chunk can always send: its own language's system prompt with the
    /// empty-reply reminder. A second ask that names missing items is counted
    /// when it is made (`reaskFits`).
    ///
    /// A fixed prompt or a piece that can't fit fails as an over-budget
    /// prompt, as the byte check does. When the counter throws, it returns
    /// nil and the run uses the byte-cut chunks, as with no counter.
    private func countedChunks(
        _ byteChunks: [PlannedChunk],
        tokenCounter: any LocalAITokenCounting,
        inputs: PromptInputs
    ) async throws -> [PlannedChunk]? {
        let budgeter = LocalAITokenBudgeter(
            contextWindow: contextWindow,
            tokenCounter: tokenCounter
        )
        let staticPrompt = try inputs.promptPair(for: "", reminder: .emptyReply)
        guard let staticFits = try await countedFit(staticPrompt, budgeter: budgeter) else {
            return nil
        }
        guard staticFits else {
            throw PostProcessingError.contextBudgetExceeded
        }

        var fitted: [PlannedChunk] = []
        var pending = Array(byteChunks.reversed())
        while let chunk = pending.popLast() {
            let prompt = try inputs.promptPair(for: chunk.text, reminder: .emptyReply)
            guard let fits = try await countedFit(prompt, budgeter: budgeter) else {
                return nil
            }
            if fits {
                fitted.append(chunk)
                continue
            }
            let pieces = PostProcessingTranscriptSplitter(
                maximumSourceBytes: max(1, chunk.text.utf8.count / 2)
            ).chunks(for: chunk.text).map(\.text)
            guard pieces.count > 1 else {
                throw PostProcessingError.contextBudgetExceeded
            }
            let sent = Self.passages(of: pieces, in: chunk.text)
            let originals = Self.passages(of: pieces, in: chunk.original)
            let planned = pieces.enumerated().map { index, piece in
                PlannedChunk(
                    text: piece,
                    original: originals[index].text,
                    separatorBefore: index == 0 ? chunk.separatorBefore : sent[index].separatorBefore,
                    originalSeparatorBefore: index == 0
                        ? chunk.originalSeparatorBefore : originals[index].separatorBefore
                )
            }
            pending.append(contentsOf: planned.reversed())
        }
        return fitted
    }

    /// Whether the prompt fits by the model's count, or nil when the counter
    /// fails. Cancellation still ends the run.
    private func countedFit(
        _ prompt: PostProcessingPromptPair,
        budgeter: LocalAITokenBudgeter
    ) async throws -> Bool? {
        do {
            return try await budgeter.budget(
                forRenderedChatPrompt: Self.rendered(prompt),
                role: .postProcessing(inputReservation: inputReservation)
            ) != nil
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    /// Each piece as the source has it, and the whitespace before it: none
    /// for the first piece or where a word was cut. The splitter changes only
    /// whitespace, so each piece is found by walking the source.
    private static func passages(
        of pieces: [String],
        in source: String
    ) -> [(text: String, separatorBefore: String)] {
        let scalars = source.unicodeScalars
        var index = scalars.startIndex
        var passages: [(text: String, separatorBefore: String)] = []
        for piece in pieces {
            let end = index
            while index < scalars.endIndex && scalars[index].properties.isWhitespace {
                index = scalars.index(after: index)
            }
            let separator = passages.isEmpty ? "" : String(source[end..<index])
            let start = index
            for scalar in piece.unicodeScalars where !scalar.properties.isWhitespace {
                while index < scalars.endIndex && scalars[index] != scalar {
                    index = scalars.index(after: index)
                }
                if index < scalars.endIndex {
                    index = scalars.index(after: index)
                }
            }
            passages.append((String(source[start..<index]), separator))
        }
        return passages
    }

    /// Sends one chunk and checks the reply. Only a failed request throws.
    private func processChunk(
        _ transcript: String,
        prompt: PostProcessingPromptPair,
        inputs: PromptInputs,
        budget: LocalAITokenBudget,
        requester: any PostProcessingChunkRequesting
    ) async throws -> ChunkReply {
        let content: String
        do {
            content = try await requester.requestCleanup(
                system: prompt.system,
                user: prompt.user,
                budget: budget
            )
        } catch PostProcessingError.emptyOutput {
            // A requester may report an empty reply itself.
            return .rejected(.emptyOutput, missingItems: [])
        }

        let sanitizedTranscript = PostProcessingReplySanitizer.postProcessedTranscript(content)
        // Quill's own instructions and the screen context must not reach a
        // paste or a note, whatever the output language and the instruction
        // guard are set to. The person's custom prompt and corrections may
        // ask for a fixed text, so they aren't checked.
        if PostProcessingOutputValidator.copiesPromptPassage(
            output: sanitizedTranscript,
            source: transcript,
            promptParts: inputs.copyCheckedParts(for: transcript)
        ) {
            return .rejected(.outputRejected(.promptLeak), missingItems: [])
        }
        switch PostProcessingOutputValidator().validate(
            source: transcript,
            output: sanitizedTranscript,
            outputLanguage: inputs.outputLanguage,
            expectedSourceLanguage: inputs.expectedLanguage(for: transcript),
            vocabulary: inputs.vocabulary.terms,
            correctionHeardForms: inputs.vocabulary.outputCheckExemptHeardForms
        ) {
        case .success(let accepted):
            if instructionExecutionGuardEnabled
                && InstructionExecutionDetector.appearsToHaveExecutedInstruction(
                    rawTranscript: transcript,
                    cleanedTranscript: accepted,
                    outputLanguage: inputs.outputLanguage
                ) {
                return .rejected(.outputRejected(.instructionExecution), missingItems: [])
            }
            // After the checks, which compare what the model wrote. A chunk
            // that keeps its original text isn't changed.
            return .accepted(KoreanUnitSpacing.joined(
                accepted, source: transcript, keeping: inputs.vocabulary.terms
            ))
        case .failure(.protectedAtomMissing):
            return .rejected(
                .outputRejected(.protectedAtomMissing),
                missingItems: PostProcessingOutputValidator.missingProtectedAtoms(
                    source: transcript,
                    output: sanitizedTranscript,
                    vocabulary: inputs.vocabulary.terms,
                    correctionHeardForms: inputs.vocabulary.outputCheckExemptHeardForms
                )
            )
        case .failure(let failure):
            return .rejected(Self.error(for: failure), missingItems: [])
        }
    }
}
