import Foundation
import QuillNoteUI

/// What the Keep/Use comparison marks between two summaries (#992).
@main
struct NoteSummaryMarksTests {
    typealias Item = NoteSummaryMarks.Item

    static func main() {
        testSameSummariesHaveNoMarks()
        testAlikeItemsCountOnce()
        testNewAndGoneItems()
        testTheOverviewIsOneItem()
        testOwnerAndDueDate()
        testItemsThatMoved()
        testTheMostAlikeGoTogether()
        testSectionsAreComparedApart()
        testEmptySections()
        print("NoteSummaryMarksTests passed")
    }

    private static func item(_ text: String, _ detail: String? = nil) -> Item { Item(id: UUID(), text: text, detail: detail) }

    private static func count(_ current: [[Item]], _ new: [[Item]]) -> Int {
        NoteSummaryMarks.between(current, and: new).count
    }

    private static func testSameSummariesHaveNoMarks() {
        let texts = [["overview text"], ["first point", "second point"]]
        precondition(count(texts.map { $0.map { item($0) } }, texts.map { $0.map { item($0) } }) == 0, "ids don't matter")
        precondition(count([[item("one  two\nthree")]], [[item("one two three")]]) == 0, "spaces don't count")
    }

    private static func testAlikeItemsCountOnce() {
        precondition(count(
            [[], [item("목록 폭은 그대로 두고 위쪽 도구 막대만 줄여요.")]],
            [[], [item("목록 너비는 그대로 두고 위쪽 도구 막대만 줄여요.")]]) == 1)
    }

    private static func testNewAndGoneItems() {
        let shared = "접근성 대비는 따로 한 번 더 확인해요."
        precondition(count([[item(shared)]], [[item(shared), item("온보딩 문구는 다음 주에 정리해요.")]]) == 1)
        precondition(count([[item(shared), item("색상은 지금 토큰을 써요.")]], [[item(shared)]]) == 1)
        precondition(count([[item("a b c d"), item("e f g h")]], [[item("i j k l"), item("m n o p"), item("q")]]) == 5,
                     "nothing alike: each is gone or new")
    }

    private static func testTheOverviewIsOneItem() {
        precondition(count([[item("completely old words here")]], [[item("another thing was said")]]) == 1)
    }

    private static func testOwnerAndDueDate() {
        precondition(count([[item("시안 준비", "디자인 · 금요일")]], [[item("시안 준비", "디자인 · 금요일")]]) == 0)
        precondition(count([[item("시안 준비", "디자인 · 금요일")]], [[item("시안 준비", "개발 · 월요일")]]) == 1)
        // Only a due date was added: the owner isn't marked.
        let before = item("시안 준비", "담당자 민수"), after = item("시안 준비", "담당자 민수 · 기한 금요일")
        let marks = NoteSummaryMarks.between([[before]], and: [[after]])
        precondition(marks.markedDetail(of: before.id).isEmpty && marks.markedDetail(of: after.id) == ["· 기한 금요일"],
                     "\(marks.markedDetail(of: after.id))")
        precondition(marks.markedText(of: after.id).isEmpty && marks.count == 1)
        let gained = item("시안 준비", "담당자 민수")
        precondition(NoteSummaryMarks.between([[item("시안 준비")]], and: [[gained]]).markedDetail(of: gained.id) == ["담당자 민수"])
    }

    private static func testItemsThatMoved() {
        precondition(count([[item("one"), item("two"), item("three")]], [[item("three"), item("one"), item("two")]]) == 0,
                     "the order isn't a change")
        precondition(count([[item("same"), item("same")]], [[item("same")]]) == 1, "a repeated item is matched once")
    }

    /// The first old item is a little like the new one; the second is almost it.
    private static func testTheMostAlikeGoTogether() {
        let friday = item("Ship the beta to testers on Friday"), monday = item("Ship the beta to customers on Monday")
        let edited = item("Ship the beta to customers on Monday morning"), other = item("Hire one more designer soon")
        let marks = NoteSummaryMarks.between([[friday, monday]], and: [[edited, other]])
        precondition(marks.markedText(of: edited.id) == ["morning"], "\(marks.markedText(of: edited.id))")
        precondition(marks.markedText(of: monday.id).isEmpty, "only the new side has the added word")
        precondition(marks.markedText(of: friday.id) == [friday.text] && marks.markedText(of: other.id) == [other.text])
        precondition(marks.count == 3)
        // The same task twice, in the other order.
        let kim = item("Send feedback", "Kim · Friday"), lee = item("Send feedback", "Lee · Monday")
        precondition(count([[kim, lee]], [[item(lee.text, lee.detail), item(kim.text, kim.detail)]]) == 0)
    }

    private static func testSectionsAreComparedApart() {
        precondition(count([[item("ship on Friday")], []], [[], [item("ship on Friday")]]) == 2, "gone from one, new in the other")
    }

    private static func testEmptySections() {
        precondition(count([], []) == 0 && count([[]], [[], []]) == 0)
        precondition(count([], [[item("new")]]) == 1)
    }
}
