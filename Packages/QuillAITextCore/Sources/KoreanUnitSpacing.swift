import Foundation

/// Local models often write a space between a number and its Korean unit
/// ("11 월 26 일", #1055). This takes out only a space the model added.
public enum KoreanUnitSpacing {
    /// The Korean words a text writes after each number and a space, read once
    /// to compare several texts with it.
    public struct Spelling: Sendable {
        fileprivate let words: [String: Set<String>]

        public init(of source: String) {
            words = source.isEmpty ? [:] : spacedWords(in: source)
        }
    }

    /// `text` with each such space removed, except where `source`, the text
    /// the model worked from, writes the same number and unit with the space:
    /// that spelling may mean something else ("404 시 재시도", "2 대 1").
    ///
    /// A unit counts only when nothing but a particle follows it in its word,
    /// so "3 일정" and "2 회의실" stay, as does a word that is also a unit with
    /// a particle ("2 시도", "3 종이"). The spaces inside an occurrence of a
    /// `keeping` term stay too: that is how the person spells it. A missed
    /// space reads better than a wrong join, so what is unclear stays.
    public static func joined(
        _ text: String,
        source: String = "",
        keeping terms: [String] = []
    ) -> String {
        joined(text, source: Spelling(of: source), keeping: terms)
    }

    public static func joined(
        _ text: String,
        source: Spelling,
        keeping terms: [String] = []
    ) -> String {
        let string = text as NSString
        let matches = expression.matches(in: text, range: NSRange(location: 0, length: string.length))
        guard !matches.isEmpty else { return text }
        let kept = terms.flatMap { occurrences(of: $0, in: string) }
        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            let gap = match.range(at: 2)
            let number = plainNumber(string.substring(with: match.range(at: 1)))
            let unit = (3..<match.numberOfRanges).lazy.map { match.range(at: $0) }
                .first { $0.location != NSNotFound }
                .map { string.substring(with: $0) } ?? ""
            // No clock says 404.
            if unit == "시", (Double(number) ?? 0) > 24 { continue }
            if source.words[number]?.contains(where: { $0.hasPrefix(unit) }) == true { continue }
            if kept.contains(where: { $0.location <= gap.location && NSMaxRange(gap) <= NSMaxRange($0) }) { continue }
            result.deleteCharacters(in: gap)
        }
        return result as String
    }

    /// `text` without any space between a digit and Korean, for comparing two
    /// spellings of the same words. It isn't for showing.
    public static func comparable(_ text: String) -> String {
        let characters = Array(text)
        return String(characters.indices.filter { !isSpaceAfterNumber(at: $0, in: characters) }.map { characters[$0] })
    }

    /// Where `text` has `part`, but not from the middle of a number: "1조"
    /// isn't in "11조", nor "5일" in "1.5일".
    public static func range(of part: String, in text: String) -> Range<String.Index>? {
        var start = text.startIndex
        while let found = text.range(of: part, options: .literal, range: start..<text.endIndex) {
            if !cutsNumber(at: found.lowerBound, in: text) { return found }
            start = text.index(after: found.lowerBound)
        }
        return nil
    }

    /// Whether the digit at `index` goes on with a number before it.
    public static func cutsNumber(at index: String.Index, in text: String) -> Bool {
        guard index < text.endIndex, text[index].isNumber, index > text.startIndex else { return false }
        let before = text.index(before: index)
        if text[before].isNumber { return true }
        return (text[before] == "." || text[before] == ",") && before > text.startIndex
            && text[text.index(before: before)].isNumber
    }

    /// Whether the character is one of the spaces between a digit and Korean.
    public static func isSpaceAfterNumber(at index: Int, in characters: [Character]) -> Bool {
        guard characters[index].isWhitespace else { return false }
        var before = index
        while before >= 0, characters[before].isWhitespace { before -= 1 }
        var after = index
        while after < characters.count, characters[after].isWhitespace { after += 1 }
        return before >= 0 && after < characters.count
            && characters[before].isNumber && ("가"..."힣").contains(characters[after])
    }

    /// The Korean words the text writes after each number and a space.
    private static func spacedWords(in text: String) -> [String: Set<String>] {
        let string = text as NSString
        var words: [String: Set<String>] = [:]
        for match in spacedWord.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            words[plainNumber(string.substring(with: match.range(at: 1))), default: []]
                .insert(string.substring(with: match.range(at: 2)))
        }
        return words
    }

    private static func plainNumber(_ number: String) -> String {
        number.replacingOccurrences(of: ",", with: "")
    }

    // A tab separates columns, so only a space counts.
    private static let gap = #"[ \u00A0\u202F]"#
    // A number that isn't part of a name such as v2, Q3, or GPT-4.
    private static let number = #"(?<![A-Za-z_\d])(?<![A-Za-z_\d][.,])(?<![A-Za-z]-)\d+(?:[.,]\d+)*"#

    // Both patterns are fixed, so they always compile.
    private static let spacedWord = try! NSRegularExpression(
        pattern: #"(?<!\d)(?<!\d[.,])(\d+(?:[.,]\d+)*)\s+([가-힣]+)"#
    )

    private static let expression: NSRegularExpression = {
        // The unit and its particle must end the word.
        let wordEnd = #"(?![가-힣ㄱ-ㅎㅏ-ㅣ])"#

        let anyParticle = "(?:에게|한테|에서|에|까지|부터|마다|만큼|보다|처럼|밖에|만|도|의|뿐)"
            + "(?:는|도|의|만|에|이에요|이다|이|은|을|으로|로|예요|입니다|죠)?|입니다|입니까|인데"
        let afterConsonant = "이나|이라고|이라는|이라|이며|이고|이다|이면|이서|이에요|이었다|이었고|이었어요|이죠|이랑|이|은|을|과"
        let afterVowel = "라고|라는|라|예요|였다|였고|였어요|죠|랑|가|는|를|와|나"
        func particles(_ kind: String, _ direction: String) -> String {
            // "두 번째는", "세 시간짜리를": what follows is as after a vowel.
            "(?:(?:째|짜리)(?:\(anyParticle)|\(afterVowel)|로)?|(?:씩|쯤)(?:\(anyParticle)|\(afterConsonant)|으로)?|"
                + "\(anyParticle)|\(kind)|\(direction)(?:는|도|만)?)?"
        }

        // "3 주간" is a span, but "주간 보고" is a weekly report.
        let periodical = "보고|회의|미팅|계획|일정|업무|통계|리포트|매출|실적|뉴스|소식|잡지|신문|운영|현황|점검|브리핑|목표|스케줄|순위|랭킹|동향|공지|정리|요약|식단|날씨"
        // Each unit, without the particles that make another word of it:
        // 회의, 회로, 건의, 시도, 시가, 차도, 주의, 주는, 일과, 조도, 종이.
        let consonant = "시간|주일|년간|개월간|(?:주간|일간)(?!\(gap)+(?:\(periodical)))|시간당|개당|건당"
            + "|(?:천|백|십)?만|(?:천|백|십)?억|천|년|번|층|장|권|원|곳|쪽|문항|학년|호선"
            + "|명|분(?!과)|건(?!의)|종(?!이)"
        let rieul = "개월|월말|월|일(?!과)|살"
        let count = "이상|이하|이내|미만|정도|모두|더"
        let vowel = "년도|년대|년차|회차|주차|일차|월초|페이지|마리|단계|세트|퍼센트|달러|미터|개|초|배"
            + "|가지(?!는|죠)|회(?!의|로)|시(?!도|가)|차(?!도|로)|주(?!의|가|도|로|는)|조(?!의|도)"
            + "|대(?!가|의|\\s*\\d|\(gap)+(?!(?:\(count))\(wordEnd))[가-힣A-Za-z])"
        // "3 만명", "5 천원"
        let scaled = "(?:(?:천|백|십)?만|(?:천|백|십)?억|천)"
        let units = [
            "(\(consonant)|\(scaled)(?:원|명|건(?!의)))" + particles(afterConsonant, "으로"),
            "(\(rieul))" + particles(afterConsonant, "로"),
            "(\(vowel)|\(scaled)개)" + particles(afterVowel, "로"),
            // 도로 and 도의 are words.
            "(도)(?:쯤|씩|까지|예요|입니다)?"
        ].joined(separator: "|")
        // A percent sign joins only before Korean, so other languages stay.
        return try! NSRegularExpression(
            pattern: "(\(number))(\(gap))(?=(?:\(units))\(wordEnd)|(%)(?=[가-힣]))"
        )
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
