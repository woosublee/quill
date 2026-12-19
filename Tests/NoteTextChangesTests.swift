import Foundation
import QuillNoteUI

/// The changed words the Keep/Use comparison marks (#982).
@main
struct NoteTextChangesTests {
    static func main() {
        testMarksTheWordsThatDiffer()
        testAddedAndRemovedWordsAreOnePlaceEach()
        testPiecesJoinToTheWholeText()
        testSpacesAndLineBreaksAreNotChanges()
        testNothingToMark()
        testTooManyChangesAreNotMarked()
        testRepeatedWordsStayInOrder()
        testSplitsIntoTurns()
        testALongTranscriptIsComparedQuickly()
        print("NoteTextChangesTests passed")
    }

    private static func marked(_ pieces: [NoteTextChanges.Piece]) -> [String] {
        pieces.filter(\.isChanged).map(\.text)
    }

    private static func joined(_ pieces: [NoteTextChanges.Piece]) -> String {
        pieces.map(\.text).joined()
    }

    private static func testMarksTheWordsThatDiffer() {
        let changes = NoteTextChanges.between(
            "목록 폭은 그대로 두고 위쪽 막대만 줄여요. 시안을 두 가지 준비해요.",
            and: "목록 너비는 그대로 두고 위쪽 막대만 줄여요. 시안 두 가지를 준비해요."
        )!
        // "두" is in both, so it isn't marked.
        precondition(marked(changes.current) == ["폭은", "시안을", "가지"])
        precondition(marked(changes.new) == ["너비는", "시안", "가지를"])
        precondition(changes.count == 3)
    }

    private static func testAddedAndRemovedWordsAreOnePlaceEach() {
        let added = NoteTextChanges.between("one two three four five", and: "one two new words three four five")!
        precondition(marked(added.current).isEmpty && marked(added.new) == ["new words"] && added.count == 1)
        let removed = NoteTextChanges.between("one two three four five six", and: "two three four five")!
        precondition(marked(removed.current) == ["one", "six"] && marked(removed.new).isEmpty && removed.count == 2)
    }

    private static func testPiecesJoinToTheWholeText() {
        let current = "  First line.\n\nSecond  line stays the same here. "
        let new = "First line.\nSecond line stays the very same here.\n"
        let changes = NoteTextChanges.between(current, and: new)!
        precondition(joined(changes.current) == current && joined(changes.new) == new)
        precondition(marked(changes.new) == ["very"])
    }

    private static func testSpacesAndLineBreaksAreNotChanges() {
        precondition(NoteTextChanges.between("one  two\nthree", and: " one two\n\nthree ") == nil)
    }

    private static func testNothingToMark() {
        precondition(NoteTextChanges.between("", and: "new text") == nil)
        precondition(NoteTextChanges.between("old text", and: " \n") == nil)
        precondition(NoteTextChanges.between("same text", and: "same text") == nil)
    }

    private static func testTooManyChangesAreNotMarked() {
        precondition(NoteTextChanges.between("one two three four", and: "five six seven four") == nil)
        precondition(NoteTextChanges.between("a b c d e f g h i j", and: "a b c d e f g h i z")?.count == 1)
    }

    private static func testRepeatedWordsStayInOrder() {
        let changes = NoteTextChanges.between("yes no yes no yes no yes no", and: "yes no yes yes no yes no no")!
        precondition(joined(changes.current) == "yes no yes no yes no yes no")
        precondition(joined(changes.new) == "yes no yes yes no yes no no")
        precondition(changes.count >= 1)
    }

    /// The turns of a transcript with speakers (#985), in UTF-16 lengths.
    private static func testSplitsIntoTurns() {
        func plain(_ text: String) -> NoteTextChanges.Piece { .init(text: text, isChanged: false) }
        func changed(_ text: String) -> NoteTextChanges.Piece { .init(text: text, isChanged: true) }
        let pieces = [plain("Hi 👋 there "), changed("new words"), plain(" end.\n"), changed("Last")]
        let first = "Hi 👋 there new ".utf16.count, second = "words end.\n".utf16.count
        let turns = NoteTextChanges.split(pieces, lengths: [first, second, "Last".utf16.count])
        precondition(turns == [
            [plain("Hi 👋 there "), changed("new")],
            [changed("words"), plain(" end.")],
            [changed("Last")]
        ], "a change across two turns is marked in both, without the spaces between them")
        precondition(NoteTextChanges.split([plain("  \n ")], lengths: [4]) == [[]], "only spaces draw nothing")
        precondition(NoteTextChanges.split([plain("ab")], lengths: [1, 5, 2]).map { $0.map(\.text).joined() } == ["a", "b", ""],
                     "lengths past the text don't crash")
    }

    /// About three hours of speech, with a word changed in every twenty.
    /// Most words repeat, and some appear once, as in real speech.
    private static func testALongTranscriptIsComparedQuickly() {
        let words = (0..<30_000).map { $0 % 10 == 3 ? "name\($0)" : "word\($0 % 900)" }
        let edited = words.enumerated().map { $0.offset % 20 == 7 ? "other\($0.offset)" : $0.element }
        let start = Date()
        let changes = NoteTextChanges.between(words.joined(separator: " "), and: edited.joined(separator: " "))
        let elapsed = Date().timeIntervalSince(start)
        print("30,000 words: \(changes?.count ?? -1) places in \(String(format: "%.2f", elapsed)) s")
        precondition(changes?.count == 1_500, "every change is found")
        precondition(elapsed < 20, "no text freezes the comparison")
    }
}
