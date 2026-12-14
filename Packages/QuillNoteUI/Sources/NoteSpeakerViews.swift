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
    let speaker: Int?
    let size: CGFloat

    public init(speaker: Int?, size: CGFloat = 8) {
        self.speaker = speaker
        self.size = size
    }

    public var body: some View {
        Circle().fill(QuillColor.speaker(speaker)).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Who says a turn, above it. The name always goes with the color, so color
/// is never the only difference.
public struct NoteSpeakerName: View {
    let speaker: Int?
    let name: String

    public init(speaker: Int?, name: String) {
        self.speaker = speaker
        self.name = name
    }

    public var body: some View {
        HStack(spacing: QuillSpacing.space6) {
            NoteSpeakerDot(speaker: speaker)
            Text(verbatim: name).font(SpeakerFont.name).foregroundStyle(QuillColor.speaker(speaker))
        }
        .contentShape(Rectangle())
    }
}

/// One speaker in the strip above the transcript, with how long they talk.
public struct NoteSpeakerChip: View {
    let speaker: Int
    let name: String
    let time: String
    @Environment(\.colorScheme) private var colorScheme

    public init(speaker: Int, name: String, time: String) {
        self.speaker = speaker
        self.name = name
        self.time = time
    }

    public var body: some View {
        HStack(spacing: QuillSpacing.space6) {
            NoteSpeakerDot(speaker: speaker)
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
