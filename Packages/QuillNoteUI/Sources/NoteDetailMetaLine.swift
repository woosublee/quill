import SwiftUI
import QuillDesignTokens

/// One chip on a note's meta line ("LOCAL", "NO CTX", "LLM", "KO").
public struct NoteDetailMetaTag: Equatable, Sendable {
    public var label: String
    /// An inactive chip ("CLOUD", "NO CTX", "NO LLM") is drawn fainter.
    public var isActive: Bool
    /// A pointer tooltip. The Mac sets one; the iPhone leaves it out.
    public var help: String?

    public init(label: String, isActive: Bool, help: String? = nil) {
        self.label = label
        self.isActive = isActive
        self.help = help
    }
}

/// The note detail's meta line, shared by both apps (#736 step 9): the date
/// in uppercase mono, the chips with a dot between them, and the recovered
/// recording's ↻.
///
/// The colors are the iPhone's on both apps (decision 2026-12-12): the date,
/// the chips, and the dots in secondary, an inactive chip at 0.5 / 0.7 of an
/// active one, and ↻ in `status-processing`. The fonts are the shared meta
/// styles: fixed on the Mac, growing with Dynamic Type on iOS.
///
/// It reads as one element, in the words the app passes.
public struct NoteDetailMetaLine: View {
    let timestamp: String
    let tags: [NoteDetailMetaTag]
    let showsRecoveredIndicator: Bool
    let recoveredHelp: String?
    let accessibilityLabel: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ScaledMetric(relativeTo: .caption2) private var chipSize: CGFloat = QuillTypeStyle.metaChipMono.size
    #if os(iOS)
    /// The chips when the line doesn't fit at their own size (#395).
    @ScaledMetric(relativeTo: .caption2) private var compactChipSize: CGFloat = 9
    #endif

    public init(
        timestamp: String,
        tags: [NoteDetailMetaTag],
        showsRecoveredIndicator: Bool,
        recoveredHelp: String? = nil,
        accessibilityLabel: String
    ) {
        self.timestamp = timestamp
        self.tags = tags
        self.showsRecoveredIndicator = showsRecoveredIndicator
        self.recoveredHelp = recoveredHelp
        self.accessibilityLabel = accessibilityLabel
    }

    /// Between the date and the chips, and between the two lines when it wraps.
    public static let dateSpacing = QuillSpacing.space8
    public static let lineSpacing = QuillSpacing.space4
    /// Between a chip and the dot beside it.
    public static let chipSpacing: CGFloat = 5

    /// An inactive chip's opacity against an active one's: 0.5 / 0.7, or
    /// 0.75 / 0.85 under Increase Contrast.
    public static func inactiveChipOpacity(increased: Bool) -> Double {
        QuillContrast.opacity(0.5, increased: increased) / QuillContrast.opacity(0.7, increased: increased)
    }

    public var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Self.lineSpacing) {
                    date(keepsOnOneLine: false)
                    chips(keepsItemsOnOneLine: false)
                }
            } else {
                // One line when it fits; otherwise the date, then the chips,
                // breaking between items, never inside one. On a narrow
                // screen at a large size, the chips' line breaks inside too
                // rather than running off the screen.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Self.dateSpacing) {
                        date(keepsOnOneLine: true)
                        chips(keepsItemsOnOneLine: true)
                    }
                    #if os(iOS)
                    // One line matters more on a phone: the date's letters
                    // close up first, then the chips get smaller (#395).
                    HStack(spacing: Self.dateSpacing) {
                        date(keepsOnOneLine: true, tracking: 0)
                        chips(keepsItemsOnOneLine: true)
                    }
                    HStack(spacing: Self.dateSpacing) {
                        date(keepsOnOneLine: true, tracking: 0)
                        chips(keepsItemsOnOneLine: true, size: compactChipSize)
                    }
                    #endif
                    VStack(alignment: .leading, spacing: Self.lineSpacing) {
                        date(keepsOnOneLine: true)
                        chips(keepsItemsOnOneLine: true)
                    }
                    VStack(alignment: .leading, spacing: Self.lineSpacing) {
                        date(keepsOnOneLine: false)
                        chips(keepsItemsOnOneLine: false)
                    }
                }
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityLabel))
    }

    private func date(
        keepsOnOneLine: Bool, tracking: CGFloat = QuillTypeStyle.metaMono.platformTracking
    ) -> some View {
        // The text's own kerning wins over the style's.
        Text(verbatim: timestamp)
            .kerning(tracking)
            .quillTextStyle(.metaMono)
            .textCase(.uppercase)
            .fixedSize(horizontal: keepsOnOneLine, vertical: true)
    }

    private func chips(keepsItemsOnOneLine: Bool, size: CGFloat? = nil) -> some View {
        let size = size ?? chipSize
        return HStack(spacing: Self.chipSpacing) {
            ForEach(Array(tags.enumerated()), id: \.offset) { index, tag in
                if index > 0 {
                    // The chips' size in the regular weight: the dot stays
                    // lighter than the medium chips beside it.
                    Text(verbatim: "·")
                        .font(.system(size: size, design: .monospaced))
                }
                chip(tag, keepsOnOneLine: keepsItemsOnOneLine, size: size)
            }
            if showsRecoveredIndicator {
                Image(systemName: "arrow.clockwise.circle")
                    .modifier(ChipFont(size: size))
                    .foregroundStyle(QuillColor.statusProcessing)
                    .modifier(NoteDetailMetaHelp(text: recoveredHelp))
            }
        }
    }

    /// `meta-chip-mono` at a given size.
    private struct ChipFont: ViewModifier {
        let size: CGFloat

        func body(content: Content) -> some View {
            content.font(.system(size: size, weight: .medium, design: .monospaced))
                .kerning(QuillTypeStyle.metaChipMono.platformTracking)
        }
    }

    private func chip(_ tag: NoteDetailMetaTag, keepsOnOneLine: Bool, size: CGFloat) -> some View {
        Text(verbatim: tag.label)
            .modifier(ChipFont(size: size))
            .opacity(tag.isActive ? 1 : Self.inactiveChipOpacity(increased: colorSchemeContrast == .increased))
            .lineLimit(keepsOnOneLine ? 1 : nil)
            .fixedSize(horizontal: keepsOnOneLine, vertical: false)
            #if os(macOS)
            // The Mac's pointer target around a chip, for its tooltip.
            .padding(.vertical, 3)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            #endif
            .modifier(NoteDetailMetaHelp(text: tag.help))
    }
}

/// A tooltip only when there is one to show.
private struct NoteDetailMetaHelp: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text {
            content.help(Text(verbatim: text))
        } else {
            content
        }
    }
}
