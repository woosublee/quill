import QuillDesignTokens
import SwiftUI

// The small parts of a transcript with speakers, the same on the Mac and the
// iPhone (#190). Each app passes localized text and lays out its own
// transcript and menus.

private enum SpeakerFont {
    #if os(macOS)
    static let name = Font.system(size: 12, weight: .semibold)
    static let time = Font.system(size: 11)
    static let badge = Font.system(size: 10, weight: .semibold)
    #else
    static let name = Font.footnote.weight(.semibold)
    static let time = Font.caption
    static let badge = Font.caption2.weight(.semibold)
    #endif
}

public struct NoteSpeakerDot: View {
    let color: Int?
    let size: CGFloat

    public init(color: Int?, size: CGFloat = 8) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        Circle().fill(QuillColor.speaker(color)).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Who says a turn, above it. The name always goes with the color, so color
/// is never the only difference.
public struct NoteSpeakerName: View {
    let color: Int?
    let name: String

    /// `color` is nil for someone unknown.
    public init(color: Int?, name: String) {
        self.color = color
        self.name = name
    }

    public var body: some View {
        HStack(spacing: QuillSpacing.space6) {
            NoteSpeakerDot(color: color)
            Text(verbatim: name).font(SpeakerFont.name).foregroundStyle(QuillColor.speaker(color))
        }
        .contentShape(Rectangle())
    }
}

/// One speaker in the strip above the transcript, with how long they talk.
public struct NoteSpeakerChip: View {
    let color: Int
    let name: String
    let time: String
    @Environment(\.colorScheme) private var colorScheme

    public init(color: Int, name: String, time: String) {
        self.color = color
        self.name = name
        self.time = time
    }

    public var body: some View {
        HStack(spacing: QuillSpacing.space6) {
            NoteSpeakerDot(color: color)
            Text(verbatim: name).font(SpeakerFont.name).lineLimit(1)
            Text(verbatim: time).font(SpeakerFont.time.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, QuillSpacing.space10)
        .frame(minHeight: 24)
        .background(QuillColor.fillChip.color(for: colorScheme), in: Capsule())
        .contentShape(Capsule())
    }
}

/// People talk at the same time in this turn.
public struct NoteSpeakerOverlapBadge: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(verbatim: text)
            .font(SpeakerFont.badge)
            .foregroundStyle(.secondary)
            .padding(.horizontal, QuillSpacing.space6)
            .background(QuillColor.fillBadge.color(for: colorScheme), in: Capsule())
    }
}

/// A speaker's color beside their name. Pressing it shows or hides
/// `NoteSpeakerColorPalette`.
public struct NoteSpeakerColorButton: View {
    let color: Int
    let title: String
    /// The color's localized name, for VoiceOver.
    let colorName: String
    @Binding var isPaletteShown: Bool
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    public init(color: Int, title: String, colorName: String, isPaletteShown: Binding<Bool>) {
        self.color = color
        self.title = title
        self.colorName = colorName
        _isPaletteShown = isPaletteShown
    }

    public var body: some View {
        Button { isPaletteShown.toggle() } label: {
            NoteSpeakerDot(color: color, size: 14)
                .padding(5)
                .background(
                    QuillColor.fillChip.color(for: colorScheme).opacity(isHovered || isPaletteShown ? 1 : 0), in: Circle())
                #if os(iOS)
                .frame(minWidth: QuillControlSize.touchMin, minHeight: QuillControlSize.touchMin)
                #endif
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        #if os(macOS)
        .help(title)
        #endif
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: colorName))
    }
}

/// The colors a speaker can have, one of them chosen. `names` are localized,
/// in the colors' order.
public struct NoteSpeakerColorPalette: View {
    let selection: Int
    let names: [String]
    let onSelect: (Int) -> Void

    public init(selection: Int, names: [String], onSelect: @escaping (Int) -> Void) {
        self.selection = selection
        self.names = names
        self.onSelect = onSelect
    }

    public var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 6), spacing: QuillSpacing.space6) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                let color = index + 1
                let isSelected = selection == color
                Button { onSelect(color) } label: {
                    NoteSpeakerDot(color: color, size: 18)
                        .padding(3)
                        .overlay {
                            Circle().strokeBorder(QuillColor.speaker(color), lineWidth: 1.5).opacity(isSelected ? 1 : 0)
                        }
                        #if os(iOS)
                        .frame(minWidth: QuillControlSize.touchMin, minHeight: QuillControlSize.touchMin)
                        #endif
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                #if os(macOS)
                .help(name)
                #endif
                .accessibilityLabel(Text(verbatim: name))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
