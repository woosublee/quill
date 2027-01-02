import Foundation
import QuillSummaryFormatCore

// #262: editing a saved meeting summary in place, and reverting to the
// generated summary. Synthetic content only.
#if !QUILL_GROUPED_TEST_RUNNER
@main
#endif
struct MeetingSummaryEditingTests {
    static func main() throws {
        try testUneditedSummaryStoresNoEditFields()
        try testSummaryFromBeforeEditingDecodesAsUnedited()
        try testEditKeepsOriginalAndDropsEmptyRows()
        try testLeavingEmptyRowsKeepsOnlyTheFocusedOne()
        try testNewRowButtonGivesWayToFocusedUntypedRow()
        try testRowsAreAddedAndRemovedInPlace()
        try testOnlyTypedTextNeedsSaving()
        try testTheDraftsOwnSaveKeepsTheDraft()
        try testAnotherSummaryReplacesTheDraft()
        try testSameTextWithOtherCheckboxes()
        try testCheckboxesStillSavingWin()
        try testEditKeepsSavedCompletion()
        try testEditKeepsActionWithOnlyOwner()
        try testCompletionOnlyChangeIsNotAnEdit()
        try testSecondEditKeepsFirstOriginal()
        try testEditingBackToOriginalIsNotAnEdit()
        try testRevertRestoresOriginalAndKeepsCompletion()
        try testUneditedSummaryCannotRevert()
        try testEditedSummaryRoundTrips()
        try testVisibleTextIgnoresIDsLinksAndCompletion()
        try testSearchableTextOrderIsPinned()
        print("MeetingSummaryEditingTests passed")
    }

    // An unedited summary writes the same JSON keys as before, so an older
    // Quill still reads it.
    private static func testUneditedSummaryStoresNoEditFields() throws {
        let json = try String(decoding: JSONEncoder().encode(envelope()), as: UTF8.self)
        try expect(!json.contains("editedAt"), "unedited summary has no editedAt key")
        try expect(!json.contains("originalContent"), "unedited summary has no originalContent key")
    }

    private static func testSummaryFromBeforeEditingDecodesAsUnedited() throws {
        let legacy = try JSONEncoder().encode(envelope())
        let decoded = try JSONDecoder().decode(MeetingSummaryEnvelope.self, from: legacy)
        try expect(decoded.editedAt == nil && decoded.originalContent == nil, "legacy summary has no edit")
        try expect(!decoded.isEdited, "legacy summary is not edited")
        try expect(decoded == envelope(), "legacy summary decodes unchanged")
    }

    private static func testEditKeepsOriginalAndDropsEmptyRows() throws {
        let original = envelope()
        var content = original.content
        content.keyPoints[0].text = "Synthetic point, corrected"
        content.keyPoints.append(MeetingSummaryPoint(id: UUID(), text: "  ", sourceQuote: nil))
        content.decisions.append(MeetingSummaryPoint(id: pointID(9), text: "Added decision", sourceQuote: nil))
        content.actionItems.append(action(id: 8, task: "", completed: false))
        content.actionItems.append(action(id: 7, task: "Added action", completed: false))
        content.actionItems[0].owner = "Synthetic owner"

        let date = Date(timeIntervalSince1970: 5_000)
        guard let edited = original.applyingEdit(content, at: date) else {
            throw TestFailure("a text change is an edit")
        }
        try expect(edited.editedAt == date && edited.isEdited, "edit time is recorded")
        try expect(edited.originalContent == original.content, "the generated content is kept")
        try expect(edited.content.keyPoints.map(\.text) == ["Synthetic point, corrected"], "empty point is dropped")
        try expect(edited.content.decisions.map(\.text) == ["Added decision"], "added decision is kept")
        try expect(edited.content.actionItems.map(\.task) == ["Synthetic task", "Added action"], "empty action is dropped")
        try expect(edited.content.actionItems[0].owner == "Synthetic owner", "owner edit is kept")
        try expect(edited.content.actionItems[0].sourceQuote == "Synthetic quote.", "source link stays on an edited row")
    }

    // A new row left without typing goes away once focus leaves it; only the
    // row still being typed in stays.
    private static func testLeavingEmptyRowsKeepsOnlyTheFocusedOne() throws {
        var content = envelope().content
        content.keyPoints.append(MeetingSummaryPoint(id: pointID(5), text: "", sourceQuote: nil))
        content.decisions.append(MeetingSummaryPoint(id: pointID(6), text: " ", sourceQuote: nil))
        content.actionItems.append(action(id: 8, task: "", completed: false))
        var ownerOnly = action(id: 9, task: "", completed: false)
        ownerOnly.owner = "Synthetic owner"
        content.actionItems.append(ownerOnly)

        let focusedPoint = content.removingUntypedRows(except: pointID(5))
        try expect(focusedPoint.keyPoints.map(\.id) == [pointID(1), pointID(5)], "the focused empty point stays")
        try expect(focusedPoint.decisions.isEmpty, "an unfocused empty decision is dropped")
        try expect(
            focusedPoint.actionItems.map(\.id) == [content.actionItems[0].id, pointID(9)],
            "an untyped action is dropped, one with an owner stays"
        )

        let focusedAction = content.removingUntypedRows(except: pointID(8))
        try expect(focusedAction.actionItems.map(\.id).contains(pointID(8)), "the focused empty action stays")
        try expect(focusedAction.keyPoints.map(\.text) == ["Synthetic point"], "an unfocused empty point is dropped")
    }

    // The New Item button gives way only to a new row being typed in, so a
    // row that never got focus still leaves a way to add one.
    private static func testNewRowButtonGivesWayToFocusedUntypedRow() throws {
        var content = envelope().content
        try expect(!content.endsWithFocusedUntypedRow(\.keyPoints, focusedID: pointID(1)), "a typed last row keeps the button")
        try expect(!content.endsWithFocusedUntypedRow(\.decisions, focusedID: nil), "an empty section keeps the button")

        content.keyPoints.append(MeetingSummaryPoint(id: pointID(5), text: "", sourceQuote: nil))
        try expect(content.endsWithFocusedUntypedRow(\.keyPoints, focusedID: pointID(5)), "the focused new row takes its place")
        try expect(!content.endsWithFocusedUntypedRow(\.keyPoints, focusedID: nil), "an unfocused new row keeps the button")

        content.actionItems.append(action(id: 8, task: "", completed: false))
        try expect(content.endsWithFocusedUntypedAction(focusedID: pointID(8)), "the focused new action takes its place")
        content.actionItems[1].dueDate = "Friday"
        try expect(!content.endsWithFocusedUntypedAction(focusedID: pointID(8)), "a due date counts as typing")
    }

    private static func testRowsAreAddedAndRemovedInPlace() throws {
        var content = envelope().content
        let last = content.insertPoint(after: pointID(1), in: \.keyPoints)
        let middle = content.insertPoint(after: pointID(1), in: \.keyPoints, text: "Middle")
        let first = content.insertPoint(before: pointID(1), in: \.keyPoints)
        let appended = content.insertPoint(after: nil, in: \.keyPoints)
        try expect(
            content.keyPoints.map(\.id) == [first, pointID(1), middle, last, appended],
            "rows go right below, right above, and at the end"
        )
        try expect(content.keyPoints.map(\.text) == ["", "Synthetic point", "Middle", "", ""], "a row takes its text")
        try expect(content.keyPoints[2].sourceQuote == nil && content.decisions.isEmpty, "a new row has no source")

        content.removeRowIfUntyped(first)
        content.removeRowIfUntyped(middle)
        content.removePoint(last, from: \.keyPoints)
        try expect(content.keyPoints.map(\.id) == [pointID(1), middle, appended], "a typed row left stays")

        let task = content.actionItems[0].id
        let below = content.insertAction(after: task, task: "Below")
        let above = content.insertAction(before: task)
        let end = content.insertAction(after: nil)
        try expect(content.actionItems.map(\.id) == [above, task, below, end], "actions go in the same places")
        try expect(content.actionItems.map(\.task) == ["", "Synthetic task", "Below", ""], "an action takes its task")
        content.actionItems[0].owner = "Synthetic owner"
        content.removeRowIfUntyped(above)
        content.removeRowIfUntyped(end)
        content.removeAction(below)
        try expect(content.actionItems.map(\.id) == [above, task], "an action with only an owner stays")
    }

    private static func testOnlyTypedTextNeedsSaving() throws {
        let saved = envelope().content
        var draft = saved
        draft.insertPoint(after: nil, in: \.decisions)
        draft.actionItems[0].isCompleted = true
        try expect(!draft.needsSave(over: saved), "an empty row and a checkbox aren't text")
        draft.overview.text = "Typed"
        try expect(draft.needsSave(over: saved), "typed text is saved")
        try expect(MeetingSummaryContent.editSaveDelay == .milliseconds(500), "half a second after the last key")
    }

    // Both apps: a save coming back, even after more typing, never takes
    // away what was typed or the row being typed in.
    private static func testTheDraftsOwnSaveKeepsTheDraft() throws {
        for keepsRows in [true, false] {
            var sent = envelope().content
            sent.overview.text = "First words"
            sent.insertPoint(after: nil, in: \.decisions)
            let own = MeetingSummaryDraftUpdate(
                saved: sent.removingEmptyItems(), draft: sent, sent: [], keepsRowsForSameText: keepsRows)
            try expect(own.draft == sent && !own.isReplaced, "the empty row stays")

            var typing = sent
            typing.overview.text = "First words and more"
            var returned = sent.removingEmptyItems()
            returned.actionItems[0].isCompleted = true
            let late = MeetingSummaryDraftUpdate(
                saved: returned, draft: typing, sent: [sent, typing], keepsRowsForSameText: keepsRows)
            try expect(!late.isReplaced && late.draft.overview.text == "First words and more", "later typing stays")
            try expect(late.draft.decisions.count == 1, "with the row being typed in")
            try expect(late.draft.actionItems[0].isCompleted, "and takes what is checked")
        }
    }

    private static func testAnotherSummaryReplacesTheDraft() throws {
        for keepsRows in [true, false] {
            var draft = envelope().content
            draft.overview.text = "Typed"
            var other = envelope().content
            other.overview.text = "From another device"
            let update = MeetingSummaryDraftUpdate(
                saved: other, draft: draft, sent: [draft], keepsRowsForSameText: keepsRows)
            try expect(update.isReplaced && update.draft == other, "other text wins over the draft")
        }
    }

    // The apps differ here: a checkbox changed elsewhere while an empty row
    // is on screen and nothing was sent.
    private static func testSameTextWithOtherCheckboxes() throws {
        var draft = envelope().content
        draft.insertPoint(after: nil, in: \.decisions)
        let checked = envelope(completed: true).content
        let kept = MeetingSummaryDraftUpdate(saved: checked, draft: draft, sent: [], keepsRowsForSameText: true)
        try expect(!kept.isReplaced && kept.draft.decisions.count == 1, "the iPhone keeps the empty row")
        try expect(kept.draft.actionItems[0].isCompleted, "with the new checkbox")
        let replaced = MeetingSummaryDraftUpdate(saved: checked, draft: draft, sent: [], keepsRowsForSameText: false)
        try expect(replaced.isReplaced && replaced.draft == checked, "the Mac takes the saved summary")
    }

    private static func testCheckboxesStillSavingWin() throws {
        let saved = envelope().content
        let id = saved.actionItems[0].id
        var draft = saved
        draft.actionItems[0].isCompleted = true
        var other = saved
        other.overview.text = "From another device"
        for returned in [saved, other] {
            let update = MeetingSummaryDraftUpdate(
                saved: returned, draft: draft, sent: [], keepsRowsForSameText: true,
                pendingCompletions: [id: true, pointID(9): true])
            try expect(update.draft.actionItems.map(\.isCompleted) == [true], "a checkbox still saving stays checked")
            try expect(update.isReplaced == (returned == other), "it doesn't hide other text")
        }
    }

    // An action with only an owner typed is saved, like it stays on screen.
    private static func testEditKeepsActionWithOnlyOwner() throws {
        let original = envelope()
        var content = original.content
        var ownerOnly = action(id: 9, task: "", completed: false)
        ownerOnly.owner = "Synthetic owner"
        content.actionItems.append(ownerOnly)
        let edited = try required(original.applyingEdit(content, at: Date()))
        try expect(edited.content.actionItems.map(\.id).last == pointID(9), "the owner-only action is saved")
    }

    // Completion is saved through its own path; an edit never changes it.
    private static func testEditKeepsSavedCompletion() throws {
        let original = envelope(completed: true)
        var content = original.content
        content.overview.text = "Synthetic overview, corrected"
        content.actionItems[0].isCompleted = false
        guard let edited = original.applyingEdit(content, at: Date()) else {
            throw TestFailure("overview change is an edit")
        }
        try expect(edited.content.actionItems[0].isCompleted, "saved completion wins over the draft")
    }

    private static func testCompletionOnlyChangeIsNotAnEdit() throws {
        let original = envelope()
        var content = original.content
        content.actionItems[0].isCompleted = true
        content.keyPoints.append(MeetingSummaryPoint(id: UUID(), text: "", sourceQuote: nil))
        try expect(original.applyingEdit(content, at: Date()) == nil, "no text change saves nothing")
    }

    private static func testSecondEditKeepsFirstOriginal() throws {
        let original = envelope()
        var first = original.content
        first.overview.text = "First edit"
        let once = try required(original.applyingEdit(first, at: Date(timeIntervalSince1970: 1)))
        var second = once.content
        second.overview.text = "Second edit"
        let twice = try required(once.applyingEdit(second, at: Date(timeIntervalSince1970: 2)))
        try expect(twice.originalContent == original.content, "the first generated content stays the original")
        try expect(twice.editedAt == Date(timeIntervalSince1970: 2), "latest edit time")
    }

    private static func testRevertRestoresOriginalAndKeepsCompletion() throws {
        let original = envelope()
        var content = original.content
        content.overview.text = "Edited overview"
        content.actionItems.append(action(id: 7, task: "Added action", completed: false))
        var edited = try required(original.applyingEdit(content, at: Date()))
        // Checked after the edit, through the completion path.
        edited.content.actionItems[0].isCompleted = true

        let reverted = try required(edited.revertedToOriginal())
        try expect(reverted.content.overview.text == "Synthetic overview", "overview is the generated one again")
        try expect(reverted.content.actionItems.map(\.task) == ["Synthetic task"], "added rows go away")
        try expect(reverted.content.actionItems[0].isCompleted, "completion stays checked")
        try expect(!reverted.isEdited && reverted.originalContent == nil, "reverted summary is unedited")
    }

    private static func testUneditedSummaryCannotRevert() throws {
        try expect(envelope().revertedToOriginal() == nil, "nothing to revert")
    }

    private static func testEditedSummaryRoundTrips() throws {
        var content = envelope().content
        content.decisions.append(MeetingSummaryPoint(id: pointID(9), text: "Added decision", sourceQuote: nil))
        let edited = try required(envelope().applyingEdit(content, at: Date(timeIntervalSince1970: 7_000)))
        let decoded = try JSONDecoder().decode(
            MeetingSummaryEnvelope.self,
            from: JSONEncoder().encode(edited)
        )
        try expect(decoded == edited, "edited summary survives saving")
    }

    // A regenerated summary counts as the same when the person would see
    // the same text.
    private static func testVisibleTextIgnoresIDsLinksAndCompletion() throws {
        let current = envelope(completed: true).content
        var regenerated = current
        regenerated.keyPoints[0] = MeetingSummaryPoint(id: UUID(), text: "Synthetic point", sourceQuote: nil)
        regenerated.actionItems[0] = action(id: 9, task: "Synthetic task", completed: false)
        try expect(regenerated.hasSameVisibleText(as: current), "IDs, links, and completion don't count")

        var owner = regenerated
        owner.actionItems[0].owner = "Synthetic owner"
        try expect(!owner.hasSameVisibleText(as: current), "an owner counts")
        var moved = regenerated
        moved.decisions = moved.keyPoints
        moved.keyPoints = []
        try expect(!moved.hasSameVisibleText(as: current), "the section a row is in counts")
        try expect(moved.withSourceLinks(from: current) == nil, "different text takes no links")
        let linked = try required(regenerated.withSourceLinks(from: current))
        try expect(linked.keyPoints[0].id == regenerated.keyPoints[0].id, "rows stay")
        try expect(linked.keyPoints[0].sourceQuote == "Synthetic quote.", "links come from the other content")
        try expect(!linked.actionItems[0].isCompleted, "completion stays")
    }

    // Typing the generated text back, even in a re-added row, leaves an
    // unedited summary with nothing to revert. The text is saved as typed.
    private static func testEditingBackToOriginalIsNotAnEdit() throws {
        let original = envelope(completed: true)
        var changed = original.content
        changed.keyPoints[0].text = "Synthetic point, corrected"
        let edited = try required(original.applyingEdit(changed, at: Date()))

        var back = edited.content
        back.keyPoints = [MeetingSummaryPoint(id: pointID(7), text: "Synthetic point", sourceQuote: nil)]
        let unedited = try required(edited.applyingEdit(back, at: Date()))
        try expect(!unedited.isEdited && unedited.originalContent == nil, "back to the generated text is unedited")
        try expect(unedited.content.keyPoints.map(\.text) == ["Synthetic point"], "the typed text is saved")
        try expect(unedited.content.keyPoints[0].id == pointID(7), "the typed row stays")
        try expect(unedited.content.keyPoints[0].sourceQuote == nil, "saved as typed")
        try expect(unedited.content.actionItems[0].isCompleted, "completion stays checked")
        try expect(unedited.revertedToOriginal() == nil, "nothing to revert")
    }

    // MARK: Fixtures

    /// The search text both apps read (#697): overview, key points,
    /// decisions, each action item's task, owner, and due date (done ones
    /// too), then open questions, one per line. Quotes are left out.
    private static func testSearchableTextOrderIsPinned() throws {
        let content = MeetingSummaryContent(
            overview: MeetingSummaryEvidenceText(text: "Overview", sourceQuotes: ["Quote A."]),
            keyPoints: [MeetingSummaryPoint(id: pointID(1), text: "Point", sourceQuote: "Quote B.")],
            decisions: [MeetingSummaryPoint(id: pointID(2), text: "Decision", sourceQuote: nil)],
            actionItems: [
                MeetingSummaryActionItem(
                    id: UUID(uuidString: "00000000-0000-0000-0000-000000000051")!,
                    task: "Task one", owner: "Owner", dueDate: "Friday", sourceQuote: "Quote C.", isCompleted: true
                ),
                MeetingSummaryActionItem(
                    id: UUID(uuidString: "00000000-0000-0000-0000-000000000052")!,
                    task: "Task two", owner: nil, dueDate: nil, sourceQuote: nil, isCompleted: false
                ),
            ],
            openQuestions: [MeetingSummaryPoint(id: pointID(3), text: "Question", sourceQuote: nil)]
        )
        try expect(
            content.searchableText == "Overview\nPoint\nDecision\nTask one\nOwner\nFriday\nTask two\nQuestion",
            "search text order: \(content.searchableText)"
        )
    }

    private static func envelope(completed: Bool = false) -> MeetingSummaryEnvelope {
        MeetingSummaryEnvelope(
            schemaVersion: MeetingSummaryEnvelope.currentSchemaVersion,
            promptVersion: 1,
            generatedAt: Date(timeIntervalSince1970: 2_000),
            sourceFingerprint: String(repeating: "d", count: 64),
            modelID: "summary/model",
            backendKind: .cloud,
            content: MeetingSummaryContent(
                overview: MeetingSummaryEvidenceText(
                    text: "Synthetic overview",
                    sourceQuotes: ["Synthetic quote."]
                ),
                keyPoints: [
                    MeetingSummaryPoint(id: pointID(1), text: "Synthetic point", sourceQuote: "Synthetic quote.")
                ],
                decisions: [],
                actionItems: [
                    MeetingSummaryActionItem(
                        id: UUID(uuidString: "00000000-0000-0000-0000-000000000041")!,
                        task: "Synthetic task",
                        owner: nil,
                        dueDate: nil,
                        sourceQuote: "Synthetic quote.",
                        isCompleted: completed
                    )
                ],
                openQuestions: []
            )
        )
    }

    private static func action(id: Int, task: String, completed: Bool) -> MeetingSummaryActionItem {
        MeetingSummaryActionItem(
            id: pointID(id),
            task: task,
            owner: nil,
            dueDate: nil,
            sourceQuote: nil,
            isCompleted: completed
        )
    }

    private static func pointID(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
    }

    private static func required<T>(_ value: T?) throws -> T {
        guard let value else { throw TestFailure("expected a value") }
        return value
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw TestFailure(message) }
    }

    private struct TestFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
