import SwiftUI
import QuillDesignTokens

// The picture above each setup step: what the step gives, moving. The iPhone
// app draws the same ones with the same timings (#1029). A picture's edges
// never fade at the end of a loop, only what is inside, so nothing looks
// taken away. Under Reduce Motion each stands still at one frame. They are
// pictures: VoiceOver skips them.

/// Setup's colors: ink on the note page's background, in either appearance.
/// No accent color; red is recording.
enum SetupColor {
    /// A little stronger than the label color, which is see-through and turns
    /// gray as a fill.
    static let ink = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.96, alpha: 1) : NSColor(white: 0.115, alpha: 1)
    })
    /// The text and icons on an ink fill.
    static let onInk = Color(nsColor: .textBackgroundColor)
    static let detail = Color.primary.opacity(0.7)
    static let hairline = Color.primary.opacity(0.11)
    static let selectedFill = Color.primary.opacity(0.06)
    static let selectedStroke = Color.primary.opacity(0.24)
    static let ring = Color.primary.opacity(0.32)
    static let recording = QuillColor.statusRecording

    /// A card or window in a picture, opaque so its shadow stays outside.
    static func raised(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.185) : .white
    }
}

/// How far `t` is between `from` and `to`, 0 to 1, eased.
func setupPart(_ t: Double, _ from: Double, _ to: Double, _ curve: SetupEase = .inOut) -> Double {
    curve.apply(min(max((t - from) / (to - from), 0), 1))
}

enum SetupEase {
    case inOut, out
    /// Lands a little past and comes back (the notification).
    case outBack

    func apply(_ x: Double) -> Double {
        switch self {
        case .inOut: return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        case .out: return 1 - pow(1 - x, 3)
        case .outBack: return 1 + 2.70158 * pow(x - 1, 3) + 1.70158 * pow(x - 1, 2)
        }
    }
}

/// A new step's picture, title, and content rise into place in turn (0,
/// 0.12, and 0.24 seconds late). They are simply there under Reduce Motion.
struct SetupRise: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .opacity(isShown || reduceMotion ? 1 : 0)
            .offset(y: isShown || reduceMotion ? 0 : 14)
            .onAppear {
                guard !isShown else { return }
                withAnimation(QuillCurve.setupRise.animation.delay(delay)) { isShown = true }
            }
    }
}

extension View {
    func setupRise(delay: Double = 0) -> some View {
        modifier(SetupRise(delay: delay))
    }
}

/// Draws with a `t` that goes from 0 to 1 every `period` seconds from when
/// it appears, or stands at `still` under Reduce Motion.
struct SetupLoop<Content: View>: View {
    let period: Double
    var still = 0.7
    @ViewBuilder let content: (Double) -> Content

    @Environment(\.accessibilityReduceMotion) private var prefersReducedMotion
    @State private var start = Date()

    private var reduceMotion: Bool {
        #if QUILL_DESIGN_SHOTS
        // A snapshot draws the still frame, the same one every time.
        if DesignSceneFixture.isSnapshot { return true }
        #endif
        return prefersReducedMotion
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(start))
            content(reduceMotion ? still : (elapsed / period).truncatingRemainder(dividingBy: 1))
        }
        .accessibilityHidden(true)
    }
}

/// The same random picture every time (SplitMix64).
private struct SetupSeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A few bars of someone speaking, each a moment after the one before it.
private struct SetupVoiceBars: View {
    let heights: [CGFloat]
    let color: Color
    var spacing: CGFloat = 2
    let height: CGFloat

    var body: some View {
        SetupLoop(period: 1.1, still: 0) { t in
            HStack(spacing: spacing) {
                ForEach(heights.indices, id: \.self) { index in
                    let phase = 2 * Double.pi * (t + Double(index) * 0.08 / 1.1)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(color)
                        .frame(width: 2, height: heights[index] * (0.675 + 0.325 * cos(phase)))
                }
            }
            .frame(height: height)
        }
    }
}

// MARK: Welcome and Ready

/// A gray voice across the window, always flowing left, thin at both ends.
private struct SetupVoiceBand: View {
    private static let span: CGFloat = 600
    private static let pitch: CGFloat = 6
    private static let heights: [CGFloat] = {
        var generator = SetupSeededGenerator(state: 7)
        let choices: [CGFloat] = [3, 3, 4, 6, 9, 14, 20, 26, 34]
        return stride(from: CGFloat(0), to: span, by: pitch).map { _ in
            choices[Int.random(in: 0..<choices.count, using: &generator)]
        }
    }()

    var body: some View {
        SetupLoop(period: 14, still: 0) { t in
            Canvas { canvas, size in
                var start = -CGFloat(t) * Self.span
                while start < size.width {
                    for (index, height) in Self.heights.enumerated() {
                        let x = start + CGFloat(index) * Self.pitch
                        guard x > -2, x < size.width else { continue }
                        let bar = CGRect(x: x, y: (size.height - height) / 2, width: 2, height: height)
                        canvas.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(.primary.opacity(0.27)))
                    }
                    start += Self.span
                }
            }
        }
        .frame(height: 44)
        .mask(LinearGradient(
            stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                .init(color: .black, location: 0.82), .init(color: .clear, location: 1),
            ],
            startPoint: .leading, endPoint: .trailing
        ))
    }
}

/// A ring that keeps leaving the shape it is behind (every 2.4 seconds).
private struct SetupPulse: ViewModifier {
    let diameter: CGFloat
    let reach: CGFloat

    func body(content: Content) -> some View {
        content.background {
            SetupLoop(period: 2.4, still: 1) { t in
                let out = setupPart(t, 0, 0.7, .out)
                Circle()
                    .fill(SetupColor.recording.opacity(0.4 * (1 - out)))
                    .frame(width: diameter + reach * out, height: diameter + reach * out)
            }
            .frame(width: diameter, height: diameter)
        }
    }
}

/// The red record button with what to do above it, on the flowing voice.
struct SetupRecordHero: View {
    let label: String

    var body: some View {
        ZStack {
            // Level with the button, under the label.
            SetupVoiceBand().offset(y: 24)
            button
        }
        .accessibilityHidden(true)
    }

    private var button: some View {
        VStack(spacing: 20) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SetupColor.onInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(SetupColor.ink, in: RoundedRectangle(cornerRadius: QuillRadius.radius9, style: .continuous))
            Circle()
                .fill(SetupColor.recording)
                .frame(width: 76, height: 76)
                .background(Circle().fill(SetupColor.recording.opacity(0.18)).frame(width: 90, height: 90))
                .shadow(color: SetupColor.recording.opacity(0.35), radius: 14, y: 10)
                .modifier(SetupPulse(diameter: 76, reach: 84))
        }
    }
}

// MARK: How to transcribe

/// A voice becomes lines of text: red bars, an arrow, and three lines that
/// grow one after another.
struct SetupSpeechToText: View {
    private static let heights: [CGFloat] = [8, 50, 5, 50, 13, 50, 50, 8, 8, 4, 4, 5, 4]

    var body: some View {
        HStack(spacing: 22) {
            SetupVoiceBars(heights: Self.heights, color: SetupColor.recording, spacing: 4, height: 56)
            Image(systemName: "chevron.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(SetupColor.detail)
            SetupLoop(period: 3.6, still: 0.5) { t in
                VStack(alignment: .leading, spacing: 9) {
                    line(t, width: 120, opacity: 1, delay: 0)
                    line(t, width: 100, opacity: 0.45, delay: 0.4)
                    line(t, width: 70, opacity: 0.45, delay: 0.8)
                }
                .frame(width: 120, alignment: .leading)
            }
        }
        .accessibilityHidden(true)
    }

    /// Grows from the left, stays, and shrinks again.
    private func line(_ t: Double, width: CGFloat, opacity: Double, delay: Double) -> some View {
        var at = (t - delay / 3.6).truncatingRemainder(dividingBy: 1)
        if at < 0 { at += 1 }
        let grown = at < 0.3 ? setupPart(at, 0, 0.3, .out) : at < 0.85 ? 1 : 1 - setupPart(at, 0.85, 1)
        return Capsule()
            .fill(Color.primary.opacity(opacity))
            .frame(width: width * grown, height: 8)
    }
}

// MARK: Permissions

/// A microphone glowing red.
struct SetupMicrophone: View {
    var body: some View {
        Image(systemName: "mic")
            .font(.system(size: 44, weight: .regular))
            .foregroundStyle(SetupColor.recording)
            .frame(width: 104, height: 104)
            .background(Circle().fill(SetupColor.recording.opacity(0.12)))
            .modifier(SetupPulse(diameter: 104, reach: 76))
            .accessibilityHidden(true)
    }
}

/// A video call, and both voices going into one recording.
struct SetupMeeting: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                person(localizedCatalogString("Me"), color: Color(red: 74 / 255, green: 85 / 255, blue: 104 / 255))
                person(localizedCatalogString("Jordan"), color: Color(red: 91 / 255, green: 74 / 255, blue: 114 / 255))
            }
            .padding(10)
            .frame(width: 380, height: 158)
            .background(
                Color(white: colorScheme == .dark ? 0.06 : 0.11),
                in: RoundedRectangle(cornerRadius: QuillRadius.radius16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: QuillRadius.radius16, style: .continuous)
                    .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0))
            }
            .shadow(color: .black.opacity(0.2), radius: 22, y: 20)

            HStack(spacing: 14) {
                Circle().fill(SetupColor.recording).frame(width: 10, height: 10)
                Text(localizedCatalogString("My voice"))
                SetupVoiceBars(heights: [3, 24, 3, 9, 3, 3, 14, 4, 3, 3], color: SetupColor.ink, height: 26)
                Rectangle().fill(SetupColor.hairline).frame(width: 1, height: 18)
                Text(localizedCatalogString("Their voice"))
                SetupVoiceBars(
                    heights: [14, 4, 3, 24, 3, 3, 4, 24, 3, 4],
                    color: colorScheme == .dark
                        ? Color(red: 184 / 255, green: 147 / 255, blue: 230 / 255)
                        : Color(red: 125 / 255, green: 91 / 255, blue: 166 / 255),
                    height: 26
                )
            }
            .font(.system(size: 13, weight: .semibold))
            .fixedSize()
            .padding(.horizontal, QuillSpacing.space16)
            .frame(height: 44)
            .background {
                SetupEdgedCapsule(fill: SetupColor.raised(colorScheme), edge: SetupColor.hairline)
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.08), radius: 10, y: 8)
            }
        }
        .accessibilityHidden(true)
    }

    private func person(_ name: String, color: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "person.fill")
                .font(.system(size: 40))
                .frame(height: 44)
            Text(name).font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.92))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(color, in: RoundedRectangle(cornerRadius: QuillRadius.radius10, style: .continuous))
    }
}

/// A new mail whose body is written by speaking.
struct SetupPasteIntoMail: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            mail
            recording.frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    private var mail: some View {
        VStack(spacing: 0) {
            Text(localizedCatalogString("New message"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SetupColor.detail)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(Color.primary.opacity(0.05))
            Rectangle().fill(SetupColor.hairline).frame(height: 1)
            VStack(alignment: .leading, spacing: 10) {
                field(localizedCatalogString("To:"), localizedCatalogString("Jamie"))
                field(localizedCatalogString("Subject:"), localizedCatalogString("Tomorrow's meeting"))
                Rectangle().fill(SetupColor.hairline).frame(height: 1)
                SetupLoop(period: 5, still: 0.8) { t in
                    let line = localizedCatalogString("Could we move the meeting to 3?")
                    // Written letter by letter, then cleared for the next.
                    let written = t < 0.24 ? 0 : t < 0.96 ? min((t - 0.24) / 0.36, 1) : 0
                    Text(String(line.prefix(Int((Double(line.count) * written).rounded()))))
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, QuillSpacing.space16)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
        .frame(width: 400)
        .background(SetupColor.raised(colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: QuillRadius.radius16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: QuillRadius.radius16, style: .continuous).strokeBorder(SetupColor.hairline))
        .shadow(color: .black.opacity(0.14), radius: 22, y: 20)
    }

    private func field(_ label: String, _ value: String) -> some View {
        Text(label).foregroundColor(.secondary) + Text(verbatim: " ") + Text(value)
    }

    private var recording: some View {
        HStack(spacing: 10) {
            Circle().fill(SetupColor.recording).frame(width: 9, height: 9)
            SetupVoiceBars(
                heights: [10, 3, 3, 3, 3, 3, 3, 3, 18, 3, 3, 3, 13, 13, 3, 18],
                color: SetupColor.onInk, height: 20
            )
        }
        .padding(.horizontal, QuillSpacing.space16)
        .frame(height: 36)
        .background(SetupColor.ink, in: Capsule())
        .background(SetupColor.onInk, in: Capsule())
    }
}

// MARK: Calendar

/// A note titled by its date gets the meeting's name, then its attendees.
struct SetupCalendarNote: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let event = localizedCatalogString("Weekly Planning")
        VStack(alignment: .leading, spacing: 0) {
            SetupLoop(period: 6, still: 0.8) { t in
                let inside = setupPart(t, 0, 0.06) * (1 - setupPart(t, 0.88, 0.96))
                let offered = setupPart(t, 0.1, 0.2)
                let applied = setupPart(t, 0.48, 0.58)
                VStack(alignment: .leading, spacing: 0) {
                    Text(localizedCatalogString("Tue, Dec 23 · 2:00 – 2:47 PM"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SetupColor.detail)
                    ZStack(alignment: .leading) {
                        Text(localizedCatalogString("Dec 23, 2:00 PM"))
                            .foregroundStyle(.primary.opacity(0.5))
                            .opacity(1 - applied)
                        Text(event).opacity(applied)
                    }
                    .font(.system(size: 22, weight: .bold))
                    .frame(height: 32)
                    .padding(.top, 6)
                    ZStack(alignment: .leading) {
                        suggestion(event)
                            .opacity(offered * (1 - applied))
                            .offset(y: -8 * (1 - offered))
                        attendees.opacity(applied)
                    }
                    .frame(height: 44)
                    .padding(.top, 12)
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach([0.96, 0.88, 0.54], id: \.self) { fraction in
                            Capsule().fill(Color.primary.opacity(0.22)).frame(width: 356 * fraction, height: 7)
                        }
                    }
                    .padding(.top, 16)
                }
                .lineLimit(1)
                .opacity(inside)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 22)
        .frame(width: 400, height: 220, alignment: .topLeading)
        .background(SetupColor.raised(colorScheme), in: RoundedRectangle(cornerRadius: QuillRadius.radius20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: QuillRadius.radius20, style: .continuous).strokeBorder(SetupColor.hairline))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.14), radius: 22, y: 20)
        .accessibilityHidden(true)
    }

    private func suggestion(_ event: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar").foregroundStyle(SetupColor.detail)
            (Text(localizedCatalogString("Calendar event")).foregroundColor(.secondary)
                + Text(verbatim: "  ") + Text(event).fontWeight(.bold))
            Spacer(minLength: 0)
            Text(localizedCatalogString("Apply")).fontWeight(.semibold)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(SetupColor.selectedFill, in: RoundedRectangle(cornerRadius: QuillRadius.radius10, style: .continuous))
    }

    private var attendees: some View {
        HStack(spacing: 6) {
            Text(localizedCatalogString("Attendees"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SetupColor.detail)
            ForEach(["Alex", "Sam", "Jordan"], id: \.self) { name in
                Text(localizedCatalogString(name))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(SetupColor.selectedFill, in: Capsule())
            }
            Text(verbatim: "+1").foregroundStyle(SetupColor.detail)
        }
        .font(.system(size: 13))
    }
}

// MARK: Reminders

/// The corner of a Mac's screen ten minutes before a meeting, with the
/// notification Quill really sends (`CalendarRecordingReminderScheduler`).
struct SetupMeetingReminder: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "waveform")
                Text(localizedCatalogString("Tue, Dec 23  1:50 PM"))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .frame(height: 26)
            .background(.white.opacity(0.14))
            SetupLoop(period: 4.5, still: 0.5) { t in
                let landed = SetupEase.outBack.apply(min(max((t - 0.08) / 0.12, 0), 1))
                let shown = setupPart(t, 0.08, 0.16) * (1 - setupPart(t, 0.86, 1))
                notification
                    .offset(x: 40 * (1 - landed))
                    .opacity(shown)
            }
            .padding(.trailing, 12)
        }
        .frame(width: 480, height: 240, alignment: .top)
        .background(LinearGradient(
            colors: [Color(red: 39 / 255, green: 54 / 255, blue: 77 / 255), Color(red: 20 / 255, green: 27 / 255, blue: 43 / 255)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ))
        .clipShape(RoundedRectangle(cornerRadius: QuillRadius.radius16, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 22, y: 20)
        .accessibilityHidden(true)
    }

    private var notification: some View {
        HStack(spacing: 11) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(localizedCatalogFormat("Meeting starts in %d minutes", 10)).fontWeight(.bold)
                    Spacer(minLength: 0)
                    Text(localizedCatalogString("now")).foregroundStyle(SetupColor.detail)
                }
                Text(localizedCatalogFormat("Tap to start recording: %@", localizedCatalogString("Weekly Planning")))
            }
            .font(.system(size: 13))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 320)
        .background(
            Color(white: colorScheme == .dark ? 0.23 : 0.96),
            in: RoundedRectangle(cornerRadius: QuillRadius.radius16, style: .continuous)
        )
        .shadow(color: .black.opacity(0.35), radius: 13, y: 10)
    }
}
