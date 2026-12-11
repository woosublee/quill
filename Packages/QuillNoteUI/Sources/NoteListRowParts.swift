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
