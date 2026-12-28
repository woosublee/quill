import Foundation
import QuillSummaryFormatCore

/// Short tags (`s1`, `s2`) that stand for the partial summaries' source
/// quotes in a merge (#1068). Half of a partial summary is quotes the model
/// would only copy, and a local model on a phone writes slowly. The app puts
/// the quotes back, so they stay exact.
struct MeetingSummaryQuoteTags {
    private var tags: [String: String] = [:]
    private var quotes: [String] = []

    /// The same partials always get the same tags.
    init(_ partials: [MeetingSummaryDraftContentV2]) {
        for quote in partials.flatMap(\.validatedSourceTexts) where tags[quote] == nil {
            quotes.append(quote)
            tags[quote] = "s\(quotes.count)"
        }
    }

    func tagged(_ draft: MeetingSummaryDraftContentV2) -> MeetingSummaryDraftContentV2 {
        draft.changingSourceQuotes { tags[$0] }
    }

    /// The reply with its quotes back. Tags that were never given prove
    /// nothing and are dropped. Anything else stays for the evidence check: a
    /// model may write the words themselves.
    func restored(_ draft: MeetingSummaryDraftContentV2) -> MeetingSummaryDraftContentV2 {
        draft.changingSourceQuotes { text in
            guard let numbers = Self.numbers(in: text) else { return text }
            return numbers.first { quotes.indices.contains($0 - 1) }.map { quotes[$0 - 1] }
        }
    }

    /// The numbers of a text that is only tags: a small model also writes
    /// `s1, s3` or `[s2]`. Nil for any other text.
    private static func numbers(in text: String) -> [Int]? {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        guard !words.isEmpty else { return nil }
        var numbers: [Int] = []
        for word in words {
            let digits = word.dropFirst()
            guard word.first == "s", !digits.isEmpty,
                  digits.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else { return nil }
            numbers.append(Int(digits) ?? 0)
        }
        return numbers
    }
}

private extension MeetingSummaryDraftContentV2 {
    func changingSourceQuotes(_ change: (String) -> String?) -> MeetingSummaryDraftContentV2 {
        func points(_ points: [MeetingSummaryPoint]) -> [MeetingSummaryPoint] {
            points.map { MeetingSummaryPoint(id: $0.id, text: $0.text, sourceQuote: $0.sourceQuote.flatMap(change)) }
        }
        return MeetingSummaryDraftContentV2(
            overview: MeetingSummaryEvidenceText(
                text: overview.text, sourceQuotes: overview.sourceQuotes.compactMap(change)),
            keyPoints: points(keyPoints),
            decisions: points(decisions),
            actionItems: actionItems.map {
                MeetingSummaryActionItem(
                    id: $0.id, task: $0.task, owner: $0.owner, dueDate: $0.dueDate,
                    sourceQuote: $0.sourceQuote.flatMap(change), isCompleted: $0.isCompleted)
            },
            openQuestions: points(openQuestions)
        )
    }
}
