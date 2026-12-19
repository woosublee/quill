import SwiftUI
import QuillDesignTokens

/// A note's Transcript and Summary tabs (#978). macOS 27 and iOS 27 draw
/// Apple's own tabs: a quiet track with a neutral Liquid Glass pill. Before
/// them, or in an app built with an older SDK, `NoteContentTabsFallback`
/// draws the same look. The app passes its localized titles and what each
/// tab's sign shows (its work's spinner, or the dot for a result waiting to
/// be chosen).
public struct NoteContentTabs<TranscriptSign: View, SummarySign: View>: View {
    @Binding private var mode: NoteContentMode
    private let transcript: String
    private let summary: String
    private let label: String
    private let transcriptSign: TranscriptSign
    private let summarySign: SummarySign

    public init(
        mode: Binding<NoteContentMode>,
        transcript: String,
        summary: String,
        label: String,
        @ViewBuilder transcriptSign: () -> TranscriptSign,
        @ViewBuilder summarySign: () -> SummarySign
    ) {
        _mode = mode
        self.transcript = transcript
        self.summary = summary
        self.label = label
        self.transcriptSign = transcriptSign()
        self.summarySign = summarySign()
    }

    public var body: some View {
        tabs
            .fixedSize()
            // The signs sit at the track's ends, away from the other tab.
            .overlay(alignment: .leading) { sign(transcriptSign) }
            .overlay(alignment: .trailing) { sign(summarySign) }
            // The track never outgrows a phone's width.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private var tabs: some View {
        #if compiler(>=6.4)
        if #available(macOS 27.0, iOS 27.0, *) {
            Picker(selection: $mode) {
                Text(verbatim: Self.padded(transcript)).tag(NoteContentMode.transcript)
                Text(verbatim: Self.padded(summary)).tag(NoteContentMode.summary)
            } label: {
                Text(verbatim: label)
            }
            .labelsHidden()
            .pickerStyle(.tabs)
            .buttonBorderShape(.capsule)
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var fallback: some View {
        NoteContentTabsFallback(mode: $mode, transcript: transcript, summary: summary, label: label)
    }

    /// The system's tabs draw only text, so room for a sign is spaces. It is
    /// always kept, on both sides, so a tab never changes width when a sign
    /// comes or goes and its title stays centered. iOS centers a title
    /// without the spaces that end it, so a zero-width non-joiner, which draws
    /// nothing, closes each side (a word joiner is dropped with them, #981).
    private static func padded(_ title: String) -> String {
        let room = "\u{2002}\u{2002}"
        let edge = "\u{200C}"
        return edge + room + title + room + edge
    }

    private func sign(_ sign: some View) -> some View {
        sign
            .padding(.horizontal, QuillSpacing.space9)
            .allowsHitTesting(false)
    }
}

/// The same tabs, drawn here.
struct NoteContentTabsFallback: View {
    @Binding var mode: NoteContentMode
    let transcript: String
    let summary: String
    let label: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var tabs
    /// Where the pill is. Only a press animates it: a note that opens on its
    /// summary has it there already.
    @State private var pill: NoteContentMode

    init(mode: Binding<NoteContentMode>, transcript: String, summary: String, label: String) {
        _mode = mode
        _pill = State(initialValue: mode.wrappedValue)
        self.transcript = transcript
        self.summary = summary
        self.label = label
    }

    var body: some View {
        HStack(spacing: 0) {
            tab(.transcript, title: transcript)
            tab(.summary, title: summary)
        }
        // One pill that moves, so the glass isn't faded out and in.
        .background {
            NoteContentTabPill()
                .matchedGeometryEffect(id: pill, in: tabs, isSource: false)
        }
        .padding(QuillSpacing.space2)
        .background {
            Capsule().fill(Color.primary.opacity(
                QuillContrast.fillOpacity(colorScheme == .dark ? 0.07 : 0.08, increased: contrast == .increased)
            ))
        }
        .onChange(of: mode) { newMode in
            if pill != newMode { pill = newMode }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: label))
    }

    private func tab(_ tab: NoteContentMode, title: String) -> some View {
        Button {
            // As a picker: pressing the open tab isn't a choice.
            guard mode != tab else { return }
            withAnimation(reduceMotion ? nil : QuillCurve.noteTab.animation) { pill = tab }
            mode = tab
        } label: {
            Text(verbatim: title)
                .quillTextStyle(.body)
                .lineLimit(1)
                // Room for a sign, as the system tabs' spaces.
                .padding(.horizontal, QuillSpacing.space24)
                .frame(minHeight: QuillControlSize.noteTab)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .matchedGeometryEffect(id: tab, in: tabs)
        .accessibilityAddTraits(mode == tab ? .isSelected : [])
    }
}

/// The open tab's pill: Liquid Glass where the system has it, else a light
/// raised fill, as under Reduce Transparency.
private struct NoteContentTabPill: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        surface
            .overlay {
                // A clear edge for the open tab.
                if contrast == .increased {
                    Capsule().strokeBorder(Color.primary.opacity(0.5), lineWidth: 1)
                }
            }
    }

    @ViewBuilder
    private var surface: some View {
        if reduceTransparency {
            raised
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, iOS 26.0, *) {
                Color.clear.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                raised
            }
            #else
            raised
            #endif
        }
    }

    private var raised: some View {
        Capsule()
            .fill(colorScheme == .dark ? Color.white.opacity(0.16) : .white)
            .shadow(color: .black.opacity(0.14), radius: 1.5, y: 0.5)
    }
}
