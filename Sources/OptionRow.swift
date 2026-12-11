import SwiftUI
import QuillDesignTokens

/// One choice in a "choose one of several" list (#625): the audio source
/// and microphone, the shortcut presets and the recorded shortcut, the
/// overlay layout, and the waveform mode. The check on the left and the
/// accent fill and edge mark the selected row.
///
/// Two choosers keep their own look on purpose: the onboarding's
/// processing-location tiles (side-by-side cards with a large symbol) and
/// the model rows (which also show install state and actions).
struct OptionRowLabel<Content: View>: View {
    let isSelected: Bool
    /// Rows with a second line of description get a little more room.
    var hasDetail = false
    /// The symbol of an unselected row ("plus.circle" for a row that adds
    /// a choice).
    var unselectedSymbol = "circle"
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .center, spacing: QuillSpacing.space10) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : unselectedSymbol)
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .accessibilityHidden(true)
            content
            Spacer(minLength: 0)
        }
        .padding(hasDetail ? QuillSpacing.space14 : QuillSpacing.space12)
        .background(
            isSelected ? Color.accentColor.opacity(OptionRowStyle.selectedFillOpacity) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: QuillRadius.radius8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: QuillRadius.radius8)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: OptionRowStyle.selectedStrokeWidth)
        )
        .contentShape(Rectangle())
    }
}

enum OptionRowStyle {
    static let selectedFillOpacity = 0.1
    static let selectedStrokeWidth: CGFloat = 1.5
}

extension View {
    /// How VoiceOver reads an option row: one element, with its state.
    func optionRowAccessibility(isSelected: Bool) -> some View {
        accessibilityElement(children: .combine)
            .accessibilityValue(localizedCatalogString(isSelected ? "Selected" : "Not selected"))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
