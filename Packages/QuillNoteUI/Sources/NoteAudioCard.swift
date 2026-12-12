import QuillDesignTokens
import SwiftUI
#if os(macOS)
import AppKit
#endif

// A note's audio card, shared by both apps in the Mac's look (#697,
// decided 2026-12-12): an accent-tinted surface, a glass circle button,
// the waveform, and the time in monospaced digits. Each app keeps its
// playback engine, its seeking, and its download work; it passes the
// waveform's seek control, and on the Mac the volume button.

/// The audio card's colors.
public enum NoteAudioCardStyle {
    /// Bars already played.
    public static var playedColor: Color { .accentColor }
    /// Bars not played yet.
    public static var unplayedColor: Color { Color.primary.opacity(0.45) }
    /// The flat bars of audio that isn't on this device yet.
    public static var flatColor: Color { Color.primary.opacity(0.18) }
    /// Between the button, the waveform, and the time.
    public static var spacing: CGFloat { 14 }
}

/// The card's surface: an accent gradient, radius 12, a 0.5 pt edge, and,
/// for the player, two soft shadows. 72 tall; on iOS at least 72, and 88
/// at accessibility text sizes, where its content stacks.
public struct NoteAudioCardSurface: ViewModifier {
    private let hasShadow: Bool
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    public init(hasShadow: Bool = true) {
        self.hasShadow = hasShadow
    }

    public func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            #if os(iOS)
            .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? QuillControlSize.touchMin * 2 : 72)
            #else
            .frame(height: 72)
            #endif
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.06), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
            }
            .shadow(color: .black.opacity(hasShadow ? 0.08 : 0), radius: 12, x: 0, y: 4)
            .shadow(color: .black.opacity(hasShadow ? 0.04 : 0), radius: 3, x: 0, y: 1)
    }
}

public extension View {
    /// The audio card's surface (`NoteAudioCardSurface`).
    func noteAudioCardSurface(hasShadow: Bool = true) -> some View {
        modifier(NoteAudioCardSurface(hasShadow: hasShadow))
    }
}

/// The card's round glass button: 36 on the Mac, 44 on iOS for touch.
public struct NoteAudioCircle<Content: View>: View {
    public static var diameter: CGFloat {
        #if os(iOS)
        QuillControlSize.touchMin
        #else
        36
        #endif
    }

    private let content: Content
    @Environment(\.colorScheme) private var colorScheme

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.10))
                #if os(macOS)
                .overlay(NoteAudioGlass().clipShape(Circle()))
                #else
                .overlay(Circle().fill(.ultraThinMaterial))
                #endif
                .overlay(Circle().strokeBorder(QuillColor.strokeGlass.color(for: colorScheme), lineWidth: 0.7))
                .frame(width: Self.diameter, height: Self.diameter)
            content
        }
        .foregroundStyle(Color.primary)
        .contentShape(Circle())
    }
}

/// The time beside the waveform: 11 pt monospaced on the Mac, the same
/// size following Dynamic Type on iOS.
public struct NoteAudioTimeText: View {
    private let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(verbatim: text)
            #if os(iOS)
            .font(.system(.caption2, design: .monospaced))
            #else
            .font(.system(size: 11, design: .monospaced))
            #endif
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// The waveform and the time beside it. At accessibility text sizes on iOS
/// the time sits under the waveform, at its trailing edge. Apps that move
/// the time while the waveform is dragged keep this inside their own view.
public struct NoteAudioTimelineRow<Waveform: View>: View {
    private let timeText: String
    private let waveform: Waveform
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    public init(timeText: String, @ViewBuilder waveform: () -> Waveform) {
        self.timeText = timeText
        self.waveform = waveform()
    }

    public var body: some View {
        #if os(iOS)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .trailing, spacing: QuillSpacing.space8) {
                waveform
                NoteAudioTimeText(timeText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            row
        }
        #else
        row
        #endif
    }

    private var row: some View {
        HStack(spacing: NoteAudioCardStyle.spacing) {
            waveform
            NoteAudioTimeText(timeText)
        }
    }
}

/// The player: play/pause, the timeline the app passes (usually a
/// `NoteAudioTimelineRow` around its waveform, with its own seeking and
/// VoiceOver), and an accessory such as the Mac's volume button. At
/// accessibility text sizes on iOS the button sits above the timeline.
public struct NoteAudioPlayerCard<Timeline: View, Accessory: View>: View {
    private let isPlaying: Bool
    private let isEnabled: Bool
    private let playLabel: Text
    private let pauseLabel: Text
    private let hint: Text?
    private let onTogglePlay: () -> Void
    private let timeline: Timeline
    private let accessory: Accessory
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    public init(
        isPlaying: Bool,
        isEnabled: Bool = true,
        playLabel: Text,
        pauseLabel: Text,
        hint: Text? = nil,
        onTogglePlay: @escaping () -> Void,
        @ViewBuilder timeline: () -> Timeline,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.isPlaying = isPlaying
        self.isEnabled = isEnabled
        self.playLabel = playLabel
        self.pauseLabel = pauseLabel
        self.hint = hint
        self.onTogglePlay = onTogglePlay
        self.timeline = timeline()
        self.accessory = accessory()
    }

    public var body: some View {
        Group {
            #if os(iOS)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: QuillSpacing.space12) {
                    HStack(spacing: NoteAudioCardStyle.spacing) {
                        playButton
                        Spacer(minLength: 0)
                        accessory
                    }
                    timeline
                }
            } else {
                row
            }
            #else
            row
            #endif
        }
        .noteAudioCardSurface()
    }

    private var row: some View {
        HStack(spacing: NoteAudioCardStyle.spacing) {
            playButton
            timeline
            accessory
        }
    }

    private var playButton: some View {
        Button(action: onTogglePlay) {
            NoteAudioCircle {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    #if os(iOS)
                    .font(.system(size: 14, weight: .semibold))
                    #else
                    .font(.system(size: 11, weight: .semibold))
                    #endif
                    .offset(x: isPlaying ? 0 : 1.5)
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(isPlaying ? pauseLabel : playLabel)
        .modifier(NoteAudioHint(hint: hint))
    }
}

public extension NoteAudioPlayerCard where Accessory == EmptyView {
    init(
        isPlaying: Bool,
        isEnabled: Bool = true,
        playLabel: Text,
        pauseLabel: Text,
        hint: Text? = nil,
        onTogglePlay: @escaping () -> Void,
        @ViewBuilder timeline: () -> Timeline
    ) {
        self.init(
            isPlaying: isPlaying,
            isEnabled: isEnabled,
            playLabel: playLabel,
            pauseLabel: pauseLabel,
            hint: hint,
            onTogglePlay: onTogglePlay,
            timeline: timeline,
            accessory: { EmptyView() }
        )
    }
}

private struct NoteAudioHint: ViewModifier {
    let hint: Text?

    func body(content: Content) -> some View {
        if let hint {
            content.accessibilityHint(hint)
        } else {
            content
        }
    }
}

#if os(macOS)
/// The Mac's glass behind the round button: a popover-material effect view
/// blending within the window. It rounds its own layer, since a SwiftUI
/// clip doesn't always clip a hosted AppKit view.
private struct NoteAudioGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = RoundGlassView()
        view.material = .popover
        view.blendingMode = .withinWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}

    private final class RoundGlassView: NSVisualEffectView {
        override func layout() {
            super.layout()
            layer?.cornerRadius = bounds.height / 2
        }
    }
}
#endif
