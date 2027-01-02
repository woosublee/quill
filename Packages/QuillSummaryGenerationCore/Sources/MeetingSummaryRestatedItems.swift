import Foundation
import QuillSummaryFormatCore

extension MeetingSummaryDraftContentV2 {
    /// Partial summaries of a long meeting tell many things twice: a key
    /// point that prices were settled, and the decision with the price. A key
    /// point goes when an action item, a decision, an open question, or an
    /// earlier key point rests on the same place in the transcript and has
    /// every word the key point has (#1068): one sentence can hold two facts,
    /// and nothing said may disappear. The other lists only lose a
    /// line that is there twice in the same words; a task with another owner
    /// or due date is another line.
    public func withoutRestatedItems(in transcript: String) -> MeetingSummaryDraftContentV2 {
        func once(_ points: [MeetingSummaryPoint]) -> [MeetingSummaryPoint] {
            var seen = Set<String>()
            return points.filter { seen.insert($0.text.trimmingCharacters(in: .whitespacesAndNewlines)).inserted }
        }
        // "하린" and "하린 님" are one person.
        func name(_ owner: String?) -> String {
            let owner = owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return owner.hasSuffix("님") ? owner.dropLast().trimmingCharacters(in: .whitespaces) : owner
        }
        var tasks = Set<[String]>()
        let actionItems = actionItems.filter {
            tasks.insert([$0.task, name($0.owner), $0.dueDate ?? ""]).inserted
        }
        let decisions = once(decisions)
        let openQuestions = once(openQuestions)
        var told = actionItems.map {
            Statement([$0.task, $0.owner ?? "", $0.dueDate ?? ""].joined(separator: " "), $0.sourceQuote, transcript)
        } + (decisions + openQuestions).map { Statement($0.text, $0.sourceQuote, transcript) }
        let keyPoints = once(keyPoints).filter { point in
            let statement = Statement(point.text, point.sourceQuote, transcript)
            guard !told.contains(where: { $0.tells(statement) }) else { return false }
            told.append(statement)
            return true
        }
        return MeetingSummaryDraftContentV2(
            overview: overview,
            keyPoints: keyPoints,
            decisions: decisions,
            actionItems: actionItems,
            openQuestions: openQuestions
        )
    }

    /// What an item says and where in the transcript it was said.
    private struct Statement {
        let words: [String]
        /// Nil without a quote, or when the same words were said twice and it
        /// isn't clear which time is meant.
        let place: Range<Int>?

        init(_ text: String, _ quote: String?, _ transcript: String) {
            words = MeetingSummaryWords.told(by: text)
            guard let quote = quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty,
                  let found = transcript.range(of: quote, options: .literal),
                  transcript.range(of: quote, options: .literal, range: found.upperBound..<transcript.endIndex) == nil
            else {
                place = nil
                return
            }
            place = found.lowerBound.utf16Offset(in: transcript)..<found.upperBound.utf16Offset(in: transcript)
        }

        /// The two quotes share at least half of the shorter one, and this
        /// item has every word of the other.
        func tells(_ other: Statement) -> Bool {
            guard let place, let otherPlace = other.place else { return false }
            let shared = place.clamped(to: otherPlace).count
            guard shared * 2 >= min(place.count, otherPlace.count) else { return false }
            return other.words.allSatisfy { word in words.contains { MeetingSummaryWords.same($0, word) } }
        }
    }
}

/// The words of a summary line that carry what it says.
private enum MeetingSummaryWords {
    /// Endings a Korean noun takes, longest first.
    private static let endings = [
        "이라고", "에서", "까지", "부터", "에게", "으로", "이며", "이고", "라고", "은", "는", "이", "가", "을", "를", "에", "의", "도", "로", "와", "과", "님"
    ]
    /// Words a line is built with, not what it is about. Anything that could
    /// turn the meaning, such as 취소, 보류, or 반대, isn't here.
    private static let frame: Set<String> = [
        "관련", "관련하여", "관련된", "대한", "대해", "위한", "위해", "사항", "내용", "여부", "논의", "고민", "필요", "예정",
        "결정", "결정됨", "결정함", "확정", "확정됨", "확정함", "지정", "확인", "담당자", "담당", "비용", "견적", "금액", "수량"
    ]

    static func told(by text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "." && $0 != "%" }
            .map { withoutEnding($0.trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
            .filter { !$0.isEmpty && !frame.contains($0) }
    }

    private static func withoutEnding(_ word: String) -> String {
        guard let ending = endings.first(where: { word.hasSuffix($0) && word.count > $0.count }) else { return word }
        return String(word.dropLast(ending.count))
    }

    /// The same word, or one of them with more of an ending. A word with a
    /// number has to be the same.
    static func same(_ one: String, _ other: String) -> Bool {
        if one == other { return true }
        guard min(one.count, other.count) >= 2, !(one + other).contains(where: \.isNumber) else { return false }
        return one.hasPrefix(other) || other.hasPrefix(one)
    }
}
