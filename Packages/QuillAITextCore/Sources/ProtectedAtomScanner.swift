import Foundation

public enum ProtectedAtomScanner {
    private enum Kind {
        /// URLs, flags, paths, identifiers, code, and email addresses.
        case identifier
        case date
        case number
        case numberRange
        case vocabulary
    }

    private static let patterns: [(pattern: String, kind: Kind)] = [
        (#"https?://\S+"#, .identifier),
        (#"--[A-Za-z][A-Za-z0-9-]*"#, .identifier),
        (#"(?<!\S)/(?:[^\s/]+/)*[^\s/]+"#, .identifier),
        (#"\b[A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_./:-]*\b"#, .identifier),
        (#"`[^`]+`"#, .identifier),
        (#"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#, .identifier),
        (#"(?<![A-Za-z0-9_./:-])\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?(?![A-Za-z0-9_./:-])"#, .date),
        (#"(?<![A-Za-z0-9_/:.-])\d{4}-\d{2}-\d{2}(?![A-Za-z0-9_/:-]|\.\d)"#, .date),
        (#"(?<![A-Za-z0-9_/:.-])(?:\d{4}|\d{1,2})/\d{1,2}/(?:\d{1,2}|\d{2,4})(?![A-Za-z0-9_/:-]|\.\d)"#, .date),
        (#"(?<![A-Za-z0-9_./:-])[-+]?(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+\.\d+|\d+)\s*(?:to|[-–—])\s*[-+]?(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+\.\d+|\d+)(?![A-Za-z0-9_./:-]|\.\d)"#, .numberRange),
        (#"(?<![A-Za-z0-9_./:-])[-+]?(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+\.\d+|\d+)(?![A-Za-z0-9_./:-]|\.\d)"#, .number),
    ]

    public static func atoms(from source: String, vocabulary: [String] = []) -> [String] {
        classifiedAtoms(in: source, numbersIn: source, vocabulary: vocabulary).map(\.text)
    }

    /// The protected atoms of `source` that `output` doesn't have.
    ///
    /// Identifiers must appear exactly. A date or number may be written with
    /// full-width or ASCII digits, and a number with or without thousands
    /// separators; a number written the other way has to be a whole number
    /// of the output, so 1000 isn't found in 1,000,100. A vocabulary term
    /// must keep its spelling, but its case matters only if the source wrote
    /// it with that case.
    ///
    /// The source's own digits anywhere in the output count too, even inside
    /// a longer number: cleanup rightly turns "5 thousand" into "5,000".
    static func missingAtoms(
        from source: String,
        in output: String,
        vocabulary: [String],
        exempting exemptForms: Set<String> = []
    ) -> [String] {
        // A heard form may write its number another way than the source does.
        let exemptNumbers = Set(exemptForms.map(normalizedNumber))
        let foldedSource = foldingFullWidthNumbers(source)
        let foldedOutput = foldingFullWidthNumbers(output)
        var outputNumbers: [Kind: Set<String>] = [:]
        func isWholeNumber(_ text: String, _ kind: Kind, pattern: String) -> Bool {
            let numbers = outputNumbers[kind]
                ?? Set(matches(of: pattern, in: foldedOutput).map(withoutSeparators))
            outputNumbers[kind] = numbers
            return numbers.contains(withoutSeparators(text))
        }
        return classifiedAtoms(in: source, numbersIn: foldedSource, vocabulary: vocabulary)
            .filter { atom in
                let isExempt = switch atom.kind {
                case .identifier, .vocabulary: exemptForms.contains(atom.text.lowercased())
                case .date, .number, .numberRange: exemptNumbers.contains(normalizedNumber(atom.text))
                }
                guard !isExempt else { return false }
                switch atom.kind {
                case .identifier:
                    return !output.contains(atom.text)
                case .date:
                    return !foldedOutput.contains(atom.text)
                case .number:
                    return !foldedOutput.contains(atom.text)
                        && !isWholeNumber(atom.text, .number, pattern: wholeNumberPattern)
                case .numberRange:
                    return !foldedOutput.contains(atom.text)
                        && !isWholeNumber(atom.text, .numberRange, pattern: wholeRangePattern)
                case .vocabulary:
                    if output.contains(atom.text) { return false }
                    return source.contains(atom.text)
                        || !output.localizedCaseInsensitiveContains(atom.text)
                }
            }
            .map(\.text)
    }

    /// Where a cut would break an atom, as UTF-16 ranges. A number or
    /// identifier counts wherever it stands, also before a period or right
    /// after Korean text, where `atoms` skips it.
    static func ranges(in source: String, vocabulary: [String] = []) -> [NSRange] {
        let text = source as NSString
        var ranges = (patterns.map(\.pattern) + [wholeNumberPattern, asciiRunPattern]).flatMap { pattern -> [NSRange] in
            guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
            return expression.matches(in: source, range: NSRange(location: 0, length: text.length)).map(\.range)
        }
        for term in vocabulary where !term.isEmpty {
            var start = 0
            while start < text.length {
                let found = text.range(
                    of: term, options: .caseInsensitive,
                    range: NSRange(location: start, length: text.length - start)
                )
                guard found.location != NSNotFound, found.length > 0 else { break }
                ranges.append(found)
                start = found.location + found.length
            }
        }
        return ranges
    }

    public static func removingAtoms(
        from source: String,
        atoms: [String]? = nil
    ) -> String {
        (atoms ?? self.atoms(from: source)).reduce(source) { result, atom in
            result.replacingOccurrences(of: atom, with: " ")
        }
    }

    private static func classifiedAtoms(
        in source: String,
        numbersIn numberSource: String,
        vocabulary: [String]
    ) -> [(text: String, kind: Kind)] {
        var atoms = patterns.flatMap { entry in
            matches(of: entry.pattern, in: entry.kind == .identifier ? source : numberSource)
                .map { (text: $0, kind: entry.kind) }
        }
        atoms += vocabulary.filter { term in
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && source.localizedCaseInsensitiveContains(trimmed)
        }.map { (text: $0, kind: .vocabulary) }

        var seen = Set<String>()
        return atoms.filter { seen.insert($0.text.lowercased()).inserted }
    }

    // A number of the output is read wherever it stands: before a period, a
    // unit, or a Korean counter, but never as part of a longer number.
    private static let number = #"(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?"#
    private static let numberStart = #"(?<!\d)(?<!\d[.,])"#
    private static let numberEnd = #"(?!\d)(?![.,]\d)"#
    private static let sign = #"(?:(?<![\p{L}\d.,)])[-+])?"#
    private static let wholeNumberPattern = sign + numberStart + number + numberEnd
    private static let wholeRangePattern = sign + numberStart + number
        + #"\s*(?:to|[-–—])\s*[-+]?"# + number + numberEnd

    private static let asciiRunPattern = #"[A-Za-z0-9_]+(?:[._/:@-]+[A-Za-z0-9_]+)*"#

    /// The text with its full-width digits folded, and without the commas of
    /// each number that has thousands separators.
    private static func normalizedNumber(_ text: String) -> String {
        let folded = foldingFullWidthNumbers(text).lowercased()
        return matches(of: #"(?<![\d,.])\d{1,3}(?:,\d{3})+(?![\d,])"#, in: folded).reduce(folded) {
            $0.replacingOccurrences(of: $1, with: withoutSeparators($1))
        }
    }

    private static func withoutSeparators(_ number: String) -> String {
        number.replacingOccurrences(of: ",", with: "")
    }

    /// Full-width digits as ASCII ones, with the full-width comma or period
    /// between two of them.
    private static func foldingFullWidthNumbers(_ text: String) -> String {
        let fullWidthDigits: ClosedRange<UInt32> = 0xFF10...0xFF19
        let scalars = Array(text.unicodeScalars)
        guard scalars.contains(where: { fullWidthDigits.contains($0.value) }) else { return text }
        var folded = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            let isBetweenDigits = index > 0 && index + 1 < scalars.count
                && fullWidthDigits.contains(scalars[index - 1].value)
                && fullWidthDigits.contains(scalars[index + 1].value)
            // Full-width forms are their ASCII characters moved by 0xFEE0.
            if fullWidthDigits.contains(scalar.value)
                || (isBetweenDigits && (scalar.value == 0xFF0C || scalar.value == 0xFF0E)),
                let ascii = Unicode.Scalar(scalar.value - 0xFEE0) {
                folded.append(ascii)
            } else {
                folded.append(scalar)
            }
        }
        return String(folded)
    }

    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: range).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }
}
