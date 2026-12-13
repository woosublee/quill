import SwiftUI
import QuillDesignTokens

// The "Calendar suggested title … Apply" row above a note, shared by the Mac
// and the iPhone (#832). Whether it shows and what Apply sets come from
// `CalendarTitleSuggestion` in QuillNoteCore. Each app passes its localized
// strings and the actions: Apply saves the title, and close dismisses the
// suggestion on every device (`NoteNoticeDismissals.Notice.calendarTitleSuggestion`).
// It draws as the note's other notices do, a `NoteBanner` with Apply as its
// button (#697, 2026-12-13), so it no longer has a look of its own. The
// suggested title is the banner's title and the label its detail: when room
// runs out the banner cuts its title short but drops or tucks away its
// detail, and the title is what Apply sets.

public struct NoteCalendarTitleSuggestionRow: View {
    let label: String
    let title: String
    let applyLabel: String
    let strings: NoteBannerStrings
    let onApply: () -> Void
    let onDismiss: () -> Void

    public init(
        label: String,
        title: String,
        applyLabel: String,
        strings: NoteBannerStrings,
        onApply: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.label = label
        self.title = title
        self.applyLabel = applyLabel
        self.strings = strings
        self.onApply = onApply
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NoteBanner(
            systemImage: "calendar",
            // Gray like the other informational notices; only warnings are
            // tinted.
            tint: .secondary,
            title: title,
            detail: label,
            strings: strings,
            action: NoteBannerAction(title: applyLabel, perform: onApply),
            onDismiss: onDismiss
        )
    }
}
