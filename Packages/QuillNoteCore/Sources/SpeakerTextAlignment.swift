import Foundation

/// Finds which character of one text matches each character of another, so
/// speakers found on one transcript can be placed on a different one: the
/// timed words on the note's transcript, or the old transcript's speakers on
/// an edited or retranscribed one (#190). Spaces, punctuation, and case don't
/// count. Long texts are matched at runs that appear once in both, and only
/// the gaps between those are compared character by character.
enum SpeakerTextAlignment {
    private static let runLength = 6
    private static let shortestRun = 4
    private static let largestGap = 1_500_000

    /// For each character of `target`, the index in `source` it matches or
    /// sits next to, in order, and how many match in runs. Nil only when
    /// `source` is empty.
    static func align(_ target: [Character], to source: [Character]) -> (indices: [Int], matched: Int)? {
        guard !source.isEmpty else { return nil }
        guard !target.isEmpty else { return ([], 0) }
        if target == source { return (Array(target.indices), target.count) }
        var matches = [Int?](repeating: nil, count: target.count)

        var start = 0
        while start < min(source.count, target.count), source[start] == target[start] {
            matches[start] = start
            start += 1
        }
        var sourceEnd = source.count, targetEnd = target.count
        while sourceEnd > start, targetEnd > start, source[sourceEnd - 1] == target[targetEnd - 1] {
            sourceEnd -= 1
            targetEnd -= 1
            matches[targetEnd] = sourceEnd
        }

        var previous = (source: start, target: start)
        for anchor in anchors(source: source, target: target, from: start, sourceEnd: sourceEnd, targetEnd: targetEnd) {
            // Anchors can overlap; take only what is still ahead in both.
            let skipped = max(0, max(previous.source - anchor.source, previous.target - anchor.target))
            guard skipped < runLength else { continue }
            let from = (source: anchor.source + skipped, target: anchor.target + skipped)
            matchGap(source, previous.source..<from.source, target, previous.target..<from.target, into: &matches)
            for offset in 0..<(runLength - skipped) { matches[from.target + offset] = from.source + offset }
            previous = (anchor.source + runLength, anchor.target + runLength)
        }
        matchGap(source, previous.source..<sourceEnd, target, previous.target..<targetEnd, into: &matches)
        return (filled(matches, sourceCount: source.count), matchedInRuns(matches, sourceCount: source.count))
    }

    /// How many characters match with their neighbours. Single letters match
    /// here and there in any two texts of the same script. A text shorter than
    /// a run counts when all of it is there.
    private static func matchedInRuns(_ matches: [Int?], sourceCount: Int) -> Int {
        let shortest = min(shortestRun, sourceCount, matches.count)
        var total = 0, length = 0
        var previous: Int?
        for match in matches + [nil] {
            if let match, let previous, match == previous + 1 {
                length += 1
            } else {
                if length >= shortest { total += length }
                length = match == nil ? 0 : 1
            }
            previous = match
        }
        return total
    }

    private struct Anchor { let source: Int; let target: Int }

    /// Runs found exactly once in each text, kept where both texts have them
    /// in the same order.
    private static func anchors(
        source: [Character], target: [Character], from start: Int, sourceEnd: Int, targetEnd: Int
    ) -> [Anchor] {
        guard sourceEnd - start >= runLength, targetEnd - start >= runLength else { return [] }
        func uniqueRuns(_ text: [Character], _ end: Int) -> [String: Int] {
            var positions: [String: Int] = [:]
            for index in start...(end - runLength) {
                let run = String(text[index..<(index + runLength)])
                positions[run] = positions[run] == nil ? index : -1
            }
            return positions.filter { $0.value >= 0 }
        }
        let inSource = uniqueRuns(source, sourceEnd)
        let candidates = uniqueRuns(target, targetEnd)
            .compactMap { run, position in inSource[run].map { Anchor(source: $0, target: position) } }
            .sorted { $0.target < $1.target }

        // The longest run of anchors that also goes forward in the source.
        var tails: [Int] = []
        var before = [Int](repeating: -1, count: candidates.count)
        for (index, anchor) in candidates.enumerated() {
            var low = 0, high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if candidates[tails[middle]].source < anchor.source { low = middle + 1 } else { high = middle }
            }
            if low > 0 { before[index] = tails[low - 1] }
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var chain: [Anchor] = []
        var index = tails.last ?? -1
        while index >= 0 {
            chain.append(candidates[index])
            index = before[index]
        }
        return chain.reversed()
    }

    /// The longest common subsequence of a small gap. A gap too large to
    /// compare is left to `filled`, which spreads it evenly.
    private static func matchGap(
        _ source: [Character], _ sourceRange: Range<Int>,
        _ target: [Character], _ targetRange: Range<Int>,
        into matches: inout [Int?]
    ) {
        let rows = sourceRange.count, columns = targetRange.count
        guard rows > 0, columns > 0, rows * columns <= largestGap else { return }
        let width = columns + 1
        var lengths = [Int32](repeating: 0, count: (rows + 1) * width)
        for row in stride(from: rows - 1, through: 0, by: -1) {
            for column in stride(from: columns - 1, through: 0, by: -1) {
                lengths[row * width + column] =
                    source[sourceRange.lowerBound + row] == target[targetRange.lowerBound + column]
                    ? lengths[(row + 1) * width + column + 1] + 1
                    : max(lengths[(row + 1) * width + column], lengths[row * width + column + 1])
            }
        }
        var row = 0, column = 0
        while row < rows, column < columns {
            if source[sourceRange.lowerBound + row] == target[targetRange.lowerBound + column] {
                matches[targetRange.lowerBound + column] = sourceRange.lowerBound + row
                row += 1
                column += 1
            } else if lengths[(row + 1) * width + column] >= lengths[row * width + column + 1] {
                row += 1
            } else {
                column += 1
            }
        }
    }

    /// Characters without a match are spread evenly between the matches
    /// around them.
    private static func filled(_ matches: [Int?], sourceCount: Int) -> [Int] {
        var result = [Int](repeating: 0, count: matches.count)
        var index = 0
        var last = -1
        while index < matches.count {
            if let match = matches[index] {
                result[index] = match
                last = match
                index += 1
                continue
            }
            var end = index
            while end < matches.count, matches[end] == nil { end += 1 }
            let next = end < matches.count ? matches[end]! : sourceCount
            let room = next - last - 1
            let count = end - index
            for offset in 0..<count {
                let position = room > 0 ? last + 1 + offset * room / count : max(last, 0)
                result[index + offset] = min(max(position, 0), sourceCount - 1)
            }
            index = end
        }
        return result
    }
}
