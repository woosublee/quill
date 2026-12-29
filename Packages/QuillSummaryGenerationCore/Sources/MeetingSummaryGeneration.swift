import Foundation
import QuillAITextCore
import QuillUserIssueCore
import QuillSummaryFormatCore

public struct MeetingSummaryGenerationResult: Equatable, Sendable {
    public let draft: MeetingSummaryDraftContentV2
    public let promptVersion: Int
    public let modelID: String
    public let backendKind: MeetingSummaryBackendKind
    public let evidenceVerification: MeetingSummaryEvidenceVerification
    /// Part of the meeting couldn't be summarized and isn't in the draft
    /// (#1066).
    public let isIncomplete: Bool
    /// The cloud host that produced the summary, set by the service so a
    /// cloud fallback for a local model is recorded with its host (#580).
    public var providerHost: String?

    public init(
        draft: MeetingSummaryDraftContentV2,
        promptVersion: Int,
        modelID: String,
        backendKind: MeetingSummaryBackendKind,
        evidenceVerification: MeetingSummaryEvidenceVerification = .verified,
        isIncomplete: Bool = false,
        providerHost: String? = nil
    ) {
        self.draft = draft
        self.promptVersion = promptVersion
        self.modelID = modelID
        self.backendKind = backendKind
        self.evidenceVerification = evidenceVerification
        self.isIncomplete = isIncomplete
        self.providerHost = providerHost
    }
}

public extension MeetingSummaryGenerationResult {
    /// The same summary with each source quote changed, such as one made from
    /// a transcript with speaker names (#190). `isVerified` false when some of
    /// them turned out to be no evidence.
    func replacingSourceQuotes(
        isVerified: Bool = true, _ change: (String) -> String
    ) -> MeetingSummaryGenerationResult {
        func points(_ points: [MeetingSummaryPoint]) -> [MeetingSummaryPoint] {
            points.map { MeetingSummaryPoint(id: $0.id, text: $0.text, sourceQuote: $0.sourceQuote.map(change)) }
        }
        return MeetingSummaryGenerationResult(
            draft: MeetingSummaryDraftContentV2(
                overview: MeetingSummaryEvidenceText(
                    text: draft.overview.text, sourceQuotes: draft.overview.sourceQuotes.map(change)),
                keyPoints: points(draft.keyPoints),
                decisions: points(draft.decisions),
                actionItems: draft.actionItems.map {
                    MeetingSummaryActionItem(
                        id: $0.id, task: $0.task, owner: $0.owner, dueDate: $0.dueDate,
                        sourceQuote: $0.sourceQuote.map(change), isCompleted: $0.isCompleted)
                },
                openQuestions: points(draft.openQuestions)
            ),
            promptVersion: promptVersion,
            modelID: modelID,
            backendKind: backendKind,
            evidenceVerification: isVerified ? evidenceVerification : .unverified,
            isIncomplete: isIncomplete,
            providerHost: providerHost
        )
    }
}

public enum MeetingSummaryError: Error, Equatable {
    case invalidInput
    case requestFailed(
        statusCode: Int,
        providerCode: String?,
        modelID: String? = nil
    )
    case rateLimited(
        model: String,
        retryAfter: TimeInterval,
        providerCode: String? = nil
    )
    case invalidResponse(
        MeetingSummaryFailureSubtype,
        modelID: String? = nil
    )
    case outputRejected(
        MeetingSummaryOutputValidationError,
        modelID: String? = nil
    )
    case emptyOutput(modelID: String? = nil)
    case requestTimedOut(TimeInterval, modelID: String? = nil)
    case allModelsCoolingDown
    case sourceChanged

    public func effectiveModelID(fallback: String) -> String {
        switch self {
        case .rateLimited(let model, _, _):
            model
        case .requestFailed(_, _, let modelID),
             .invalidResponse(_, let modelID),
             .outputRejected(_, let modelID),
             .emptyOutput(let modelID),
             .requestTimedOut(_, let modelID):
            modelID ?? fallback
        case .invalidInput, .allModelsCoolingDown, .sourceChanged:
            fallback
        }
    }

    public func attributing(modelID: String) -> Self {
        switch self {
        case .requestFailed(let statusCode, let providerCode, nil):
            .requestFailed(
                statusCode: statusCode,
                providerCode: providerCode,
                modelID: modelID
            )
        case .invalidResponse(let subtype, nil):
            .invalidResponse(subtype, modelID: modelID)
        case .outputRejected(let rejection, nil):
            .outputRejected(rejection, modelID: modelID)
        case .emptyOutput(nil):
            .emptyOutput(modelID: modelID)
        case .requestTimedOut(let timeout, nil):
            .requestTimedOut(timeout, modelID: modelID)
        default:
            self
        }
    }

    /// `severity` nil uses the code's default; the iPhone app passes its own.
    public func userIssue(
        providerHost: String?,
        modelID: String,
        localBackend: String?,
        severity: QuillUserIssueSeverity? = nil
    ) -> QuillUserIssueRecord {
        let code: QuillUserIssueCode
        let status: Int?
        let providerCode: String?
        let effectiveModelID: String
        switch self {
        case .requestTimedOut(_, let endpointModelID):
            code = .meetingSummaryUnavailable
            status = nil
            providerCode = nil
            effectiveModelID = endpointModelID ?? modelID
        case .rateLimited(let endpointModelID, _, let responseCode):
            code = .meetingSummaryUnavailable
            status = 429
            providerCode = ProviderDiagnosticCode.normalized(responseCode)
            effectiveModelID = endpointModelID
        case .allModelsCoolingDown:
            code = .meetingSummaryUnavailable
            status = 429
            providerCode = nil
            effectiveModelID = modelID
        case .requestFailed(let statusCode, let responseCode, let endpointModelID):
            status = statusCode > 0 ? statusCode : nil
            providerCode = ProviderDiagnosticCode.normalized(responseCode)
            effectiveModelID = endpointModelID ?? modelID
            if statusCode == 401 || statusCode == 403 {
                code = .authenticationFailed
            } else {
                code = .meetingSummaryUnavailable
            }
        case .invalidResponse(_, let endpointModelID),
             .outputRejected(_, let endpointModelID),
             .emptyOutput(let endpointModelID):
            code = .meetingSummaryInvalidResponse
            status = nil
            providerCode = nil
            effectiveModelID = endpointModelID ?? modelID
        case .invalidInput, .sourceChanged:
            code = .meetingSummaryUnavailable
            status = nil
            providerCode = nil
            effectiveModelID = modelID
        }
        return QuillUserIssueRecord(
            code: code,
            severity: severity,
            context: QuillUserIssueContext(
                httpStatus: status,
                providerHost: providerHost,
                providerCode: providerCode,
                modelID: effectiveModelID,
                localBackend: localBackend,
                meetingSummaryFailureSubtype: failureSubtype
            )
        )
    }

    private var failureSubtype: MeetingSummaryFailureSubtype? {
        switch self {
        case .invalidResponse(let subtype, _):
            return subtype
        case .outputRejected(let rejection, _):
            return rejection.failureSubtype
        case .emptyOutput:
            return .emptyOutput
        case .invalidInput, .requestFailed, .rateLimited,
             .requestTimedOut, .allModelsCoolingDown, .sourceChanged:
            return nil
        }
    }
}

public enum MeetingSummaryStrictDecoder {
    /// `unwrapsNestedSourceQuotes` accepts the one shape the iPhone's small
    /// local model writes for the overview's `sourceQuotes`: a single inner
    /// array, `[["quote", "quote"]]`, which is unwrapped (`[[]]` is no
    /// quotes, like `[]`). Mixed (`[["quote"], "quote"]`) or several inner
    /// arrays are rejected, as the Mac rejects any nesting (#643). Null and
    /// blank quotes are dropped either way. The Mac's local model is held to
    /// the schema, so the Mac leaves this off.
    public static func decode(
        _ text: String,
        unwrapsNestedSourceQuotes: Bool = false
    ) throws -> MeetingSummaryDraftContentV2 {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        try requireKeys(
            root,
            expected: [
                "overview",
                "keyPoints",
                "decisions",
                "actionItems",
                "openQuestions"
            ]
        )

        return MeetingSummaryDraftContentV2(
            overview: try overview(
                root["overview"],
                unwrapsNestedSourceQuotes: unwrapsNestedSourceQuotes
            ),
            keyPoints: try points(root["keyPoints"], field: "keyPoints"),
            decisions: try points(root["decisions"], field: "decisions"),
            actionItems: try actions(root["actionItems"]),
            openQuestions: try points(root["openQuestions"], field: "openQuestions")
        )
    }

    /// The part of an unreadable reply that was written completely: the
    /// overview and every list item up to the longest point that still
    /// decodes, for a reply that was cut off or broke further on (#1066).
    /// Lists that never came are empty. Nil without a complete overview.
    public static func decodeCompleteItems(
        _ text: String,
        unwrapsNestedSourceQuotes: Bool = false
    ) -> MeetingSummaryDraftContentV2? {
        for prefix in completePrefixes(of: Array(text.utf8)).reversed() {
            guard var root = (try? JSONSerialization.jsonObject(with: Data(prefix))) as? [String: Any],
                  root["overview"] != nil else { continue }
            for list in ["keyPoints", "decisions", "actionItems", "openQuestions"] where root[list] == nil {
                root[list] = [Any]()
            }
            guard let data = try? JSONSerialization.data(withJSONObject: root),
                  let draft = try? decode(
                      String(decoding: data, as: UTF8.self),
                      unwrapsNestedSourceQuotes: unwrapsNestedSourceQuotes
                  ) else { continue }
            return draft
        }
        return nil
    }

    /// The text up to each point where a value of the root object, or an
    /// item of one of its lists, has just closed, with what is still open
    /// closed after it.
    private static func completePrefixes(of bytes: [UInt8]) -> [[UInt8]] {
        guard bytes.first == UInt8(ascii: "{") else { return [] }
        var prefixes: [[UInt8]] = []
        var open: [UInt8] = []
        var inString = false
        var escaped = false
        for (index, byte) in bytes.enumerated() {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""):
                inString = true
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                open.append(byte)
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                guard open.popLast() != nil, !open.isEmpty else { return prefixes }
                if open == [UInt8(ascii: "{")] {
                    prefixes.append(bytes[...index] + [UInt8(ascii: "}")])
                } else if open == [UInt8(ascii: "{"), UInt8(ascii: "[")] {
                    prefixes.append(bytes[...index] + [UInt8(ascii: "]"), UInt8(ascii: "}")])
                }
            default:
                break
            }
        }
        return prefixes
    }

    private static func overview(
        _ value: Any?,
        unwrapsNestedSourceQuotes: Bool
    ) throws -> MeetingSummaryEvidenceText {
        guard let dictionary = value as? [String: Any] else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        try requireKeys(dictionary, expected: ["text", "sourceQuotes"])
        guard let sourceQuotes = dictionary["sourceQuotes"] as? [Any] else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        let flattened: [Any]
        if unwrapsNestedSourceQuotes,
           sourceQuotes.count == 1,
           let inner = sourceQuotes.first as? [Any] {
            flattened = inner
        } else {
            flattened = sourceQuotes
        }
        let quotes = try flattened.compactMap {
            try optionalEvidenceString($0)
        }
        return MeetingSummaryEvidenceText(
            text: try requiredString(dictionary["text"], field: "overview text"),
            sourceQuotes: quotes
        )
    }

    private static func points(
        _ value: Any?,
        field: String
    ) throws -> [MeetingSummaryPoint] {
        guard let values = value as? [Any] else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        return try values.map { value in
            guard let dictionary = value as? [String: Any] else {
                throw MeetingSummaryError.invalidResponse(.jsonSchema)
            }
            try requireKeys(dictionary, expected: ["text", "sourceQuote"])
            return MeetingSummaryPoint(
                id: UUID(),
                text: try requiredString(dictionary["text"], field: "text"),
                sourceQuote: try optionalEvidenceString(
                    dictionary["sourceQuote"]
                )
            )
        }
    }

    private static func actions(
        _ value: Any?
    ) throws -> [MeetingSummaryActionItem] {
        guard let values = value as? [Any] else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        return try values.map { value in
            guard let dictionary = value as? [String: Any] else {
                throw MeetingSummaryError.invalidResponse(.jsonSchema)
            }
            try requireKeys(
                dictionary,
                expected: ["task", "owner", "dueDate", "sourceQuote"]
            )
            return MeetingSummaryActionItem(
                id: UUID(),
                task: try requiredString(dictionary["task"], field: "task"),
                owner: try optionalString(dictionary["owner"], field: "owner"),
                dueDate: try optionalString(
                    dictionary["dueDate"],
                    field: "dueDate"
                ),
                sourceQuote: try optionalEvidenceString(
                    dictionary["sourceQuote"]
                ),
                isCompleted: false
            )
        }
    }

    private static func requireKeys(
        _ dictionary: [String: Any],
        expected: Set<String>
    ) throws {
        guard Set(dictionary.keys) == expected else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
    }

    private static func requiredString(
        _ value: Any?,
        field: String
    ) throws -> String {
        guard let value = value as? String else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        return trimmed
    }

    private static func optionalEvidenceString(
        _ value: Any?
    ) throws -> String? {
        if value == nil || value is NSNull { return nil }
        guard let value = value as? String else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func optionalString(
        _ value: Any?,
        field: String
    ) throws -> String? {
        if value == nil || value is NSNull { return nil }
        guard let value = value as? String else {
            throw MeetingSummaryError.invalidResponse(.jsonSchema)
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// One model request for a summary draft, with the budget the generator
/// checked for its prompt.
public struct MeetingSummaryDraftRequest: Sendable {
    public let prompt: MeetingSummaryPrompt
    public let role: LocalAITokenBudgetRole
    public let budget: LocalAITokenBudget
    public let outputLanguageCode: String

    public init(
        prompt: MeetingSummaryPrompt,
        role: LocalAITokenBudgetRole,
        budget: LocalAITokenBudget,
        outputLanguageCode: String
    ) {
        self.prompt = prompt
        self.role = role
        self.budget = budget
        self.outputLanguageCode = outputLanguageCode
    }
}

/// A decoded draft and the model that wrote it, which may be a fallback.
public struct MeetingSummaryDraftReply: Sendable {
    public let draft: MeetingSummaryDraftContentV2
    public let modelID: String
    public let backendKind: MeetingSummaryBackendKind

    public init(
        draft: MeetingSummaryDraftContentV2,
        modelID: String,
        backendKind: MeetingSummaryBackendKind
    ) {
        self.draft = draft
        self.modelID = modelID
        self.backendKind = backendKind
    }
}

/// A reply that was cut off or can't be read, with what was written
/// completely before that. A requester for a local model may throw it instead
/// of `cause`; the generator keeps `completeItems` only when asking again
/// about less doesn't help (#1066).
public struct MeetingSummaryUnreadableReply: Error {
    public let cause: MeetingSummaryError
    public let completeItems: MeetingSummaryDraftContentV2?
    public let modelID: String

    public init(
        cause: MeetingSummaryError,
        completeItems: MeetingSummaryDraftContentV2?,
        modelID: String
    ) {
        self.cause = cause
        self.completeItems = completeItems
        self.modelID = modelID
    }
}

/// Sends one draft request to a model and decodes its reply with
/// `MeetingSummaryStrictDecoder`. Each app keeps its own requests, retries,
/// fallbacks, and what comes before decoding: the request's response format,
/// stripping reasoning tags or code fences, and telling a cut-off reply from
/// a malformed one.
public protocol MeetingSummaryDraftRequesting: Sendable {
    /// Local or cloud. Only a local model gets the calendar event (#529).
    var backendKind: MeetingSummaryBackendKind { get }
    func requestDraft(
        _ request: MeetingSummaryDraftRequest
    ) async throws -> MeetingSummaryDraftReply
}

/// A merge whose reply was cut off, can't be read, or repeats itself (#1050),
/// stayed in the wrong language when asked again (#1056), or had no room for
/// two partial summaries (#1060),
/// with the partial summaries joined without the model: what to show when no
/// other model redoes the summary.
public struct MeetingSummaryMergeFailure: Error {
    public let cause: MeetingSummaryError
    public let joinedPartials: MeetingSummaryGenerationResult
}

/// Splits the transcript into chunks that fit, summarizes each, merges the
/// partial summaries, and repairs and checks every draft against the
/// transcript. The model calls go through `MeetingSummaryDraftRequesting`.
public struct MeetingSummaryGenerator: Sendable {
    private struct DraftResult {
        let draft: MeetingSummaryDraftContentV2
        let modelID: String
        let backendKind: MeetingSummaryBackendKind
        let evidenceVerification: MeetingSummaryEvidenceVerification
    }

    private struct MergeRecord {
        let draft: MeetingSummaryDraftContentV2
        let modelID: String
        let backendKind: MeetingSummaryBackendKind
        let evidenceVerification: MeetingSummaryEvidenceVerification
    }

    /// One chunk's partial summaries, and what of it couldn't be summarized.
    private struct Extraction {
        var records: [MergeRecord] = []
        /// Why something is missing, or nil when nothing is.
        var missing: MeetingSummaryError?
        /// How much of the source left nothing at all.
        var lostBytes = 0

        mutating func append(_ other: Extraction) {
            records += other.records
            missing = missing ?? other.missing
            lostBytes += other.lostBytes
        }
    }

    /// How many times one summary may split a piece again. Each unreadable
    /// reply can take as long as the longest answer. A chunk's own first
    /// split is always allowed, so a long meeting's later chunks get theirs.
    private final class SplitAllowance {
        private var left = 8
        func spend() -> Bool {
            guard left > 0 else { return false }
            left -= 1
            return true
        }
    }

    /// A merge failed; `records` are the partials to join instead.
    private struct UnusableMerge: Error {
        let cause: MeetingSummaryError
        let records: [MergeRecord]
    }

    /// A chunk, its extraction prompt, and the budget it was counted against.
    private typealias FittedExtraction = (
        chunk: MeetingSummaryTextChunk,
        prompt: MeetingSummaryPrompt,
        budget: LocalAITokenBudget
    )

    private let requester: any MeetingSummaryDraftRequesting
    private let tokenBudgeter: LocalAITokenBudgeter
    private let chunker: MeetingSummaryTextChunker
    private let joinsPartialsWhenMergeFails: Bool
    private let minimumSplitBytes: Int
    private let mergesOnlyOverviews: Bool

    /// - Parameter joinsPartialsWhenMergeFails: when a merge fails, returns
    ///   the partial summaries joined without the model (#1050), and a part
    ///   that can't be read is left out of the summary (#1066). False throws
    ///   `MeetingSummaryMergeFailure` or the part's failure, for an app that
    ///   first redoes the whole summary on a fallback model.
    /// - Parameter minimumSplitBytes: an unreadable part shorter than this
    ///   isn't halved. A few sentences can't fill the answer, so less of them
    ///   doesn't help; the part is only asked for a short answer once.
    /// - Parameter mergesOnlyOverviews: joins the partial summaries' items
    ///   without the model and asks it only for one overview (#1068), for a
    ///   small model that writes slowly and leaves items out when it merges.
    public init(
        requester: any MeetingSummaryDraftRequesting,
        tokenBudgeter: LocalAITokenBudgeter,
        chunker: MeetingSummaryTextChunker = MeetingSummaryTextChunker(),
        joinsPartialsWhenMergeFails: Bool = true,
        minimumSplitBytes: Int = 600,
        mergesOnlyOverviews: Bool = false
    ) {
        self.requester = requester
        self.tokenBudgeter = tokenBudgeter
        self.chunker = chunker
        self.joinsPartialsWhenMergeFails = joinsPartialsWhenMergeFails
        self.minimumSplitBytes = minimumSplitBytes
        self.mergesOnlyOverviews = mergesOnlyOverviews
    }

    public func generate(
        source: MeetingSummarySource
    ) async throws -> MeetingSummaryGenerationResult {
        // The matched calendar event, Google Calendar's included, goes only
        // to a local model; a cloud summary works from the transcript (#529).
        let source = requester.backendKind == .local ? source : source.withoutCalendar
        let normalizedTranscript = source.normalizedTranscript
        let languageCode = source.languageContext.appliedLanguageCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTranscript.isEmpty, !languageCode.isEmpty else {
            throw MeetingSummaryError.invalidInput
        }
        let promptLanguage = MeetingSummaryPromptLanguage.name(
            for: languageCode
        )

        let extractionBudgetPrompt = try MeetingSummaryPromptFactory.singlePass(
            source: MeetingSummarySource(
                transcript: "",
                calendar: source.calendar,
                languageContext: source.languageContext
            ),
            outputLanguage: promptLanguage
        )
        let extractionBudget = try await sourceBudget(
            for: extractionBudgetPrompt,
            role: .summaryExtraction
        )
        // The budget is in tokens and the chunker cuts bytes; convert with
        // this transcript's own ratio, which is 1 for the byte counter. It
        // multiplies before dividing, so a ratio such as 1.9 bytes a token
        // isn't floored to 1 (#643); a ratio below 1 counts as 1.
        let transcriptTokens = try await tokenBudgeter.tokenCounter.tokenCount(
            forRenderedChatPrompt: normalizedTranscript
        )
        let sourceBytes = extractionBudget.sourceTokenLimit
            * max(normalizedTranscript.utf8.count, transcriptTokens)
            / max(1, transcriptTokens)
        // Half of that, as cleanup does: JSON escaping can double an ASCII
        // character, and a chunk can be denser than the transcript's average.
        let sourceByteLimit = min(
            chunker.maximumSourceBytes,
            max(1, sourceBytes / 2)
        )
        let byteChunks = MeetingSummaryTextChunker(
            maximumSourceBytes: sourceByteLimit
        ).chunks(for: normalizedTranscript)
        guard !byteChunks.isEmpty else {
            throw MeetingSummaryError.invalidInput
        }
        let extractions = try await fittedExtractions(
            byteChunks,
            calendar: source.calendar,
            outputLanguage: promptLanguage
        )

        let sourceData = SummarySourceData(
            transcript: normalizedTranscript,
            calendar: source.calendar
        )
        let totalBytes = extractions.reduce(0) { $0 + $1.chunk.text.utf8.count }
        let allowance = SplitAllowance()
        var summarized = Extraction()
        for extraction in extractions {
            summarized.append(try await extract(
                extraction,
                promptLanguage: promptLanguage,
                outputLanguageCode: languageCode,
                source: sourceData,
                allowance: allowance
            ))
            // A summary of less than half the meeting would mislead.
            if let missing = summarized.missing, summarized.lostBytes * 2 > totalBytes {
                throw missing
            }
        }
        let records = summarized.records
        let isIncomplete = summarized.missing != nil
        guard !records.isEmpty else {
            throw summarized.missing ?? .invalidInput
        }

        let final: DraftResult
        if records.count == 1, let only = records.first {
            final = DraftResult(
                draft: only.draft,
                modelID: only.modelID,
                backendKind: only.backendKind,
                evidenceVerification: only.evidenceVerification
            )
        } else if mergesOnlyOverviews {
            let whole = try await withOneOverview(
                joined(records),
                of: records,
                promptLanguage: promptLanguage,
                outputLanguageCode: languageCode,
                source: sourceData
            )
            final = DraftResult(
                draft: whole.draft.withoutRestatedItems(in: normalizedTranscript),
                modelID: whole.modelID,
                backendKind: whole.backendKind,
                evidenceVerification: whole.evidenceVerification
            )
        } else {
            do {
                final = try await merge(
                    records: records,
                    promptLanguage: promptLanguage,
                    outputLanguageCode: languageCode,
                    source: sourceData
                )
            } catch let failure as UnusableMerge {
                try Task.checkCancellation()
                let whole = joined(failure.records)
                guard joinsPartialsWhenMergeFails else {
                    throw MeetingSummaryMergeFailure(
                        cause: failure.cause,
                        joinedPartials: generationResult(whole, isIncomplete: isIncomplete)
                    )
                }
                final = try await withOneOverview(
                    whole,
                    of: failure.records,
                    promptLanguage: promptLanguage,
                    outputLanguageCode: languageCode,
                    source: sourceData
                )
            }
        }
        return generationResult(final, isIncomplete: isIncomplete)
    }

    private func generationResult(
        _ final: DraftResult, isIncomplete: Bool
    ) -> MeetingSummaryGenerationResult {
        MeetingSummaryGenerationResult(
            draft: final.draft.withoutItemsInSeveralLists(),
            promptVersion: MeetingSummaryPromptFactory.version,
            modelID: final.modelID,
            backendKind: final.backendKind,
            evidenceVerification: final.evidenceVerification,
            isIncomplete: isIncomplete
        )
    }

    /// One chunk's partial summary, without repeated items. A chunk whose
    /// reply repeats itself is split once and its pieces are summarized. The
    /// chunk's own summary is already usable, so it stays when the chunk
    /// can't be split or a piece fails in any way but cancellation. A piece
    /// isn't split again: when one repeats itself too, the chunk's own items
    /// are kept with the pieces'.
    ///
    /// The chunk is asked for once more when its reply is in the wrong
    /// language (#1056); a piece isn't, as the chunk already has a summary.
    ///
    /// A local model answers the same prompt the same way, so a reply that
    /// was cut off or can't be read fails again however often the person
    /// tries (#1062). Its chunk is halved instead, down to eighths, and the
    /// pieces are asked for a short answer. What a last piece wrote
    /// completely is kept, and one with nothing to keep is left out (#1066).
    /// A cloud reply fails as before.
    private func extract(
        _ extraction: FittedExtraction,
        promptLanguage: String?,
        outputLanguageCode: String,
        source: SummarySourceData,
        allowance: SplitAllowance
    ) async throws -> Extraction {
        func checked(_ reply: DraftResult) throws -> (record: MergeRecord, repeatsItself: Bool) {
            let repaired = try repairAndValidate(
                reply,
                outputLanguageCode: outputLanguageCode,
                source: source
            )
            return (
                MergeRecord(
                    draft: repaired.draft.withoutRepeatedItems(),
                    modelID: repaired.modelID,
                    backendKind: repaired.backendKind,
                    evidenceVerification: repaired.evidenceVerification
                ),
                repaired.draft.repeatsItself
            )
        }

        func record(
            _ prompt: MeetingSummaryPrompt,
            budget: LocalAITokenBudget? = nil
        ) async throws -> (record: MergeRecord, repeatsItself: Bool) {
            try checked(try await generateDraft(
                prompt: prompt,
                role: .summaryExtraction,
                outputLanguageCode: outputLanguageCode,
                checkedBudget: budget
            ))
        }

        /// What an unreadable reply about `text` leaves when it isn't split
        /// again: the items written completely, or nothing.
        func remains(of text: String, _ unusable: MeetingSummaryUnreadableReply) throws -> Extraction {
            guard joinsPartialsWhenMergeFails else { throw unusable.cause }
            let kept = unusable.completeItems.flatMap { items in
                try? checked(DraftResult(
                    draft: items,
                    modelID: unusable.modelID,
                    backendKind: requester.backendKind,
                    evidenceVerification: .verified
                )).record
            }
            return Extraction(
                records: kept.map { [$0] } ?? [],
                missing: unusable.cause,
                lostBytes: kept == nil ? text.utf8.count : 0
            )
        }

        /// Summaries of the halves of `text`, whose reply was `unusable`,
        /// each halved again while its own reply is and `splitsLeft` allows.
        func halves(
            of text: String,
            _ unusable: MeetingSummaryUnreadableReply,
            splitsLeft: Int
        ) async throws -> Extraction {
            try Task.checkCancellation()
            let isWholeChunk = splitsLeft == Self.unusableReplySplits
            var pieces = text.utf8.count >= minimumSplitBytes ? Self.halves(of: text) : []
            if pieces.count < 2 {
                pieces = isWholeChunk
                    ? [MeetingSummaryTextChunk(index: 0, startOffset: 0, endOffset: text.utf8.count, text: text)]
                    : []
            }
            guard splitsLeft > 0, !pieces.isEmpty, isWholeChunk || allowance.spend() else {
                return try remains(of: text, unusable)
            }
            var summarizedPieces = Extraction()
            for piece in pieces {
                let prompt = try MeetingSummaryPromptFactory.chunkExtraction(
                    chunk: piece,
                    calendar: source.calendar,
                    outputLanguage: promptLanguage
                ).withBrevityReminder()
                let summarized: (record: MergeRecord, repeatsItself: Bool)
                do {
                    summarized = try await askingAgainForLanguage(
                        prompt,
                        outputLanguageCode: outputLanguageCode
                    ) { prompt, _ in try await record(prompt) }
                } catch {
                    guard let unusablePiece = Self.unreadable(error, inPiece: true) else { throw error }
                    summarizedPieces.append(
                        try await halves(of: piece.text, unusablePiece, splitsLeft: splitsLeft - 1)
                    )
                    continue
                }
                // A piece that repeats itself left items out, so its halves
                // join it; its own summary stays when they fail.
                summarizedPieces.records.append(summarized.record)
                // A few sentences only had their repeats removed.
                guard summarized.repeatsItself, splitsLeft > 1,
                      piece.text.utf8.count >= minimumSplitBytes else { continue }
                do {
                    var rest = try await halves(
                        of: piece.text,
                        MeetingSummaryUnreadableReply(
                            cause: unusable.cause, completeItems: nil, modelID: unusable.modelID
                        ),
                        splitsLeft: splitsLeft - 1
                    )
                    // The piece has its own summary, so none of it is lost.
                    rest.lostBytes = 0
                    summarizedPieces.append(rest)
                } catch {
                    try Task.checkCancellation()
                    if Self.isCancellation(error) { throw error }
                    // What the repeats pushed out is still missing.
                    summarizedPieces.missing = unusable.cause
                }
            }
            // Less to read didn't help at all, so what the part's own reply
            // wrote completely is the most there is.
            if summarizedPieces.records.isEmpty { return try remains(of: text, unusable) }
            // The part's own failure is the one to report, not a piece's.
            if summarizedPieces.missing != nil { summarizedPieces.missing = unusable.cause }
            return summarizedPieces
        }

        let whole: (record: MergeRecord, repeatsItself: Bool)
        do {
            whole = try await askingAgainForLanguage(
                extraction.prompt,
                outputLanguageCode: outputLanguageCode
            ) { prompt, asksAgain in
                // The budget was counted without the reminder.
                try await record(prompt, budget: asksAgain ? nil : extraction.budget)
            }
        } catch {
            guard let unusable = Self.unreadable(error) else { throw error }
            guard requester.backendKind == .local else { throw unusable.cause }
            return try await halves(
                of: extraction.chunk.text,
                unusable,
                splitsLeft: Self.unusableReplySplits
            )
        }
        let own = Extraction(records: [whole.record])
        guard whole.repeatsItself else { return own }
        let pieces = Self.halves(of: extraction.chunk.text)
        guard pieces.count > 1 else { return own }
        do {
            var records: [MergeRecord] = []
            var pieceRepeatsItself = false
            for piece in pieces {
                let prompt = try MeetingSummaryPromptFactory.chunkExtraction(
                    chunk: piece,
                    calendar: source.calendar,
                    outputLanguage: promptLanguage
                )
                let summarized = try await record(prompt)
                records.append(summarized.record)
                pieceRepeatsItself = pieceRepeatsItself || summarized.repeatsItself
            }
            guard pieceRepeatsItself else { return Extraction(records: records) }
            let all = joined([whole.record] + records)
            return Extraction(records: [
                MergeRecord(
                    draft: MeetingSummaryDraftContentV2(
                        overview: whole.record.draft.overview,
                        keyPoints: all.draft.keyPoints,
                        decisions: all.draft.decisions,
                        actionItems: all.draft.actionItems,
                        openQuestions: all.draft.openQuestions
                    ),
                    modelID: all.modelID,
                    backendKind: all.backendKind,
                    evidenceVerification: all.evidenceVerification
                )
            ])
        } catch {
            try Task.checkCancellation()
            if Self.isCancellation(error) { throw error }
            // The items its repeats pushed out are still missing.
            return Extraction(
                records: own.records,
                missing: .invalidResponse(.outputTruncated, modelID: whole.record.modelID)
            )
        }
    }

    /// How often a chunk is halved while its reply can't be used.
    private static let unusableReplySplits = 3

    private static func halves(of text: String) -> [MeetingSummaryTextChunk] {
        MeetingSummaryTextChunker(maximumSourceBytes: max(1, text.utf8.count / 2))
            .chunks(for: text)
            .filter { !$0.text.allSatisfy(\.isWhitespace) }
    }

    /// Runs a request, and runs it once more when its reply is refused only
    /// for its language: a small model can write a Korean overview and then
    /// English items (#1056). The second prompt names the language last,
    /// right before the answer. When that one doesn't give a summary either,
    /// the first refusal is what failed.
    private func askingAgainForLanguage<Reply>(
        _ prompt: MeetingSummaryPrompt,
        outputLanguageCode: String,
        request: (_ prompt: MeetingSummaryPrompt, _ asksAgain: Bool) async throws -> Reply
    ) async throws -> Reply {
        do {
            return try await request(prompt, false)
        } catch let refusal as MeetingSummaryError {
            guard Self.isLanguageRefusal(refusal),
                  let language = MeetingSummaryPromptLanguage.name(for: outputLanguageCode) else {
                throw refusal
            }
            try Task.checkCancellation()
            do {
                return try await request(prompt.withLanguageReminder(language), true)
            } catch {
                try Task.checkCancellation()
                throw Self.isCancellation(error) ? error : refusal
            }
        }
    }

    private static func isLanguageRefusal(_ error: MeetingSummaryError) -> Bool {
        guard case .outputRejected(.languageMismatch, _) = error else { return false }
        return true
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// A reply that was cut off or isn't the summary's JSON, as a looping
    /// model leaves it.
    private static func isUnusableReply(_ error: MeetingSummaryError) -> Bool {
        guard case .invalidResponse(let subtype, _) = error else { return false }
        return subtype == .outputTruncated || subtype == .jsonSchema
    }

    /// `error` as an unreadable reply, or nil when it is another failure. A
    /// piece of a chunk that couldn't be read also counts when its reply is
    /// empty or stays in the wrong language, so it doesn't fail the rest.
    private static func unreadable(
        _ error: any Error, inPiece: Bool = false
    ) -> MeetingSummaryUnreadableReply? {
        if let reply = error as? MeetingSummaryUnreadableReply { return reply }
        guard let error = error as? MeetingSummaryError,
              isUnusableReply(error) || (inPiece && isUselessReply(error)) else { return nil }
        return MeetingSummaryUnreadableReply(
            cause: error, completeItems: nil, modelID: error.effectiveModelID(fallback: "")
        )
    }

    private static func isUselessReply(_ error: MeetingSummaryError) -> Bool {
        if case .emptyOutput = error { return true }
        return isLanguageRefusal(error)
    }

    /// Counts each byte-cut chunk's extraction prompt with the token
    /// counter and splits a chunk that doesn't fit again, at half its bytes
    /// with the same paragraph, line, and sentence boundaries, until every
    /// piece fits, as cleanup does (#716). A chunk denser than the
    /// transcript's average can outgrow the byte cut. When every byte-cut
    /// chunk fits, as it does with the byte counter unless JSON escaping
    /// outgrows the halved room, the chunks are the byte cut's. A piece that
    /// can't be split and still doesn't fit fails as an over-budget prompt,
    /// as its request would.
    ///
    /// A re-split piece that is only whitespace is dropped, as cleanup's
    /// splitter never returns one. The kept chunks are numbered in order,
    /// with offsets into the whole transcript.
    ///
    /// Returns each chunk's prompt with the budget it was checked against,
    /// so its request doesn't build and count it again.
    private func fittedExtractions(
        _ byteChunks: [MeetingSummaryTextChunk],
        calendar: MeetingSummaryCalendarContext?,
        outputLanguage: String?
    ) async throws -> [FittedExtraction] {
        var fitted: [FittedExtraction] = []
        var pending = Array(byteChunks.reversed())
        while let chunk = pending.popLast() {
            let prompt = try MeetingSummaryPromptFactory.chunkExtraction(
                chunk: chunk,
                calendar: calendar,
                outputLanguage: outputLanguage
            )
            if let budget = try await tokenBudgeter.budget(
                forRenderedChatPrompt: renderedPrompt(prompt),
                role: .summaryExtraction
            ) {
                let numbered = MeetingSummaryTextChunk(
                    index: fitted.count,
                    startOffset: chunk.startOffset,
                    endOffset: chunk.endOffset,
                    text: chunk.text
                )
                fitted.append((numbered, prompt, budget))
                continue
            }
            let pieces = MeetingSummaryTextChunker(
                maximumSourceBytes: max(1, chunk.text.utf8.count / 2)
            ).chunks(for: chunk.text)
            guard pieces.count > 1 else {
                throw MeetingSummaryError.invalidResponse(.contextBudget)
            }
            // Each piece is shorter than its chunk, so this ends.
            let kept = pieces
                .filter { !$0.text.allSatisfy(\.isWhitespace) }
                .map {
                    MeetingSummaryTextChunk(
                        index: 0,
                        startOffset: chunk.startOffset + $0.startOffset,
                        endOffset: chunk.startOffset + $0.endOffset,
                        text: $0.text
                    )
                }
            pending.append(contentsOf: kept.reversed())
        }
        return fitted
    }

    private func merge(
        records initialRecords: [MergeRecord],
        promptLanguage: String?,
        outputLanguageCode: String,
        source: SummarySourceData
    ) async throws -> DraftResult {
        var records = initialRecords
        // A merge leaves the full response room, unless that leaves no
        // batch to merge; then it tries with the extraction room (#610).
        // When the extraction room isn't smaller (the iPhone, and Mac cloud
        // summaries, use one room for both), that pass checks the same
        // budgets again and ends the same way, so it is skipped (#643).
        let compactLeavesMoreRoom = tokenBudgeter.compactMergeLeavesMoreRoom
        var compact = false
        while records.count > 1 {
            let finalRole: LocalAITokenBudgetRole = compact
                ? .summaryCompactMerge
                : .summaryFinalMerge
            let batchRole: LocalAITokenBudgetRole = compact
                ? .summaryCompactMerge
                : .summaryIntermediateMerge
            let allDrafts = records.map(\.draft)
            let finalPrompt = try mergePrompt(allDrafts, language: promptLanguage)
            if try await fits(
                finalPrompt,
                role: finalRole
            ) {
                let final = try await mergedDraft(
                    prompt: finalPrompt,
                    role: finalRole,
                    outputLanguageCode: outputLanguageCode,
                    source: source,
                    unmerged: records
                )
                return DraftResult(
                    draft: final.draft,
                    modelID: final.modelID,
                    backendKind: final.backendKind,
                    evidenceVerification: combinedVerification(
                        final.evidenceVerification,
                        records.map(\.evidenceVerification)
                    )
                )
            }

            let batches: [[MergeRecord]]
            do {
                batches = try await largestMergeBatches(
                    from: records,
                    promptLanguage: promptLanguage,
                    role: batchRole
                )
            } catch MeetingSummaryError.invalidResponse(.mergeBudget, _) where !compact && compactLeavesMoreRoom {
                compact = true
                continue
            } catch let error as MeetingSummaryError where error == .invalidResponse(.mergeBudget) {
                throw UnusableMerge(cause: error, records: records)
            }
            guard batches.contains(where: { $0.count > 1 }) else {
                if !compact && compactLeavesMoreRoom {
                    compact = true
                    continue
                }
                throw UnusableMerge(cause: .invalidResponse(.mergeBudget), records: records)
            }

            var merged: [MergeRecord] = []
            for (index, batch) in batches.enumerated() {
                guard batch.count > 1 else {
                    merged.append(batch[0])
                    continue
                }
                let inputs = batch.map(\.draft)
                let prompt = try mergePrompt(inputs, language: promptLanguage)
                // Joined partials may not fit another merge, so a failure
                // here joins everything that is left too.
                let result = try await mergedDraft(
                    prompt: prompt,
                    role: batchRole,
                    outputLanguageCode: outputLanguageCode,
                    source: source,
                    unmerged: merged + batches[index...].flatMap { $0 }
                )
                merged.append(
                    MergeRecord(
                        draft: result.draft,
                        modelID: result.modelID,
                        backendKind: result.backendKind,
                        evidenceVerification: combinedVerification(
                            result.evidenceVerification,
                            batch.map(\.evidenceVerification)
                        )
                    )
                )
            }
            records = merged
            compact = false
        }

        guard let record = records.first else {
            throw MeetingSummaryError.invalidResponse(.mergeBudget)
        }
        return DraftResult(
            draft: record.draft,
            modelID: record.modelID,
            backendKind: record.backendKind,
            evidenceVerification: record.evidenceVerification
        )
    }

    /// One merge, repaired, checked, and without repeated items, asked for
    /// once more when it is in the wrong language. One that was cut off,
    /// can't be read, repeats itself, or stays in the wrong language throws
    /// `UnusableMerge` with `unmerged`: a list that repeats itself has pushed
    /// real items out, and the partials are in the right language.
    private func mergedDraft(
        prompt: MeetingSummaryPrompt,
        role: LocalAITokenBudgetRole,
        outputLanguageCode: String,
        source: SummarySourceData,
        unmerged: @autoclosure () -> [MergeRecord]
    ) async throws -> DraftResult {
        do {
            return try await askingAgainForLanguage(
                prompt,
                outputLanguageCode: outputLanguageCode
            ) { prompt, _ in
                let reply: DraftResult
                do {
                    reply = try await generateDraft(
                        prompt: prompt,
                        role: role,
                        outputLanguageCode: outputLanguageCode
                    )
                } catch let unreadable as MeetingSummaryUnreadableReply {
                    throw unreadable.cause
                }
                // Before the checks: this reply isn't used, whatever they
                // would say.
                guard !reply.draft.repeatsItself else {
                    throw MeetingSummaryError.invalidResponse(.outputTruncated, modelID: reply.modelID)
                }
                let repaired = try repairAndValidate(
                    reply,
                    outputLanguageCode: outputLanguageCode,
                    source: source
                )
                return DraftResult(
                    draft: repaired.draft.withoutRepeatedItems(),
                    modelID: repaired.modelID,
                    backendKind: repaired.backendKind,
                    evidenceVerification: repaired.evidenceVerification
                )
            }
        } catch let error as MeetingSummaryError
            where Self.isUnusableReply(error) || Self.isLanguageRefusal(error) {
            throw UnusableMerge(cause: error, records: unmerged())
        }
    }

    private func mergePrompt(
        _ partials: [MeetingSummaryDraftContentV2], language: String?
    ) throws -> MeetingSummaryPrompt {
        try MeetingSummaryPromptFactory.merge(
            validatedPartials: partials,
            outputLanguage: language,
            onlyOverviews: mergesOnlyOverviews
        )
    }

    /// The partial summaries as one, without the model. Each was already
    /// repaired and checked.
    private func joined(_ records: [MergeRecord]) -> DraftResult {
        DraftResult(
            draft: MeetingSummaryDraftContentV2(joining: records.map(\.draft)),
            modelID: records[0].modelID,
            backendKind: records[0].backendKind,
            evidenceVerification: combinedVerification(
                .verified,
                records.map(\.evidenceVerification)
            )
        )
    }

    /// `whole` with one overview instead of every partial's one after another,
    /// which for a long meeting runs over the screen. Only the overviews are
    /// merged, a much smaller request than the merge that failed; when that
    /// fails too, `whole` stays as it is.
    private func withOneOverview(
        _ whole: DraftResult,
        of records: [MergeRecord],
        promptLanguage: String?,
        outputLanguageCode: String,
        source: SummarySourceData
    ) async throws -> DraftResult {
        guard records.count > 2 || mergesOnlyOverviews else { return whole }
        let merged: DraftResult
        do {
            merged = try await merge(
                records: records.map {
                    MergeRecord(
                        draft: MeetingSummaryDraftContentV2(
                            overview: $0.draft.overview,
                            keyPoints: [], decisions: [], actionItems: [], openQuestions: []
                        ),
                        modelID: $0.modelID,
                        backendKind: $0.backendKind,
                        evidenceVerification: $0.evidenceVerification
                    )
                },
                promptLanguage: promptLanguage,
                outputLanguageCode: outputLanguageCode,
                source: source
            )
        } catch {
            try Task.checkCancellation()
            if Self.isCancellation(error) { throw error }
            return whole
        }
        return DraftResult(
            draft: MeetingSummaryDraftContentV2(
                overview: merged.draft.overview,
                keyPoints: whole.draft.keyPoints,
                decisions: whole.draft.decisions,
                actionItems: whole.draft.actionItems,
                openQuestions: whole.draft.openQuestions
            ),
            modelID: whole.modelID,
            backendKind: whole.backendKind,
            // The reply's own verdict also covers the lists that aren't used;
            // an overview left without a checked quote is what counts.
            // A reply asked only for an overview has no such lists.
            evidenceVerification: mergesOnlyOverviews
                ? combinedVerification(whole.evidenceVerification, [merged.evidenceVerification])
                : merged.draft.overview.sourceQuotes.isEmpty
                ? .unverified
                : whole.evidenceVerification
        )
    }

    private func largestMergeBatches(
        from records: [MergeRecord],
        promptLanguage: String?,
        role: LocalAITokenBudgetRole
    ) async throws -> [[MergeRecord]] {
        var batches: [[MergeRecord]] = []
        var current: [MergeRecord] = []

        for record in records {
            let candidate = current + [record]
            let prompt = try mergePrompt(candidate.map(\.draft), language: promptLanguage)
            if try await fits(prompt, role: role) {
                current = candidate
                continue
            }

            if current.isEmpty {
                throw MeetingSummaryError.invalidResponse(.mergeBudget)
            }
            batches.append(current)
            current = [record]
            let singlePrompt = try mergePrompt([record.draft], language: promptLanguage)
            guard try await fits(
                singlePrompt,
                role: role
            ) else {
                throw MeetingSummaryError.invalidResponse(.mergeBudget)
            }
        }
        if !current.isEmpty {
            batches.append(current)
        }
        return batches
    }

    /// `checkedBudget` is the budget the prompt was already counted against
    /// for this role; without one, the prompt is counted here.
    private func generateDraft(
        prompt: MeetingSummaryPrompt,
        role: LocalAITokenBudgetRole,
        outputLanguageCode: String,
        checkedBudget: LocalAITokenBudget? = nil
    ) async throws -> DraftResult {
        let budget: LocalAITokenBudget
        if let checkedBudget {
            budget = checkedBudget
        } else {
            budget = try await sourceBudget(for: prompt, role: role)
        }
        let reply = try await requester.requestDraft(
            MeetingSummaryDraftRequest(
                prompt: prompt,
                role: role,
                budget: budget,
                outputLanguageCode: outputLanguageCode
            )
        )
        return DraftResult(
            draft: reply.draft,
            modelID: reply.modelID,
            backendKind: reply.backendKind,
            evidenceVerification: .verified
        )
    }

    private func sourceBudget(
        for prompt: MeetingSummaryPrompt,
        role: LocalAITokenBudgetRole
    ) async throws -> LocalAITokenBudget {
        guard let budget = try await tokenBudgeter.budget(
            forRenderedChatPrompt: renderedPrompt(prompt),
            role: role
        ) else {
            throw MeetingSummaryError.invalidResponse(.contextBudget)
        }
        return budget
    }

    private func fits(
        _ prompt: MeetingSummaryPrompt,
        role: LocalAITokenBudgetRole
    ) async throws -> Bool {
        try await tokenBudgeter.budget(
            forRenderedChatPrompt: renderedPrompt(prompt),
            role: role
        ) != nil
    }

    private func renderedPrompt(_ prompt: MeetingSummaryPrompt) -> String {
        "[System]\n\(prompt.system)\n\n[User]\n\(prompt.user)"
    }

    private func repairAndValidate(
        _ result: DraftResult,
        outputLanguageCode: String,
        source: SummarySourceData
    ) throws -> DraftResult {
        let sources = MeetingSummaryOutputValidator.sourceTexts(for: source)
        let repaired = MeetingSummaryEvidenceRepairer().repair(result.draft, sourceTexts: sources)
        do {
            try MeetingSummaryOutputValidator().validateLanguage(
                repaired.draft,
                outputLanguage: outputLanguageCode
            )
        } catch let error as MeetingSummaryOutputValidationError {
            throw MeetingSummaryError.outputRejected(error, modelID: result.modelID)
        }
        return DraftResult(
            draft: repaired.draft.withUnitsJoined(sources: sources),
            modelID: result.modelID,
            backendKind: result.backendKind,
            evidenceVerification: combinedVerification(
                result.evidenceVerification,
                [repaired.verification]
            )
        )
    }

    private func combinedVerification(
        _ first: MeetingSummaryEvidenceVerification,
        _ rest: [MeetingSummaryEvidenceVerification]
    ) -> MeetingSummaryEvidenceVerification {
        ([first] + rest).contains(.unverified) ? .unverified : .verified
    }
}
