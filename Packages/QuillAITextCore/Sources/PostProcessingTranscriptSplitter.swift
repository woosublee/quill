import Foundation

/// Splits a transcript into chunks of at most `maximumSourceBytes`: by
/// paragraph, then sentence, then word, then character. Below a paragraph, a
/// cut doesn't fall inside a number, URL, or other protected atom while
/// another cut fits.
public struct PostProcessingTranscriptSplitter: Sendable {
    public struct Chunk: Equatable, Sendable {
        public let text: String
    }

    public let maximumSourceBytes: Int

    public init(maximumSourceBytes: Int) {
        self.maximumSourceBytes = maximumSourceBytes
    }

    public func chunks(for source: String) -> [Chunk] {
        guard maximumSourceBytes > 0 else { return [] }
        let paragraphs = source.components(separatedBy: "\n\n")
        let segments = paragraphs.flatMap(splitParagraph)
        return segments.map(Chunk.init(text:))
    }

    private func splitParagraph(_ paragraph: String) -> [String] {
        let trimmedParagraph = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedParagraph.isEmpty else { return [] }
        guard trimmedParagraph.utf8.count > maximumSourceBytes else {
            return [trimmedParagraph]
        }

        let sentences = sentenceFragments(in: trimmedParagraph)
        var chunks: [String] = []
        var current = ""
        for sentence in sentences {
            let trimmedSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedSentence.isEmpty else { continue }
            if trimmedSentence.utf8.count > maximumSourceBytes {
                if !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                chunks.append(contentsOf: splitWordsOrBytes(trimmedSentence))
                continue
            }

            let candidate = current.isEmpty ? trimmedSentence : "\(current) \(trimmedSentence)"
            if candidate.utf8.count <= maximumSourceBytes {
                current = candidate
            } else {
                if !current.isEmpty { chunks.append(current) }
                current = trimmedSentence
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    private func sentenceFragments(in text: String) -> [String] {
        // After a sentence's end: full-width marks, or `.!?` before a space
        // or before Chinese, Japanese, or Korean, often written with none.
        // A dot inside `3.5` or `example.com` ends nothing, so such text
        // stays whole (#1004).
        let pattern = #"(?<=[。！？])(?![.!?。！？])|(?<=[.!?])(?=[\s\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}])"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return [text]
        }
        var fragments: [String] = []
        var start = text.startIndex
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let protected = offsetsInsideAtoms(of: text)
        for match in expression.matches(in: text, range: range)
            where !protected.contains(match.range.location) {
            guard let end = Range(match.range, in: text)?.lowerBound, end > start else { continue }
            fragments.append(String(text[start..<end]))
            start = end
        }
        if start < text.endIndex { fragments.append(String(text[start...])) }
        return fragments
    }

    private func splitWordsOrBytes(_ text: String) -> [String] {
        let words = wordsKeepingAtoms(in: text)
        guard words.count > 1 else { return splitAtSafeByteBoundaries(text) }

        var chunks: [String] = []
        var current = ""
        for word in words {
            if word.utf8.count > maximumSourceBytes {
                if !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                chunks.append(contentsOf: splitAtSafeByteBoundaries(word))
                continue
            }
            let candidate = current.isEmpty ? word : "\(current) \(word)"
            if candidate.utf8.count <= maximumSourceBytes {
                current = candidate
            } else {
                if !current.isEmpty { chunks.append(current) }
                current = word
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// The words of the text. Words of one atom, such as `5 to 8`, stay
    /// together while they fit in a chunk.
    private func wordsKeepingAtoms(in text: String) -> [String] {
        let protected = offsetsInsideAtoms(of: text)
        var words: [Substring] = []
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            if let last = words.last,
               protected.contains(last.endIndex.utf16Offset(in: text)),
               protected.contains(word.startIndex.utf16Offset(in: text)) {
                let joined = text[last.startIndex..<word.endIndex]
                if joined.utf8.count <= maximumSourceBytes {
                    words[words.count - 1] = joined
                    continue
                }
            }
            words.append(word)
        }
        return words.map(String.init)
    }

    /// The UTF-16 offsets a cut must avoid. An atom longer than a chunk has
    /// to be cut somewhere, so it protects nothing.
    private func offsetsInsideAtoms(of text: String) -> IndexSet {
        var offsets = IndexSet()
        for range in ProtectedAtomScanner.ranges(in: text) where range.length > 1 {
            guard (text as NSString).substring(with: range).utf8.count <= maximumSourceBytes else { continue }
            offsets.insert(integersIn: (range.location + 1)..<(range.location + range.length))
        }
        return offsets
    }

    private func splitAtSafeByteBoundaries(_ text: String) -> [String] {
        let protected = offsetsInsideAtoms(of: text)
        let characters = Array(text)
        var offsets = [0]
        for character in characters { offsets.append(offsets[offsets.count - 1] + character.utf16.count) }

        var chunks: [String] = []
        var start = 0
        while start < characters.count {
            var end = start
            var byteCount = 0
            while end < characters.count {
                let characterByteCount = characters[end].utf8.count
                if end > start, byteCount + characterByteCount > maximumSourceBytes { break }
                byteCount += characterByteCount
                end += 1
            }
            if end < characters.count {
                var cut = end
                while cut > start, protected.contains(offsets[cut]) { cut -= 1 }
                if cut > start { end = cut }
            }
            chunks.append(String(characters[start..<end]))
            start = end
        }
        return chunks
    }
}
