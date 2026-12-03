import Foundation

/// A note's title is one line on both apps (quill-universal-private#355,
/// #361). A title saved with line breaks, such as one typed into an older
/// multi-line field or a calendar event's title, reads with each run of
/// line breaks as one space, wherever it shows, is saved, or names a file.
public enum NoteTitleText {
    /// The title as one line: every run of line breaks (with the spaces
    /// around it) becomes one space, the ends are trimmed, and spaces inside
    /// a line stay. Nil when nothing is left.
    public static func oneLine(_ title: String?) -> String? {
        guard let title else { return nil }
        let oneLine = title
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return oneLine.isEmpty ? nil : oneLine
    }

    /// Whether the title reads right to left (Hebrew, Arabic), so a title
    /// wider than its field rests at its right end to show its first words
    /// (#866, quill-universal-private#368). Like the Unicode bidi rules P2
    /// and P3, the first strong letter decides: a Hebrew- or Arabic-script
    /// letter, RLM, or ALM is right to left; a letter of any other script or
    /// LRM is left to right. Digits, spaces, punctuation, combining marks, and
    /// text inside an isolate (LRI, RLI, or FSI up to its PDI) are skipped; a title with no
    /// strong letter is left to right.
    public static func startsRightToLeft(_ title: String) -> Bool {
        var isolateDepth = 0
        for scalar in title.unicodeScalars {
            switch scalar {
            case "\u{2066}", "\u{2067}", "\u{2068}": // LRI, RLI, FSI
                isolateDepth += 1
                continue
            case "\u{2069}": // PDI
                isolateDepth = max(0, isolateDepth - 1)
                continue
            default:
                if isolateDepth > 0 { continue }
            }
            // A combining mark (a Hebrew point, an Arabic vowel sign) can be
            // alphabetic, but it isn't a strong letter.
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .enclosingMark: continue
            default: break
            }
            switch scalar {
            case "\u{200F}", "\u{061C}": return true // RLM, ALM
            case "\u{200E}": return false // LRM
            case "\u{0590}"..."\u{08FF}", "\u{FB1D}"..."\u{FDFF}", "\u{FE70}"..."\u{FEFF}",
                 "\u{10800}"..."\u{10FFF}", "\u{1E800}"..."\u{1EFFF}":
                if scalar.properties.isAlphabetic { return true }
            default:
                if scalar.properties.isAlphabetic { return false }
            }
        }
        return false
    }

    /// Where a one-line title field scrolled sideways rests to show the
    /// title's first words: the left end, or, for a right-to-left title
    /// wider than the field, where its first words meet the field's right
    /// edge. `textWidth` is the title's own width, without room for a caret.
    public static func restingScrollOffset(title: String, textWidth: Double, visibleWidth: Double) -> Double {
        let farthest = max(0, textWidth - visibleWidth)
        guard farthest > 0, startsRightToLeft(title) else { return 0 }
        return farthest
    }
}
