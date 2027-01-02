import Foundation
import QuillNoteCore

/// The note list's search, shared with the iPhone app: what it reads and how
/// it compares. Synthetic text only.
@main
struct NoteSearchTests {
    static func main() {
        testCaseAndAccentsAreIgnored()
        testEveryFieldCounts()
        testOnlyInSummary()
        testTheMacIgnoresLineBreaksOnlyInTitles()
        testTheIPhoneIgnoresWhitespaceEverywhere()
        testTheSummaryIsReadOnlyWhenItDecides()
        print("NoteSearchTests passed")
    }

    static let modes: [NoteSearchQuery.Whitespace] = [.titles, .everywhere]

    static let note = NoteSearchFields(
        customTitle: "Quarterly Planning", calendarTitle: "주간 회의", transcript: "Café menu\nand the roadmap")

    static func testCaseAndAccentsAreIgnored() {
        for mode in modes {
            for typed in ["CAFE", "café", "  Roadmap\n", "quarterly", "회의"] {
                precondition(note.matches(NoteSearchQuery(typed, whitespace: mode), summary: nil), "\(mode) \(typed)")
            }
            precondition(!note.matches(NoteSearchQuery("budget", whitespace: mode), summary: nil))
            let query = NoteSearchQuery("cafe", whitespace: mode)
            precondition(query.isFound(in: "CAFÉ") && !query.isFound(in: "") && !query.isFound(in: nil))
        }
    }

    static func testEveryFieldCounts() {
        for mode in modes {
            let query = NoteSearchQuery("needle", whitespace: mode)
            precondition(NoteSearchFields(customTitle: "A needle", calendarTitle: nil, transcript: "").matches(query, summary: nil))
            precondition(NoteSearchFields(customTitle: nil, calendarTitle: "A needle", transcript: "").matches(query, summary: nil))
            precondition(NoteSearchFields(customTitle: nil, calendarTitle: nil, transcript: "A needle").matches(query, summary: nil))
            let empty = NoteSearchFields(customTitle: nil, calendarTitle: nil, transcript: "")
            precondition(empty.matches(query, summary: "A needle") && !empty.matches(query, summary: nil))
            let nothing = NoteSearchQuery(" \n ", whitespace: mode)
            precondition(nothing.isEmpty && empty.matches(nothing, summary: nil), "every note shows without a query")
        }
    }

    static func testOnlyInSummary() {
        for mode in modes {
            func only(_ typed: String, _ summary: String?) -> Bool {
                note.matchesOnlyInSummary(NoteSearchQuery(typed, whitespace: mode), summary: summary)
            }
            precondition(only(" VENDOR ", "Vendor comparison"))
            precondition(!only("roadmap", "Roadmap review"), "the transcript has it too")
            precondition(!only("quarterly", "Quarterly review") && !only("주간", "주간 요약"), "a title has it too")
            precondition(!only("vendor", nil) && !only("pricing", "Vendor comparison") && !only("  ", "Vendor comparison"))
        }
    }

    static func testTheMacIgnoresLineBreaksOnlyInTitles() {
        func matches(_ fields: NoteSearchFields, _ typed: String, summary: String? = nil) -> Bool {
            fields.matches(NoteSearchQuery(typed, whitespace: .titles), summary: summary)
        }
        let titled = NoteSearchFields(customTitle: "Quarterly\nPlanning", calendarTitle: nil, transcript: "")
        precondition(matches(titled, "quarterly planning") && matches(titled, "Quarterly\nPlanning"))
        precondition(!matches(note, "menu and"), "a transcript matches as it's written")
        precondition(matches(note, "menu\nand"))
        precondition(!matches(note, "budget", summary: "bud\nget") && !matches(note, "plan b", summary: "plan\nb"))
        precondition(!matches(note, "planning 주간"), "each field on its own")
        precondition(NoteSearchQuery.Whitespace.titles.comparable(" a \n b") == " a \n b")
    }

    static func testTheIPhoneIgnoresWhitespaceEverywhere() {
        let mode = NoteSearchQuery.Whitespace.everywhere
        func query(_ typed: String) -> NoteSearchQuery { NoteSearchQuery(typed, whitespace: mode) }
        precondition(query(" menu \n\t and ").text == "menu and" && query("a  b") == query("a\nb"))
        precondition(note.matches(query("menu   and"), summary: nil))
        precondition(note.matches(query("plan b"), summary: "plan\n b"))
        precondition(note.matchesOnlyInSummary(query("plan b"), summary: "plan\n b"))
        precondition(note.matches(query("planning 주간"), summary: nil), "the fields are one text")
        // What a list keeps for each note gives the same answer.
        let kept = note.searchText(summary: "Plan\nB")
        precondition(kept == "Quarterly Planning 주간 회의 Café menu and the roadmap Plan B")
        precondition(query("plan  b").isFound(in: kept) && !query("pricing").isFound(in: kept))
    }

    static func testTheSummaryIsReadOnlyWhenItDecides() {
        var reads = 0
        func summary() -> String? {
            reads += 1
            return "Vendor"
        }
        precondition(note.matches(NoteSearchQuery("roadmap", whitespace: .titles), summary: summary()))
        precondition(note.matches(NoteSearchQuery("", whitespace: .titles), summary: summary()))
        precondition(!note.matchesOnlyInSummary(NoteSearchQuery("roadmap", whitespace: .titles), summary: summary()))
        precondition(reads == 0, "a list doesn't decode summaries it doesn't need")
        precondition(note.matches(NoteSearchQuery("vendor", whitespace: .titles), summary: summary()) && reads == 1)
    }
}
