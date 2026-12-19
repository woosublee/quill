import Foundation

/// The words that differ between two versions of a text, for marking them in
/// the Keep/Use comparison (#982). Spaces and line breaks don't count.
public struct NoteTextChanges: Equatable, Sendable {
    /// A stretch of one version's text. All pieces joined are the whole text.
    public struct Piece: Equatable, Sendable {
        public let text: String
        public let isChanged: Bool

        public init(text: String, isChanged: Bool) {
            self.text = text
            self.isChanged = isChanged
        }
    }

    public let current: [Piece]
    public let new: [Piece]
    /// How many places differ. Words next to each other are one place.
    public let count: Int

    /// Past this share of changed words, marks would cover the text instead
    /// of pointing at anything.
    static let largestShare = 0.4
    /// The largest stretch compared word by word when it has no word that
    /// appears once in both.
    private static let largestGap = 250_000

    /// Nil when no word differs, or when too many do to mark.
    public static func between(_ current: String, and new: String) -> NoteTextChanges? {
        between(current, and: new, largestShare: largestShare)
    }

    static func between(_ current: String, and new: String, largestShare: Double) -> NoteTextChanges? {
        let currentRanges = wordRanges(current), newRanges = wordRanges(new)
        guard !currentRanges.isEmpty, !newRanges.isEmpty else { return nil }
        var ids: [Substring: Int] = [:]
        func identify(_ text: String, _ ranges: [Range<String.Index>]) -> [Int] {
            ranges.map { range in
                let word = text[range]
                if let id = ids[word] { return id }
                ids[word] = ids.count
                return ids.count - 1
            }
        }
        let a = identify(current, currentRanges), b = identify(new, newRanges)
        var matches: [(Int, Int)] = []
        match(a, 0..<a.count, b, 0..<b.count, into: &matches)

        let changed = a.count + b.count - 2 * matches.count
        guard changed > 0, Double(changed) <= largestShare * Double(a.count + b.count) else { return nil }

        var currentChanges: [Range<Int>] = [], newChanges: [Range<Int>] = []
        var count = 0, nextA = 0, nextB = 0
        for (i, j) in matches + [(a.count, b.count)] {
            if i > nextA { currentChanges.append(nextA..<i) }
            if j > nextB { newChanges.append(nextB..<j) }
            if i > nextA || j > nextB { count += 1 }
            (nextA, nextB) = (i + 1, j + 1)
        }
        return NoteTextChanges(
            current: pieces(current, currentRanges, currentChanges),
            new: pieces(new, newRanges, newChanges),
            count: count
        )
    }

    private static func wordRanges(_ text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start: String.Index?
        for index in text.indices {
            if text[index].isWhitespace {
                if let from = start { ranges.append(from..<index) }
                start = nil
            } else if start == nil {
                start = index
            }
        }
        if let from = start { ranges.append(from..<text.endIndex) }
        return ranges
    }

    private static func pieces(
        _ text: String, _ words: [Range<String.Index>], _ changes: [Range<Int>]
    ) -> [Piece] {
        var pieces: [Piece] = []
        var position = text.startIndex
        for change in changes {
            let from = words[change.lowerBound].lowerBound
            let to = words[change.upperBound - 1].upperBound
            if position < from { pieces.append(Piece(text: String(text[position..<from]), isChanged: false)) }
            pieces.append(Piece(text: String(text[from..<to]), isChanged: true))
            position = to
        }
        if position < text.endIndex { pieces.append(Piece(text: String(text[position...]), isChanged: false)) }
        return pieces
    }

    /// Matches equal words in order: the ends first, then around the words
    /// that appear once in both, then word by word in what is left.
    private static func match(
        _ a: [Int], _ aRange: Range<Int>, _ b: [Int], _ bRange: Range<Int>, into matches: inout [(Int, Int)]
    ) {
        var (a0, a1, b0, b1) = (aRange.lowerBound, aRange.upperBound, bRange.lowerBound, bRange.upperBound)
        while a0 < a1, b0 < b1, a[a0] == b[b0] {
            matches.append((a0, b0))
            a0 += 1
            b0 += 1
        }
        var ending: [(Int, Int)] = []
        while a0 < a1, b0 < b1, a[a1 - 1] == b[b1 - 1] {
            a1 -= 1
            b1 -= 1
            ending.append((a1, b1))
        }
        if a0 < a1, b0 < b1 {
            let anchors = anchors(a, a0..<a1, b, b0..<b1)
            if anchors.isEmpty {
                matchWordByWord(a, a0..<a1, b, b0..<b1, into: &matches)
            } else {
                for (i, j) in anchors {
                    match(a, a0..<i, b, b0..<j, into: &matches)
                    matches.append((i, j))
                    (a0, b0) = (i + 1, j + 1)
                }
                match(a, a0..<a1, b, b0..<b1, into: &matches)
            }
        }
        matches.append(contentsOf: ending.reversed())
    }

    /// Words found exactly once in each, kept where both have them in the
    /// same order.
    private static func anchors(
        _ a: [Int], _ aRange: Range<Int>, _ b: [Int], _ bRange: Range<Int>
    ) -> [(Int, Int)] {
        func once(_ words: [Int], _ range: Range<Int>) -> [Int: Int] {
            var positions: [Int: Int] = [:]
            for index in range { positions[words[index]] = positions[words[index]] == nil ? index : -1 }
            return positions.filter { $0.value >= 0 }
        }
        let inB = once(b, bRange)
        let shared = once(a, aRange)
            .compactMap { word, i in inB[word].map { (i, $0) } }
            .sorted { $0.0 < $1.0 }
        // The longest run that also goes forward in `b`.
        var tails: [Int] = [], previous = [Int](repeating: -1, count: shared.count)
        for index in shared.indices {
            var low = 0, high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if shared[tails[middle]].1 < shared[index].1 { low = middle + 1 } else { high = middle }
            }
            if low > 0 { previous[index] = tails[low - 1] }
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var run: [(Int, Int)] = []
        var index = tails.last ?? -1
        while index >= 0 {
            run.append(shared[index])
            index = previous[index]
        }
        return run.reversed()
    }

    private static func matchWordByWord(
        _ a: [Int], _ aRange: Range<Int>, _ b: [Int], _ bRange: Range<Int>, into matches: inout [(Int, Int)]
    ) {
        let rows = aRange.count, columns = bRange.count
        guard rows * columns <= largestGap else { return }
        let width = columns + 1
        var longest = [Int32](repeating: 0, count: (rows + 1) * width)
        for i in stride(from: rows - 1, through: 0, by: -1) {
            for j in stride(from: columns - 1, through: 0, by: -1) {
                longest[i * width + j] = a[aRange.lowerBound + i] == b[bRange.lowerBound + j]
                    ? longest[(i + 1) * width + j + 1] + 1
                    : max(longest[(i + 1) * width + j], longest[i * width + j + 1])
            }
        }
        var i = 0, j = 0
        while i < rows, j < columns {
            if a[aRange.lowerBound + i] == b[bRange.lowerBound + j] {
                matches.append((aRange.lowerBound + i, bRange.lowerBound + j))
                i += 1
                j += 1
            } else if longest[(i + 1) * width + j] >= longest[i * width + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
    }
}
