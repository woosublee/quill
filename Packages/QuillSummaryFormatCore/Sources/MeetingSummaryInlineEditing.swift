import Foundation

// Typing in a saved summary on the Summary tab (#262), the same on both apps:
// adding and removing rows, where New Item goes, when typing is saved, and
// what a summary that changed does to the draft. Each app keeps its fields,
// its focus, and where the caret goes.

/// The summary being typed in, after the saved one changed.
public struct MeetingSummaryDraftUpdate: Equatable, Sendable {
    public let draft: MeetingSummaryContent
    /// The saved summary has other text than the draft and what was sent: it
    /// was regenerated, reverted, or changed on another device. A save still
    /// waiting is dropped, so the old text doesn't come back as an edit.
    public let isReplaced: Bool

    /// - Parameters:
    ///   - saved: the summary as it is saved now.
    ///   - draft: the summary as typed, with rows still empty.
    ///   - sent: drafts already handed over to save. One of them coming back,
    ///     even late, doesn't undo what was typed since.
    ///   - keepsRowsForSameText: when the saved summary has the draft's text
    ///     and only what is checked differs, keep the draft with its empty
    ///     rows (the iPhone). Otherwise it's kept only if the draft was sent
    ///     (the Mac).
    ///   - pendingCompletions: checkboxes still being saved, by action. They
    ///     win over the saved summary.
    public init(
        saved: MeetingSummaryContent,
        draft: MeetingSummaryContent,
        sent: [MeetingSummaryContent],
        keepsRowsForSameText: Bool,
        pendingCompletions: [UUID: Bool] = [:]
    ) {
        let typed = draft.removingEmptyItems()
        let next: MeetingSummaryContent
        if saved == typed {
            // The draft's own save comes back without its empty rows.
            next = draft
            isReplaced = false
        } else if (keepsRowsForSameText && saved.hasSameText(as: typed))
            || sent.contains(where: { saved.hasSameText(as: $0.removingEmptyItems()) }) {
            next = draft.keepingCompletion(from: saved)
            isReplaced = false
        } else {
            next = saved
            isReplaced = true
        }
        self.draft = next.settingCompletion(pendingCompletions)
    }
}

public extension MeetingSummaryContent {
    typealias Points = WritableKeyPath<MeetingSummaryContent, [MeetingSummaryPoint]>

    // MARK: Rows

    /// Adds a row below the row `id`, or at the end, and returns its ID.
    @discardableResult
    mutating func insertPoint(after id: UUID?, in points: Points, text: String = "") -> UUID {
        let point = MeetingSummaryPoint(id: UUID(), text: text, sourceQuote: nil)
        let index = self[keyPath: points].firstIndex { $0.id == id }
        self[keyPath: points].insert(point, at: index.map { $0 + 1 } ?? self[keyPath: points].count)
        return point.id
    }

    /// Adds an empty row above the row `id`, or at the start, and returns
    /// its ID.
    @discardableResult
    mutating func insertPoint(before id: UUID, in points: Points) -> UUID {
        let point = MeetingSummaryPoint(id: UUID(), text: "", sourceQuote: nil)
        self[keyPath: points].insert(point, at: self[keyPath: points].firstIndex { $0.id == id } ?? 0)
        return point.id
    }

    mutating func removePoint(_ id: UUID, from points: Points) {
        self[keyPath: points].removeAll { $0.id == id }
    }

    /// Adds an action below the action `id`, or at the end, and returns its
    /// ID.
    @discardableResult
    mutating func insertAction(after id: UUID?, task: String = "") -> UUID {
        var item = MeetingSummaryActionItem.untyped()
        item.task = task
        let index = actionItems.firstIndex { $0.id == id }
        actionItems.insert(item, at: index.map { $0 + 1 } ?? actionItems.count)
        return item.id
    }

    /// Adds an empty action above the action `id`, or at the start, and
    /// returns its ID.
    @discardableResult
    mutating func insertAction(before id: UUID) -> UUID {
        let item = MeetingSummaryActionItem.untyped()
        actionItems.insert(item, at: actionItems.firstIndex { $0.id == id } ?? 0)
        return item.id
    }

    mutating func removeAction(_ id: UUID) {
        actionItems.removeAll { $0.id == id }
    }

    /// Removes the row or action `id` when it was left with nothing typed. An
    /// action with only an owner or due date stays.
    mutating func removeRowIfUntyped(_ id: UUID) {
        for points in [\MeetingSummaryContent.keyPoints, \.decisions, \.openQuestions] {
            self[keyPath: points].removeAll { $0.id == id && Self.isUntyped($0) }
        }
        actionItems.removeAll { $0.id == id && Self.isUntyped($0) }
    }

    // MARK: New Item

    /// True when the last of `points` is an untyped row being typed in,
    /// standing where New Item would be, so New Item doesn't show.
    func endsWithFocusedUntypedRow(
        _ points: KeyPath<MeetingSummaryContent, [MeetingSummaryPoint]>,
        focusedID: UUID?
    ) -> Bool {
        guard let last = self[keyPath: points].last else { return false }
        return last.id == focusedID && Self.isUntyped(last)
    }

    /// The same as `endsWithFocusedUntypedRow` for action items.
    func endsWithFocusedUntypedAction(focusedID: UUID?) -> Bool {
        guard let last = actionItems.last else { return false }
        return last.id == focusedID && Self.isUntyped(last)
    }

    // MARK: Saving

    /// Typing is saved this long after the last keystroke, like the
    /// transcript.
    static var editSaveDelay: Duration { .milliseconds(500) }

    /// Whether this draft has text to save over `saved`. New empty rows and
    /// checkboxes, which save on their own, aren't.
    func needsSave(over saved: MeetingSummaryContent) -> Bool {
        !removingEmptyItems().hasSameText(as: saved)
    }

    /// The content with the actions in `completion` checked or unchecked.
    func settingCompletion(_ completion: [UUID: Bool]) -> MeetingSummaryContent {
        var copy = self
        for index in copy.actionItems.indices {
            if let isCompleted = completion[copy.actionItems[index].id] {
                copy.actionItems[index].isCompleted = isCompleted
            }
        }
        return copy
    }
}

public extension MeetingSummaryActionItem {
    /// An action with nothing typed yet.
    static func untyped(id: UUID = UUID()) -> MeetingSummaryActionItem {
        MeetingSummaryActionItem(id: id, task: "", owner: nil, dueDate: nil, sourceQuote: nil, isCompleted: false)
    }
}
