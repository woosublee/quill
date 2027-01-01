import Foundation

/// A small model that loses its way writes the same words up to its reply
/// limit. Its reply "repeats itself" when the end holds nothing but one phrase,
/// at least seven times in a row and about 400 bytes long, so a word someone
/// really said a few times stays.
public enum RepeatedText {
    static let longestUnit = 250
    static let minimumRepeats = 7
    static let minimumBytes = 400

    /// The text with the repeated phrase kept once, or nil when the text
    /// doesn't repeat itself.
    public static func collapsed(_ text: String) -> String? {
        let characters = Array(text)
        for unit in 1...longestUnit where characters.count > unit * (minimumRepeats - 1) {
            var start = characters.count - unit
            while start > 0, characters[start - 1] == characters[start - 1 + unit] { start -= 1 }
            // The space after the last phrase may be trimmed, so the text can be
            // a little shorter than when `RepeatedTailDetector` stopped it.
            guard characters.count - start >= unit * minimumRepeats - 4,
                  String(characters[start...]).utf8.count >= minimumBytes - 8 else { continue }
            func endsSentence(_ index: Int) -> Bool {
                ".!?。".contains(characters[index])
                    && (index + 1 == characters.count || characters[index + 1].isWhitespace)
            }
            // When the words before end like the phrase does, the repeat seems
            // to start inside it. Keep up to the next sentence end, if any.
            var end = start + unit - 1
            while end > start, characters[end].isWhitespace { end -= 1 }
            if !endsSentence(end) {
                end = (end..<min(end + unit, characters.count)).first(where: endsSentence) ?? end
            }
            return String(characters[...end]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
}

/// Watches a reply as it is written and tells when it only repeats itself, so
/// the model can be stopped there. `RepeatedText.collapsed` finds every reply
/// this stopped, unless its blank ending was trimmed first.
public struct RepeatedTailDetector: Sendable {
    private static let checkInterval = 64
    private var tail: [UInt8] = []
    private var unchecked = 0

    public init() {}

    /// Whether a text repeats itself anywhere, not only at its end: a faithful
    /// reply to it would be stopped too.
    public static func finds(in text: String) -> Bool {
        let bytes = Array(text.utf8)
        return (1...RepeatedText.longestUnit).contains { unit in
            let length = max(unit * RepeatedText.minimumRepeats, RepeatedText.minimumBytes)
            guard bytes.count >= length else { return false }
            var matched = 0
            for index in unit..<bytes.count {
                matched = bytes[index] == bytes[index - unit] ? matched + 1 : 0
                if matched >= length - unit { return true }
            }
            return false
        }
    }

    /// Adds text and returns true when the end holds nothing but repeats.
    public mutating func append(_ text: String) -> Bool {
        tail.append(contentsOf: text.utf8)
        unchecked += text.utf8.count
        guard unchecked >= Self.checkInterval else { return false }
        unchecked = 0
        let window = RepeatedText.longestUnit * RepeatedText.minimumRepeats
        if tail.count > window { tail.removeFirst(tail.count - window) }
        return (1...RepeatedText.longestUnit).contains { unit in
            let length = max(unit * RepeatedText.minimumRepeats, RepeatedText.minimumBytes)
            // A JSON list of equal items is closed by the reply's schema and its
            // repeats are dropped later, so that reply is still useful.
            guard tail.count >= length, !tail.suffix(unit).contains(UInt8(ascii: "{")) else { return false }
            return (tail.count - length + unit..<tail.count).allSatisfy { tail[$0] == tail[$0 - unit] }
        }
    }
}
