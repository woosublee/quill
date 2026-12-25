import Foundation
import QuillAITextCore
import QuillSummaryFormatCore

public struct MeetingSummaryDraftPoint: Codable, Equatable, Sendable {
    public let text: String
    public let sourceQuote: String?

    public init(
        text: String,
        sourceQuote: String?
    ) {
        self.text = text
        self.sourceQuote = sourceQuote
    }
}

public struct MeetingSummaryDraftActionItem: Codable, Equatable, Sendable {
    public let task: String
    public let owner: String?
    public let dueDate: String?
    public let sourceQuote: String?

    public init(
        task: String,
        owner: String?,
        dueDate: String?,
        sourceQuote: String?
    ) {
        self.task = task
        self.owner = owner
        self.dueDate = dueDate
        self.sourceQuote = sourceQuote
    }
}

public struct MeetingSummaryDraftContent: Codable, Equatable, Sendable {
    public let overview: String
    public let keyPoints: [MeetingSummaryDraftPoint]
    public let decisions: [MeetingSummaryDraftPoint]
    public let actionItems: [MeetingSummaryDraftActionItem]
    public let openQuestions: [MeetingSummaryDraftPoint]

    public init(
        overview: String,
        keyPoints: [MeetingSummaryDraftPoint],
        decisions: [MeetingSummaryDraftPoint],
        actionItems: [MeetingSummaryDraftActionItem],
        openQuestions: [MeetingSummaryDraftPoint]
    ) {
        self.overview = overview
        self.keyPoints = keyPoints
        self.decisions = decisions
        self.actionItems = actionItems
        self.openQuestions = openQuestions
    }

    public func materialized(
        id: () -> UUID = UUID.init
    ) -> MeetingSummaryContent {
        MeetingSummaryContent(
            overview: MeetingSummaryEvidenceText(
                text: overview,
                sourceQuotes: []
            ),
            keyPoints: keyPoints.map {
                MeetingSummaryPoint(
                    id: id(),
                    text: $0.text,
                    sourceQuote: $0.sourceQuote
                )
            },
            decisions: decisions.map {
                MeetingSummaryPoint(
                    id: id(),
                    text: $0.text,
                    sourceQuote: $0.sourceQuote
                )
            },
            actionItems: actionItems.map {
                MeetingSummaryActionItem(
                    id: id(),
                    task: $0.task,
                    owner: $0.owner,
                    dueDate: $0.dueDate,
                    sourceQuote: $0.sourceQuote,
                    isCompleted: false
                )
            },
            openQuestions: openQuestions.map {
                MeetingSummaryPoint(
                    id: id(),
                    text: $0.text,
                    sourceQuote: $0.sourceQuote
                )
            }
        )
    }
}

public struct MeetingSummaryDraftContentV2: Codable, Equatable, Sendable {
    public let overview: MeetingSummaryEvidenceText
    public let keyPoints: [MeetingSummaryPoint]
    public let decisions: [MeetingSummaryPoint]
    public let actionItems: [MeetingSummaryActionItem]
    public let openQuestions: [MeetingSummaryPoint]

    public init(
        overview: MeetingSummaryEvidenceText,
        keyPoints: [MeetingSummaryPoint],
        decisions: [MeetingSummaryPoint],
        actionItems: [MeetingSummaryActionItem],
        openQuestions: [MeetingSummaryPoint]
    ) {
        self.overview = overview
        self.keyPoints = keyPoints
        self.decisions = decisions
        self.actionItems = actionItems
        self.openQuestions = openQuestions
    }

    public func materialized() -> MeetingSummaryContent {
        MeetingSummaryContent(
            overview: overview,
            keyPoints: keyPoints,
            decisions: decisions,
            actionItems: actionItems,
            openQuestions: openQuestions
        )
    }

    public var validatedSourceTexts: [String] {
        var texts = overview.sourceQuotes
        for point in keyPoints + decisions + openQuestions {
            if let sourceQuote = point.sourceQuote {
                texts.append(sourceQuote)
            }
        }
        for action in actionItems {
            if let sourceQuote = action.sourceQuote {
                texts.append(sourceQuote)
            }
        }
        return texts
    }
}

/// Decodes both the pre-evidence draft shape and the evidence-bearing v2
/// shape. The application only creates and persists v2 drafts going forward.
public enum PersistedMeetingSummaryDraft: Codable, Equatable, Sendable {
    case v1(MeetingSummaryDraftContent)
    case v2(MeetingSummaryDraftContentV2)

    private enum CodingKeys: String, CodingKey {
        case overview
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if (try? container.decode(MeetingSummaryEvidenceText.self, forKey: .overview)) != nil {
            self = .v2(try MeetingSummaryDraftContentV2(from: decoder))
        } else {
            self = .v1(try MeetingSummaryDraftContent(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .v1(let draft):
            try draft.encode(to: encoder)
        case .v2(let draft):
            try draft.encode(to: encoder)
        }
    }
}

public enum MeetingSummarySourceLocator {
    public static func range(
        of quote: String,
        in transcript: String
    ) -> Range<String.Index>? {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return transcript.range(of: trimmed, options: [.literal])
    }
}

extension MeetingSummaryDraftContentV2 {
    /// Where the Mac's local response format stops each list, so one that
    /// repeats itself ends before the response room runs out (#1050).
    public static let listItemLimit = 30

    /// Whether a list looks cut short: it has exactly `listItemLimit` items,
    /// where the response format stops it, or three or more items that repeat
    /// earlier ones. One or two repeats are harmless. A model without the
    /// limit can list more than that.
    var repeatsItself: Bool {
        func looksCut(_ listed: Int, _ distinct: Int) -> Bool {
            listed == Self.listItemLimit || listed - distinct >= 3
        }
        let kept = withoutRepeatedItems()
        return looksCut(keyPoints.count, kept.keyPoints.count)
            || looksCut(decisions.count, kept.decisions.count)
            || looksCut(actionItems.count, kept.actionItems.count)
            || looksCut(openQuestions.count, kept.openQuestions.count)
    }

    /// Partial summaries of one meeting as one: their items in order without
    /// repeats, and their overviews one after another with at most two source
    /// quotes, each from a different partial when it can be.
    init(joining partials: [MeetingSummaryDraftContentV2]) {
        let overviews = partials.map(\.overview)
        let quotes = overviews.compactMap(\.sourceQuotes.first)
            + overviews.flatMap { $0.sourceQuotes.dropFirst() }
        self = MeetingSummaryDraftContentV2(
            overview: MeetingSummaryEvidenceText(
                text: Self.unique(overviews.map(\.text)) { [Self.trimmed($0)] }
                    .joined(separator: " "),
                sourceQuotes: Array(
                    Self.unique(quotes) { [Self.trimmed($0)] }.prefix(2)
                )
            ),
            keyPoints: partials.flatMap(\.keyPoints),
            decisions: partials.flatMap(\.decisions),
            actionItems: partials.flatMap(\.actionItems),
            openQuestions: partials.flatMap(\.openQuestions)
        ).withoutRepeatedItems()
    }

    /// A small local model can list the same items over and over (#1050).
    /// The first of each stays, in order. An action item with another owner
    /// or due date is another item.
    func withoutRepeatedItems() -> MeetingSummaryDraftContentV2 {
        func points(_ items: [MeetingSummaryPoint]) -> [MeetingSummaryPoint] {
            Self.unique(items) { [Self.trimmed($0.text), Self.trimmed($0.sourceQuote)] }
        }
        return MeetingSummaryDraftContentV2(
            overview: overview,
            keyPoints: points(keyPoints),
            decisions: points(decisions),
            actionItems: Self.unique(actionItems) {
                [$0.task, $0.owner, $0.dueDate, $0.sourceQuote].map(Self.trimmed)
            },
            openQuestions: points(openQuestions)
        )
    }

    /// The same sentence in two lists shows once (#1052): as an action item
    /// first, then a decision, an open question, and a key point. Only the
    /// same words count, so nothing said is lost. An item without a source
    /// quote takes the one of the item it replaces, but never an owner or a
    /// due date.
    func withoutItemsInSeveralLists() -> MeetingSummaryDraftContentV2 {
        var quotes: [String: String] = [:]
        for point in decisions + openQuestions + keyPoints {
            guard let quote = point.sourceQuote, !Self.trimmed(quote).isEmpty else { continue }
            quotes[Self.trimmed(point.text)] = quotes[Self.trimmed(point.text)] ?? quote
        }
        func quote(_ own: String?, for text: String) -> String? {
            Self.trimmed(own).isEmpty ? quotes[Self.trimmed(text)] ?? own : own
        }
        let actionItems = actionItems.map {
            MeetingSummaryActionItem(
                id: $0.id,
                task: $0.task,
                owner: $0.owner,
                dueDate: $0.dueDate,
                sourceQuote: quote($0.sourceQuote, for: $0.task),
                isCompleted: $0.isCompleted
            )
        }
        var seen = Set(actionItems.map { Self.trimmed($0.task) })
        func remaining(_ points: [MeetingSummaryPoint]) -> [MeetingSummaryPoint] {
            let kept = points.filter { !seen.contains(Self.trimmed($0.text)) }
            seen.formUnion(kept.map { Self.trimmed($0.text) })
            return kept.map {
                MeetingSummaryPoint(id: $0.id, text: $0.text, sourceQuote: quote($0.sourceQuote, for: $0.text))
            }
        }
        let decisions = remaining(decisions)
        let openQuestions = remaining(openQuestions)
        return MeetingSummaryDraftContentV2(
            overview: overview,
            keyPoints: remaining(keyPoints),
            decisions: decisions,
            actionItems: actionItems,
            openQuestions: openQuestions
        )
    }

    /// The written fields without the space a local model puts between a
    /// number and its Korean unit (#1055), where the sources have none.
    /// Quotes were already matched to the transcript, whose spelling they keep.
    func withUnitsJoined(sources: [String]) -> MeetingSummaryDraftContentV2 {
        let spelling = KoreanUnitSpacing.Spelling(of: sources.joined(separator: "\n"))
        func joined(_ text: String) -> String {
            KoreanUnitSpacing.joined(text, source: spelling)
        }
        func points(_ items: [MeetingSummaryPoint]) -> [MeetingSummaryPoint] {
            items.map {
                MeetingSummaryPoint(
                    id: $0.id,
                    text: joined($0.text),
                    sourceQuote: $0.sourceQuote
                )
            }
        }
        return MeetingSummaryDraftContentV2(
            overview: MeetingSummaryEvidenceText(
                text: joined(overview.text),
                sourceQuotes: overview.sourceQuotes
            ),
            keyPoints: points(keyPoints),
            decisions: points(decisions),
            actionItems: actionItems.map {
                MeetingSummaryActionItem(
                    id: $0.id,
                    task: joined($0.task),
                    owner: $0.owner.map(joined),
                    dueDate: $0.dueDate.map(joined),
                    sourceQuote: $0.sourceQuote,
                    isCompleted: $0.isCompleted
                )
            },
            openQuestions: points(openQuestions)
        )
    }

    private static func trimmed(_ text: String?) -> String {
        text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func unique<Item>(_ items: [Item], key: (Item) -> [String]) -> [Item] {
        var seen = Set<[String]>()
        return items.filter { seen.insert(key($0)).inserted }
    }
}
