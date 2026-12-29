import Foundation

/// What a speech model wrote for one piece of a recording, and whether the
/// piece should be heard again in halves. Every on-device model that is asked
/// piece by piece follows it: a reply that hit its limit or repeats itself has
/// left out the speech after it.
public struct TranscriptionPieceReply: Equatable, Sendable {
    /// Halves of halves; after that the piece keeps what was written.
    public static let maximumSplitDepth = 2

    /// The model's text, a repeated phrase kept once and the instruction it was
    /// given taken out.
    public let text: String
    /// The reply hit its limit or repeats itself.
    public let isIncomplete: Bool

    /// `instruction` is what the model was asked, which it sometimes writes
    /// into the transcript. Pass `text` as the model wrote it: a reply that
    /// ends in endless blank space only shows it before trimming.
    public init(text: String, hitLimit: Bool, instruction: String? = nil) {
        let collapsed = RepeatedText.collapsed(text)
        isIncomplete = hitLimit || collapsed != nil
        self.text = Self.removing(instruction, from: collapsed ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func shouldSplit(depth: Int, frameCount: Int) -> Bool {
        isIncomplete && depth < Self.maximumSplitDepth && frameCount >= 2
    }

    /// The halves' texts as the piece's one text.
    public static func joined(_ halves: [String]) -> String {
        halves.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Takes out the instruction's sentences, only when its longest one is
    /// there word for word.
    private static func removing(_ instruction: String?, from text: String) -> String {
        let sentences = (instruction ?? "").split(separator: ".")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) + "." }
            .filter { $0.count > 1 }
        guard let longest = sentences.max(by: { $0.count < $1.count }), text.contains(longest) else { return text }
        return sentences.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
            .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
