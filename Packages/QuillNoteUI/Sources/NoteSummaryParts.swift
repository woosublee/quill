import QuillDesignTokens
import SwiftUI

// The Summary tab's parts that both apps draw the same way (#736 step 9):
// the sections and their titles, the bullet, an action item's check, "View in
// Transcript", and the edited marker. Each app keeps its own rows and editing: the Mac removes a
// row on hover, the iPhone with a touch-sized button. Each app passes its
// own localized text.

/// The Summary tab's spacing: rows 12 apart, action items 14 (#736 Q1).
public enum NoteSummaryLayout {
    public static var rowSpacing: CGFloat { QuillSpacing.space12 }
    public static var actionRowSpacing: CGFloat { QuillSpacing.space14 }
}

/// The Summary tab's sections, 24 apart.
public struct NoteSummarySections<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space24) { content }
    }
}

/// One summary section: its title (`summary-section-title`, read as a
/// heading), then its rows. The title sits 12 above the rows; rows are 12
/// apart, action items 14 (#736 Q1).
public struct NoteSummarySection<Content: View>: View {
    private let title: Text
    private let rowSpacing: CGFloat
    private let content: Content

    public init(
        _ title: Text,
        rowSpacing: CGFloat = NoteSummaryLayout.rowSpacing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.rowSpacing = rowSpacing
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space12) {
            title
                .quillTextStyle(.summarySectionTitle)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: rowSpacing) { content }
        }
    }
}

/// A summary row's bullet: a 4 pt dot in secondary at 45%. It takes the
/// height of a "•" in the row's font, so it sits on the first line at any
/// text size; set the row's font around it. A hierarchical style, so a
/// dimmed New Item row dims its dot too.
public struct NoteSummaryBullet: View {
    public init() {}

    public var body: some View {
        Text(verbatim: "•")
            .hidden()
            .overlay {
                Circle()
                    .fill(.secondary.opacity(QuillOpacity.summaryBullet))
                    .frame(width: QuillControlSize.summaryBullet, height: QuillControlSize.summaryBullet)
            }
            #if os(macOS)
            // The Mac row starts the text 10 after the dot itself; the
            // iPhone's starts it after the "•" glyph's width.
            .frame(width: QuillControlSize.summaryBullet)
            #endif
            .accessibilityHidden(true)
    }
}

/// An action item's round check (#994): an open circle, then a filled gray one
/// with a check, since a done item recedes. Like `NoteSummaryBullet` it takes
/// the height of one line in the row's font, so it sits on the first line;
/// set the row's font around it. Each app makes it a button.
public struct NoteSummaryCheck: View {
    private let isCompleted: Bool
    @ScaledMetric(relativeTo: .body) private var size = QuillControlSize.summaryCheck

    public init(isCompleted: Bool) {
        self.isCompleted = isCompleted
    }

    public var body: some View {
        Text(verbatim: "•")
            .hidden()
            .frame(width: size)
            .overlay {
                Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                    .resizable()
                    .frame(width: size, height: size)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

#if os(macOS)
/// The Mac's checkbox drawn as a `NoteSummaryCheck`; VoiceOver still reads a
/// checkbox.
public struct NoteSummaryCheckToggleStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.$isOn.wrappedValue.toggle()
        } label: {
            NoteSummaryCheck(isCompleted: configuration.isOn)
                .contentShape(.focusEffect, Circle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.checkbox)
        }
    }
}

extension ToggleStyle where Self == NoteSummaryCheckToggleStyle {
    public static var noteSummaryCheck: NoteSummaryCheckToggleStyle { .init() }
}
#endif

/// "View in Transcript" under a row whose quote is in the transcript. It
/// takes only its text's height, so rows don't spread apart; on iOS the
/// tap area reaches a little above and below.
public struct NoteSummarySourceButton: View {
    private let title: Text
    private let action: () -> Void

    public init(_ title: Text, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Label { title } icon: { Image(systemName: "text.magnifyingglass") }
                #if os(iOS)
                .font(.subheadline)
                .padding(.vertical, QuillSpacing.space6)
                .contentShape(Rectangle())
                #else
                .font(.caption)
                #endif
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}

/// "✎ Edited summary · Revert to Original" above an edited summary.
public struct NoteSummaryEditedMarker: View {
    private let title: Text
    private let revertTitle: Text
    private let isEnabled: Bool
    private let onRevert: () -> Void

    public init(
        _ title: Text,
        revertTitle: Text,
        isEnabled: Bool,
        onRevert: @escaping () -> Void
    ) {
        self.title = title
        self.revertTitle = revertTitle
        self.isEnabled = isEnabled
        self.onRevert = onRevert
    }

    public var body: some View {
        HStack(spacing: QuillSpacing.space6) {
            Image(systemName: "pencil")
                #if os(macOS)
                .font(.system(size: 11, weight: .medium))
                #endif
                .accessibilityHidden(true)
            title
            Text(verbatim: "·")
                #if os(macOS)
                .foregroundStyle(.tertiary)
                #else
                .foregroundStyle(.secondary.opacity(0.6))
                #endif
                .accessibilityHidden(true)
            Button(action: onRevert) { revertTitle }
                #if os(macOS)
                .buttonStyle(.link)
                #else
                .tint(.accentColor)
                #endif
                .disabled(!isEnabled)
        }
        #if os(macOS)
        .font(.system(size: 12))
        #else
        .font(.subheadline)
        .frame(minHeight: QuillControlSize.touchMin)
        #endif
        .foregroundStyle(.secondary)
    }
}
