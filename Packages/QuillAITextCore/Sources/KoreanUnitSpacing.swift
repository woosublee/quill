import Foundation

/// Local models often write a space between a number and its Korean unit
/// ("11 월 26 일", #1055). This takes out only that space.
public enum KoreanUnitSpacing {
    /// `text` with each such space removed. A unit counts only when nothing
    /// but a particle follows it in its word, so "3 일정" and "2 회의실" stay,
    /// as does a word that is also a unit with a particle ("2 시도", "3 종이").
    /// The spaces inside an occurrence of a `keeping` term stay too: that is
    /// how the person spells it.
    public static func joined(_ text: String, keeping terms: [String] = []) -> String {
        let source = text as NSString
        let gaps = expression.matches(in: text, range: NSRange(location: 0, length: source.length))
            .map { $0.range(at: 1) }
        guard !gaps.isEmpty else { return text }
        let kept = terms.flatMap { occurrences(of: $0, in: source) }
        let result = NSMutableString(string: text)
        for gap in gaps.reversed()
        where !kept.contains(where: { $0.location <= gap.location && NSMaxRange(gap) <= NSMaxRange($0) }) {
            result.deleteCharacters(in: gap)
        }
        return result as String
    }

    private static let expression: NSRegularExpression = {
        // A number that isn't part of a name such as v2 or Q3.
        let number = #"(?<![A-Za-z_\d])(?<![A-Za-z_\d][.,])\d+(?:[.,]\d+)*"#
        let gap = #"([ \t\u00A0\u202F]+)"#
        // The unit and its particle must end the word.
        let wordEnd = #"(?![가-힣ㄱ-ㅎㅏ-ㅣ])"#

        let anyParticle = "(?:에게|에서|에|까지|부터|마다|만큼|보다|처럼|밖에|만|도|의|뿐)(?:는|도|의|만|에|이|은|을|으로|로)?|입니다|입니까"
        let afterConsonant = "이나|이라고|이라는|이라|이며|이고|이다|이에요|이었다|이었고|이랑|이|은|을|과"
        let afterVowel = "라고|라는|라|예요|였다|였고|랑|가|는|를|와|나"
        func particles(_ kinds: String...) -> String {
            // "두 번째는", "세 개씩은": what follows 째 is as after a vowel.
            "(?:째(?:\(anyParticle)|\(afterVowel)|로)?|(?:씩|쯤)(?:\(anyParticle)|\(afterConsonant)|으로)?|"
                + ([anyParticle] + kinds).joined(separator: "|") + ")?"
        }

        // Each unit, without the particles that make another word of it:
        // 회의, 회로, 건의, 시도, 차도, 차로, 주의, 주가, 분과, 종이, and so on.
        let consonant = "시간|주일|(?:천|백|십)?만|(?:천|백|십)?억|천|년|명|번|층|장|권|원|곳|쪽"
            + "|분(?!과)|건(?!의)|종(?!이)"
        let rieul = "개월|월|일|살"
        let vowel = "년도|년대|년차|회차|주차|일차|페이지|가지|마리|개|초|배|조(?!의)"
            + "|회(?!의|로)|시(?!도)|차(?!도|로)|주(?!의|가|도|로)|대(?!가|의|\\s*\\d)"
        // "3 만명", "5 천원"
        let scaled = "(?:(?:천|백|십)?만|(?:천|백|십)?억|천)"
        let units = [
            "(?:\(consonant)|\(scaled)(?:원|명|건))" + particles(afterConsonant, "으로(?:는|도|만)?"),
            "(?:\(rieul))" + particles(afterConsonant, "로(?:는|도|만)?"),
            "(?:\(vowel)|\(scaled)개)" + particles(afterVowel, "로(?:는|도|만)?")
        ]
        // A percent sign joins only before Korean, so other languages stay.
        let unit = "(?:(?:" + units.joined(separator: "|") + ")" + wordEnd + "|%(?=[가-힣]))"
        // The pattern is fixed, so it always compiles.
        return try! NSRegularExpression(pattern: number + gap + "(?=" + unit + ")")
    }()

    private static func occurrences(of term: String, in text: NSString) -> [NSRange] {
        guard !term.isEmpty else { return [] }
        var ranges: [NSRange] = []
        var start = 0
        while start < text.length {
            let found = text.range(
                of: term, options: .caseInsensitive,
                range: NSRange(location: start, length: text.length - start)
            )
            guard found.location != NSNotFound, found.length > 0 else { break }
            ranges.append(found)
            start = NSMaxRange(found)
        }
        return ranges
    }
}
