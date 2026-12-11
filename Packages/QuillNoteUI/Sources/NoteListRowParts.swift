import SwiftUI
import QuillDesignTokens

/// The note list row's spacing and line counts, shared by both apps (#736
/// step 9, #697 order 2). Each app still draws its own row: the Mac a fixed
/// 80 pt card, the iPhone a full-width row whose height follows Dynamic Type.
public enum NoteListRowLayout {
    /// Between the selection checkbox and the row's text.
    public static let checkboxSpacing = QuillSpacing.space10
    /// Between the meta line, the title, and the preview.
    public static let lineSpacing = QuillSpacing.space3
    /// Between the date, the badges, and the status on the meta line.
    public static let metaSpacing = QuillSpacing.space4
    public static let verticalPadding = QuillSpacing.space9
    /// The row's side padding: 12 inside the Mac's sidebar card, 16 on the
    /// iPhone to line up with the list header.
    public static var horizontalPadding: CGFloat {
        #if os(macOS)
        QuillSpacing.space12
        #else
        QuillSpacing.space16
        #endif
    }
    public static let titleLineLimit = 1
    /// The preview always keeps room for two lines, so every row is the
    /// same height.
    public static let previewLineLimit = 2
    /// The status indicator's square at the end of the meta line: the
    /// progress ring fills it.
    public static var statusSlot: CGFloat {
        #if os(macOS)
        10
        #else
        12
        #endif
    }
    /// The text the height template measures. The Hangul glyph brings in
    /// the Korean fallback font's line height too.
    public static let heightTemplateLine = "Ag가"
}

/// The fonts a row's lines are drawn in, so the height template measures
/// the same lines the row draws. The iPhone's grow with Dynamic Type.
public struct NoteListRowFonts: Sendable {
    public var meta: Font
    public var metaTracking: CGFloat
    public var title: Font
    public var preview: Font
    /// The recording's running time beside the red dot.
    public var elapsed: Font

    public init(meta: Font, metaTracking: CGFloat, title: Font, preview: Font, elapsed: Font) {
        self.meta = meta
        self.metaTracking = metaTracking
        self.title = title
        self.preview = preview
        self.elapsed = elapsed
    }

    #if os(macOS)
    /// The Mac's fixed sizes: `meta-label`, `row-title`, `row-preview`, and
    /// the running time in 9 pt semibold monospaced.
    public static let mac = NoteListRowFonts(
        meta: QuillTypeStyle.metaLabel.font,
        metaTracking: QuillTypeStyle.metaLabel.platformTracking,
        title: QuillTypeStyle.rowTitle.font,
        preview: QuillTypeStyle.rowPreview.font,
        elapsed: .system(size: 9, weight: .semibold, design: .monospaced)
    )
    #endif
}

/// The meta line's height, whatever it holds: the tallest of the date, a
/// badge, the running time, and the status slot. Zero wide and hidden; a
/// row puts it behind its meta line so rows with and without badges keep
/// their title and preview in the same place (quill-universal-private#345).
public struct NoteListRowMetaStrut: View {
    let fonts: NoteListRowFonts

    public init(fonts: NoteListRowFonts) {
        self.fonts = fonts
    }

    public var body: some View {
        ZStack {
            Text(verbatim: NoteListRowLayout.heightTemplateLine)
                .font(fonts.meta)
                .kerning(fonts.metaTracking)
            NoteRowBadge(NoteListRowLayout.heightTemplateLine)
            Text(verbatim: NoteListRowLayout.heightTemplateLine)
                .font(fonts.elapsed)
        }
        .lineLimit(1)
        .fixedSize()
        .frame(minHeight: NoteListRowLayout.statusSlot)
        .frame(width: 0)
        .hidden()
        .accessibilityHidden(true)
    }
}

/// What sets a row's height on both apps (#736 step 9 decision 4): the meta
/// line, one title line, and two preview lines, measured from hidden sample
/// text in the row's own fonts. A row draws its text over it, so a short
/// preview or a long title never changes the height, and the iPhone's rows
/// grow together with the text size. On the Mac it measures 80 pt
/// (`size-note-row`).
public struct NoteListRowHeightTemplate: View {
    let fonts: NoteListRowFonts

    public init(fonts: NoteListRowFonts) {
        self.fonts = fonts
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: NoteListRowLayout.lineSpacing) {
            NoteListRowMetaStrut(fonts: fonts)
            Text(verbatim: NoteListRowLayout.heightTemplateLine)
                .font(fonts.title)
                .lineLimit(NoteListRowLayout.titleLineLimit)
            Text(verbatim: NoteListRowLayout.heightTemplateLine + "\n" + NoteListRowLayout.heightTemplateLine)
                .font(fonts.preview)
                .lineLimit(NoteListRowLayout.previewLineLimit)
        }
        .hidden()
        .accessibilityHidden(true)
    }
}

/// A row's transcribing or post-processing indicator (#736 step 9
/// decision 1): a ring that fills while the progress is known, otherwise
/// the spinning arc.
public struct NoteRowWorkIndicator: View {
    let fraction: Double?
    let color: Color

    public init(fraction: Double?, color: Color) {
        self.fraction = fraction
        self.color = color
    }

    public var body: some View {
        if let fraction, fraction > 0 {
            NoteRowProgressRing(fraction: fraction, color: color)
        } else {
            NoteRowSpinner(color: color)
        }
    }
}

/// The progress ring: a faint track and the done part from the top, in
/// the status slot.
public struct NoteRowProgressRing: View {
    let fraction: Double
    let color: Color

    public init(fraction: Double, color: Color) {
        self.fraction = fraction
        self.color = color
    }

    public var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: 1.5)
            Circle()
                .trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: NoteListRowLayout.statusSlot, height: NoteListRowLayout.statusSlot)
    }
}

/// The spinning 8 pt arc for work whose progress isn't known. Under Reduce
/// Motion a still hourglass, since a stopped arc reads as stuck.
///
/// The angle comes from the clock, not from a looping animation: a list
/// keeps a row's state when the row scrolls away and back, and a loop
/// restarted in `onAppear` from a kept 360 could stop as a still arc.
public struct NoteRowSpinner: View {
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(color: Color) {
        self.color = color
    }

    public var body: some View {
        if reduceMotion {
            Image(systemName: "hourglass")
                #if os(macOS)
                .font(.system(size: 9, weight: .semibold))
                #else
                .font(.system(.caption2, design: .monospaced))
                .imageScale(.small)
                #endif
                .foregroundStyle(color)
                .frame(width: 8, height: 8)
        } else {
            TimelineView(.animation) { context in
                Circle()
                    .trim(from: 0, to: 0.65)
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: 8, height: 8)
                    .rotationEffect(.degrees(Self.angle(at: context.date)))
            }
        }
    }

    /// One turn every `QuillCurve.spinnerRow.duration` seconds.
    public static func angle(at date: Date) -> Double {
        let period = QuillCurve.spinnerRow.duration
        let time = date.timeIntervalSinceReferenceDate
        return time.truncatingRemainder(dividingBy: period) / period * 360
    }
}

/// A capsule on the row's meta line ("Audio only", "Summary"): `badge-label`
/// text on `fill-badge`, stronger under Increase Contrast. The row reads its
/// badges to VoiceOver itself, so the capsule is hidden from it.
public struct NoteRowBadge: View {
    let text: String
    let foreground: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(_ text: String, foreground: Color = .secondary) {
        self.text = text
        self.foreground = foreground
    }

    public var body: some View {
        Text(verbatim: text)
            .quillTextStyle(.badgeLabel)
            .foregroundStyle(foreground)
            .padding(.horizontal, QuillSpacing.space5)
            .padding(.vertical, 1)
            .background(fill, in: Capsule())
            .accessibilityHidden(true)
    }

    private var fill: Color {
        let tint = QuillColor.fillBadge.tint(for: colorScheme)
        return tint.withOpacity(
            QuillContrast.fillOpacity(tint.opacity, increased: colorSchemeContrast == .increased)
        ).color
    }
}

/// The note row's card as the Mac sidebar draws it, and as the list column
/// beside the note will on wider windows (#697): clear at rest, a hover fill
/// and hairline under the pointer, the selected fill, edge and shadow, the
/// accent fill and edge while the list has keyboard focus, and the arrival
/// tint for a moment after a note comes in.
public struct NoteListRowCard: ViewModifier {
    let isSelected: Bool
    let isKeyboardHighlighted: Bool
    let isHovered: Bool
    /// The arrival tint; the caller shows it only on a plain row, so it
    /// never reads as a selection state.
    let showsArrivalTint: Bool

    @Environment(\.colorScheme) private var colorScheme

    public init(isSelected: Bool, isKeyboardHighlighted: Bool, isHovered: Bool, showsArrivalTint: Bool) {
        self.isSelected = isSelected
        self.isKeyboardHighlighted = isKeyboardHighlighted
        self.isHovered = isHovered
        self.showsArrivalTint = showsArrivalTint
    }

    public func body(content: Content) -> some View {
        let shadow = QuillShadow.rowSelected.shadow(for: colorScheme)
        return content
            .background {
                RoundedRectangle(cornerRadius: QuillRadius.radius8)
                    .fill(fill)
                    .overlay {
                        if showsArrivalTint {
                            RoundedRectangle(cornerRadius: QuillRadius.radius8)
                                .fill(QuillColor.accentTintArrived.color(for: colorScheme))
                                .transition(.opacity)
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: QuillRadius.radius8)
                            .strokeBorder(edge, lineWidth: isSelected ? 0.6 : 0.5)
                    }
            }
            // Always applied (clear when not selected).
            .shadow(
                color: isSelected ? .black.opacity(shadow.opacity) : .clear,
                radius: shadow.radius,
                x: shadow.x,
                y: shadow.y
            )
    }

    private var fill: Color {
        if isKeyboardHighlighted { return QuillColor.accentHighlight.color(for: colorScheme) }
        if isSelected { return QuillColor.fillSelected.color(for: colorScheme) }
        return isHovered ? QuillColor.fillHover.color(for: colorScheme) : .clear
    }

    private var edge: Color {
        if isKeyboardHighlighted { return .accentColor }
        if isSelected { return QuillColor.strokeSelected.color(for: colorScheme) }
        // Hidden by opacity, not `.clear`, so the edge keeps its color while
        // it fades in.
        return QuillColor.strokeHover.color(for: colorScheme).opacity(isHovered ? 1 : 0)
    }
}

extension View {
    /// Draws the note row's card (see `NoteListRowCard`).
    public func noteListRowCard(
        isSelected: Bool,
        isKeyboardHighlighted: Bool,
        isHovered: Bool,
        showsArrivalTint: Bool
    ) -> some View {
        modifier(NoteListRowCard(
            isSelected: isSelected,
            isKeyboardHighlighted: isKeyboardHighlighted,
            isHovered: isHovered,
            showsArrivalTint: showsArrivalTint
        ))
    }
}
