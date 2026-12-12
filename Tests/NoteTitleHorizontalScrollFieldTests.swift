import Foundation

@main
struct NoteTitleHorizontalScrollFieldTests {
    static func main() throws {
        try testDetailTitleUsesHorizontallyScrollableField()
        try testHorizontallyScrollableTitleFieldDefinesSingleLineAppKitWrapper()
        try testTitleFieldClampsSelectionAfterProgrammaticTextShrink()
        try testTitleFieldDelegatesHorizontalWheelAndMapsVerticalWheel()
        try testTitleFieldUsesSafeResizeAndSharedScrollBounds()
        try testTitleFieldClampsClipOriginAfterDocumentWidthChanges()
        try testOpeningANoteShowsItsTitleWithoutSavingIt()
        try testTitleRestsAtItsFirstWords()
        print("NoteTitleHorizontalScrollFieldTests passed")
    }

    private static func testDetailTitleUsesHorizontallyScrollableField() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let header = sourceBlock(
            in: source,
            from: "private var noteHeader: some View",
            to: "\n            if let suggestedCalendarTitle"
        )

        precondition(header.contains("HorizontallyScrollableTitleField("))
        // The same date the list names an untitled note by.
        precondition(header.contains("placeholder: NoteTitleResolver.dateTitle(for: item),"))
        precondition(header.contains("text: $titleEditor.draft"))
        precondition(!header.contains("TextField(\n                item.timestamp.formatted(date: .long, time: .shortened),\n                text: $titleEditor.draft"))
        precondition(header.contains(".onChange(of: titleEditor.draft)"))
        precondition(source.contains("appState.updateHistoryItemTitle(id: commit.noteID, title: commit.title ?? \"\")"))
        precondition(header.contains(".overrideCursor(.iBeam)"))
    }

    // #866: a right-to-left title wider than the field opens, and returns
    // after editing, at its first words (the shared `NoteTitleText` rule).
    // A new title rests there too, and a width change does unless the
    // person scrolled it; typing follows the caret instead.
    private static func testTitleRestsAtItsFirstWords() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let scrollView = sourceBlock(in: source, from: "private final class TitleHorizontalScrollView", to: "\n/// A text view that keeps")
        precondition(scrollView.contains("NoteTitleText.restingScrollOffset("))
        precondition(scrollView.contains("guard evenWhileEditing || window?.firstResponder !== textView else { return }"))
        precondition(scrollView.contains("if !scrolledSinceRest { restAtTitleStart() }"), "a width change rests unless scrolled")
        let resting = sourceBlock(in: scrollView, from: "func restAtTitleStart(", to: "\n    }")
        precondition(resting.contains("scrolledSinceRest = false"))
        let wheel = sourceBlock(in: scrollView, from: "override func scrollWheel(with event: NSEvent)", to: "\n    }")
        precondition(wheel.contains("if contentView.bounds.origin.x != before { scrolledSinceRest = true }"), "a sideways wheel counts only when it moved the title")
        let sideways = sourceBlock(in: scrollView, from: "private func scrollHorizontally(by delta: CGFloat)", to: "\n    }")
        precondition(sideways.contains("if nextX != contentView.bounds.origin.x { scrolledSinceRest = true }"), "a vertical wheel mapped sideways counts too, when it moves")
        precondition(scrollView.contains("textWidth: Double(textView.measuredTextWidth)"), "the first words meet the right edge, not the caret room")
        let field = sourceBlock(in: source, from: "private struct HorizontallyScrollableTitleField", to: "\nprivate final class TitleHorizontalScrollView")
        precondition(field.contains("func textDidEndEditing(_ notification: Notification)"))
        precondition(field.contains("restAtTitleStart(evenWhileEditing: true)"), "editing ends at the first words")
        precondition(field.contains("// A new title (another note, a sync) shows its first words.\n            scrollView.restAtTitleStart()"))
    }

    // #361: opening a note whose saved title has line breaks shows it on one
    // line without saving it (the title field clock stays). The field changes
    // from outside only through `updateTitleEditor`, which marks the text as
    // not typed, so `.onChange(of: titleEditor.draft)` skips the save for it.
    private static func testOpeningANoteShowsItsTitleWithoutSavingIt() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let apply = sourceBlock(in: source, from: "private func updateTitleEditor(", to: "\n    }")
        precondition(apply.contains("appliedOutsideTitle = editor.draft"))
        precondition(apply.contains("titleEditor = editor"))
        let header = sourceBlock(in: source, from: "private var noteHeader: some View", to: "\n            if let suggestedCalendarTitle")
        precondition(header.contains("updateTitleEditor { $0.synchronize(noteID: item.id, title: item.customTitle) }"))
        precondition(header.contains("if newValue == appliedOutsideTitle {\n                    appliedOutsideTitle = nil\n                    return\n                }"))
        // The skip returns before any save is scheduled.
        let onChange = sourceBlock(in: header, from: ".onChange(of: titleEditor.draft)", to: ".onAppear")
        let skip = try requireRange(onChange.range(of: "if newValue == appliedOutsideTitle {"))
        let timer = try requireRange(onChange.range(of: "Timer("))
        let save = try requireRange(onChange.range(of: "saveTitleDraft()"))
        precondition(skip.upperBound < timer.lowerBound && skip.upperBound < save.lowerBound,
                     "opening a note must return before a save is scheduled")
        let assignments = source.components(separatedBy: "titleEditor = editor").count - 1
        precondition(assignments == 1, "the title editor changes from outside only in updateTitleEditor")
        // Leaving the note saves a typed title still waiting for its timer.
        precondition(header.contains(".onDisappear {\n                titleDebounceTimer?.invalidate()\n                saveTitleDraft()\n            }"))
    }

    private static func testHorizontallyScrollableTitleFieldDefinesSingleLineAppKitWrapper() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let component = sourceBlock(
            in: source,
            from: "private struct HorizontallyScrollableTitleField: NSViewRepresentable",
            to: "\n// MARK: - Note List Row"
        )

        precondition(component.contains("@Binding var text: String"))
        precondition(component.contains("func makeNSView(context: Context) -> TitleHorizontalScrollView"))
        precondition(component.contains("TitleSingleLineTextView"))
        precondition(component.contains("textView.textContainer?.maximumNumberOfLines = 1"))
        precondition(component.contains("textView.textContainer?.widthTracksTextView = false"))
        precondition(component.contains("textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude"))
        precondition(component.contains("parent.text = textView.string"))
        precondition(component.contains("override func scrollWheel(with event: NSEvent)"))
        precondition(component.contains("scrollHorizontally(by: delta)"))
        precondition(!component.contains("appState.updateHistoryItemTitle"))
    }

    private static func testTitleFieldClampsSelectionAfterProgrammaticTextShrink() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let updateNSView = sourceBlock(
            in: source,
            from: "func updateNSView(_ scrollView: TitleHorizontalScrollView, context: Context)",
            to: "\n            textView.undoManager?.removeAllActions()"
        )

        precondition(updateNSView.contains("clampedRanges"))
        precondition(updateNSView.contains("textView.selectedRanges = clampedRanges"))
    }

    private static func testTitleFieldDelegatesHorizontalWheelAndMapsVerticalWheel() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let scrollView = sourceBlock(
            in: source,
            from: "private final class TitleHorizontalScrollView: NSScrollView",
            to: "\nprivate final class TitleSingleLineTextView: NSTextView"
        )

        precondition(scrollView.contains("if abs(event.scrollingDeltaX) > 0.01"))
        precondition(scrollView.contains("super.scrollWheel(with: event)"))
        precondition(scrollView.contains("let delta = -normalizedScrollDelta(event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)"))
        precondition(scrollView.contains("scrollHorizontally(by: delta)"))
        precondition(!scrollView.contains("scrollHorizontally(by: event.scrollingDeltaX)"))
        precondition(!scrollView.contains("scrollHorizontally(by: event.scrollingDeltaY)"))
    }

    private static func testTitleFieldUsesSafeResizeAndSharedScrollBounds() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let scrollView = sourceBlock(
            in: source,
            from: "private final class TitleHorizontalScrollView: NSScrollView",
            to: "\nprivate final class TitleSingleLineTextView: NSTextView"
        )

        precondition(scrollView.contains("override func resizeSubviews(withOldSize oldSize: NSSize)"))
        precondition(!scrollView.contains("override func layout()"))
        precondition(scrollView.contains("private var maximumScrollX: CGFloat"))
        precondition(scrollView.contains("let maximumX = maximumScrollX"))
        precondition(scrollView.contains("private func normalizedScrollDelta(_ delta: CGFloat, precise: Bool) -> CGFloat"))
    }

    private static func testTitleFieldClampsClipOriginAfterDocumentWidthChanges() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let textView = sourceBlock(
            in: source,
            from: "func updateDocumentWidth(minimumWidth: CGFloat)",
            to: "\n    private static func singleLine(_ string: String) -> String"
        )
        let scrollView = sourceBlock(
            in: source,
            from: "private final class TitleHorizontalScrollView: NSScrollView",
            to: "\nprivate final class TitleSingleLineTextView: NSTextView"
        )

        precondition(textView.contains("clampHorizontalScrollOffset()"))
        precondition(scrollView.contains("func clampHorizontalScrollOffset()"))
        precondition(scrollView.contains("reflectScrolledClipView(contentView)"))
    }

    private static func sourceBlock(in source: String, from startMarker: String, to endMarker: String) -> String {
        guard let start = source.range(of: startMarker),
              let end = source.range(of: endMarker, range: start.upperBound..<source.endIndex) else {
            preconditionFailure("Expected source block from \(startMarker) to \(endMarker)")
        }
        return String(source[start.lowerBound..<end.lowerBound])
    }
}

private struct MissingSourceRange: Error {}

private func requireRange(_ range: Range<String.Index>?) throws -> Range<String.Index> {
    guard let range else { throw MissingSourceRange() }
    return range
}
