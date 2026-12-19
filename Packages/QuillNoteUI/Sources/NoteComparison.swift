import SwiftUI
import QuillDesignTokens

// The Keep/Use comparison both apps show after a retranscription or a
// summary regeneration (#262, #457, #982). The whole screen is here: the
// prompt, the two equal cards, each side's button, the marks on changed
// words, the compact layout, and how a chosen side lands. Each app passes
// its localized copy, what each side draws, and what a choice does.

/// One side of a comparison.
public enum NoteComparisonSide: Hashable, CaseIterable, Sendable {
    case current
    case candidate
}

/// How the two sides lay out, from the window's width class (decision c1).
/// A regular or wide window puts the two cards side by side, as the Mac
/// does; a compact one (a phone, a narrow iPad window) shows one side at a
/// time, switched by the titles in its card. The window decides, not the
/// note column, so the Mac, whose window is always wide, keeps its cards
/// side by side down to its narrowest note column.
public enum NoteComparisonLayout: Equatable, Sendable {
    case sideBySide
    case oneAtATime

    public init(windowClass: QuillWidthClass) {
        self = windowClass == .compact ? .oneAtATime : .sideBySide
    }

    /// The side a compact comparison shows first: the new one (c5).
    public static let firstShownSide = NoteComparisonSide.candidate
}

/// The comparison's copy keys. Each app translates them with its own
/// String Catalog.
public struct NoteComparisonCopy: Equatable, Sendable {
    public let prompt: String
    public let keepCurrent: String
    public let useNew: String
    public let currentTag: String
    public let newTag: String

    public static let transcript = Self(
        prompt: "Choose the transcript to use",
        keepCurrent: "Keep Current Transcript",
        useNew: "Use New Transcript",
        currentTag: "Current Transcript",
        newTag: "New Transcript"
    )

    public static let summary = Self(
        prompt: "Choose the summary to use",
        keepCurrent: "Keep Current Summary",
        useNew: "Use New Summary",
        currentTag: "Current Summary",
        newTag: "New Summary"
    )

    /// Beside the current summary's tag when it was edited.
    public static let editedNote = "Edited"

    /// How many places changed, beside the prompt.
    public static let oneChange = "1 change"
    public static let manyChangesFormat = "%lld changes"
    /// The note shows its speakers, and the new transcript is too different
    /// to keep them.
    public static let speakersDropped = "The new transcript won't keep the speakers."

    public func tag(_ side: NoteComparisonSide) -> String {
        side == .current ? currentTag : newTag
    }

    public var allKeys: [String] { [prompt, keepCurrent, useNew, currentTag, newTag] }
}

/// The comparison's localized text.
public struct NoteComparisonLabels {
    let prompt: String
    let keepCurrent: String
    let useNew: String
    let currentTitle: String
    let newTitle: String
    /// A note beside the current side's title, such as "Edited".
    let currentNote: String?
    let speakersDropped: String
    let changes: (Int) -> String

    /// - Parameter localize: looks a key up in the app's own catalog.
    public init(_ copy: NoteComparisonCopy, isCurrentEdited: Bool = false, localize: @escaping (String) -> String) {
        prompt = localize(copy.prompt)
        keepCurrent = localize(copy.keepCurrent)
        useNew = localize(copy.useNew)
        currentTitle = localize(copy.currentTag)
        newTitle = localize(copy.newTag)
        currentNote = isCurrentEdited ? localize(NoteComparisonCopy.editedNote) : nil
        speakersDropped = localize(NoteComparisonCopy.speakersDropped)
        changes = { count in
            count == 1
                ? localize(NoteComparisonCopy.oneChange)
                : String(format: localize(NoteComparisonCopy.manyChangesFormat), count)
        }
    }

    func title(_ side: NoteComparisonSide) -> String { side == .current ? currentTitle : newTitle }
    func action(_ side: NoteComparisonSide) -> String { side == .current ? keepCurrent : useNew }
}

/// What choosing a side does.
public struct NoteComparisonActions {
    let keepCurrent: @MainActor () -> Void
    /// False when the new content couldn't be saved; both sides come back.
    let useNew: @MainActor () async -> Bool

    public init(
        keepCurrent: @escaping @MainActor () -> Void,
        useNew: @escaping @MainActor () async -> Bool
    ) {
        self.keepCurrent = keepCurrent
        self.useNew = useNew
    }
}

/// How the chosen side ends up, so it lands where the note then shows it.
public struct NoteComparisonLanding {
    /// The chosen side's width for the note's full width.
    let width: (CGFloat) -> CGFloat
    /// The space above the chosen side.
    let topPadding: (NoteComparisonSide) -> CGFloat

    public init(width: @escaping (CGFloat) -> CGFloat, topPadding: @escaping (NoteComparisonSide) -> CGFloat) {
        self.width = width
        self.topPadding = topPadding
    }
}

/// Which side is on screen in a compact window, and the choice being made.
@MainActor
final class NoteComparisonModel: ObservableObject {
    @Published var shownSide = NoteComparisonLayout.firstShownSide
    /// Set once a side is chosen, until its content replaces the comparison.
    @Published private(set) var choice: NoteComparisonSide?

    /// A choice is made once. `duration` is how long the landing takes
    /// before the content is replaced.
    func choose(
        _ side: NoteComparisonSide, actions: NoteComparisonActions,
        animation: Animation, after duration: TimeInterval = 0
    ) {
        guard choice == nil else { return }
        withAnimation(animation) { choice = side }
        Task { @MainActor in
            if duration > 0 { try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000)) }
            switch side {
            case .current:
                actions.keepCurrent()
            case .candidate:
                if await !actions.useNew() {
                    withAnimation(animation) { choice = nil }
                }
            }
        }
    }
}

/// The cards' look, the same for both sides.
public enum NoteComparisonCardStyle {
    public static let padding = QuillSpacing.space16
    public static let cornerRadius = QuillRadius.radius16
    public static let gap = QuillSpacing.space16
    public static let fillOpacity = 0.045
}

/// Text with its changed words marked as the note marks a summary's source.
/// It takes the style around it, like `Text`.
struct NoteMarkedText: View {
    let text: String
    let pieces: [NoteTextChanges.Piece]?

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiatesWithoutColor

    init(_ text: String, pieces: [NoteTextChanges.Piece]?) {
        self.text = text
        self.pieces = pieces
    }

    var body: Text {
        guard let pieces else { return Text(verbatim: text) }
        var marked = AttributedString()
        for piece in pieces {
            var part = AttributedString(piece.text)
            if piece.isChanged {
                part.backgroundColor = Color.yellow.opacity(0.28)
                if contrast == .increased || differentiatesWithoutColor { part.underlineStyle = .single }
            }
            marked += part
        }
        return Text(marked)
    }
}

/// One side's whole text, with the changed words marked.
public struct NoteComparisonText: View {
    let text: String
    let pieces: [NoteTextChanges.Piece]?

    public init(_ text: String, pieces: [NoteTextChanges.Piece]?) {
        self.text = text
        self.pieces = pieces
    }

    public var body: some View {
        NoteMarkedText(text, pieces: pieces)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

/// Shows the current content with a newly made one before anything is saved.
///
/// With a `landing` (the Mac) it scrolls by itself, each side's title and
/// button stay at the top, and choosing a side stretches it across while the
/// other slides out; with Reduce Motion the other side just fades. Without
/// one it lays out inside the note's own scroll view, and in a compact window
/// the screen floats its button with `noteComparisonFloatingButton`.
public struct NoteComparisonView<Side: View, ChosenHeader: View>: View {
    private let labels: NoteComparisonLabels
    private let layout: NoteComparisonLayout
    private let comparedTexts: (current: String, new: String)?
    private let changeCount: Int?
    private let landing: NoteComparisonLanding?
    private let notice: String?
    private let isReady: Bool
    private let isSaving: Bool
    private let actions: NoteComparisonActions
    private let chosenCurrentHeader: ChosenHeader
    private let side: (NoteComparisonSide, _ isChosen: Bool, _ pieces: [NoteTextChanges.Piece]?) -> Side

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var model = NoteComparisonModel()
    @State private var found: FoundChanges?

    private struct FoundChanges {
        let current: String
        let new: String
        let changes: NoteTextChanges?
    }

    /// The marks belong to the two texts they were found in. While a text
    /// that changed under the comparison (a sync) is compared again, it is
    /// drawn without marks, never as the old text.
    private var changes: NoteTextChanges? {
        guard let found, let comparedTexts,
              found.current == comparedTexts.current, found.new == comparedTexts.new else { return nil }
        return found.changes
    }

    /// - Parameters:
    ///   - comparedTexts: the two texts whose changed words are marked; nil
    ///     marks nothing.
    ///   - changeCount: how many places changed, when the app marks them.
    ///   - notice: something to know before choosing, under the prompt.
    ///   - isReady: false while the app works out what a side draws. Its place
    ///     stays empty, and no side can be chosen.
    ///   - isSaving: the app is saving a choice made elsewhere.
    ///   - chosenCurrentHeader: shown above the chosen current side as it
    ///     lands, like the note's own marker ("Edited summary").
    ///   - side: draws one side's content.
    public init(
        labels: NoteComparisonLabels,
        layout: NoteComparisonLayout,
        comparedTexts: (current: String, new: String)? = nil,
        changeCount: Int? = nil,
        landing: NoteComparisonLanding? = nil,
        notice: String? = nil,
        isReady: Bool = true,
        isSaving: Bool = false,
        actions: NoteComparisonActions,
        @ViewBuilder chosenCurrentHeader: () -> ChosenHeader,
        @ViewBuilder side: @escaping (NoteComparisonSide, _ isChosen: Bool, _ pieces: [NoteTextChanges.Piece]?) -> Side
    ) {
        self.labels = labels
        self.layout = layout
        self.comparedTexts = comparedTexts
        self.changeCount = changeCount
        self.landing = landing
        self.notice = notice
        self.isReady = isReady
        self.isSaving = isSaving
        self.actions = actions
        self.chosenCurrentHeader = chosenCurrentHeader()
        self.side = side
    }

    private static var sideMargin: CGFloat { 28 }
    /// Beside a title, at its size: the number of changes, "Edited".
    private static var detailStyle: QuillTypeStyle {
        let title = QuillTypeStyle.bannerTitle
        return QuillTypeStyle(size: title.size, lineHeight: title.lineHeight, weight: 400, dynamicStyle: title.dynamicStyle)
    }
    /// Gone before the chosen side's text moves up to where they were.
    private static var folding: AnyTransition { .opacity.animation(QuillCurve.comparisonFold.animation) }

    public var body: some View {
        Group {
            if let landing {
                scrolling(landing)
            } else {
                inline
            }
        }
        .task(id: comparedTexts.map { [$0.current, $0.new] }) {
            guard let comparedTexts else { return }
            // A long transcript is compared off the main thread.
            let changes = await Task.detached(priority: .userInitiated) {
                NoteTextChanges.between(comparedTexts.current, and: comparedTexts.new)
            }.value
            guard !Task.isCancelled else { return }
            found = FoundChanges(current: comparedTexts.current, new: comparedTexts.new, changes: changes)
        }
    }

    // MARK: The prompt

    private var prompt: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space4) {
            promptLine
            if let notice {
                Text(verbatim: notice)
                    .quillTextStyle(Self.detailStyle)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var promptLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: QuillSpacing.space8) {
            Text(verbatim: labels.prompt)
                .quillTextStyle(.bannerTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: QuillSpacing.space8)
            if let count = changes?.count ?? changeCount, count > 0 {
                Text(verbatim: labels.changes(count))
                    .quillTextStyle(Self.detailStyle)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: In the note's scroll view

    private var isBusy: Bool { isSaving || model.choice != nil || !isReady }

    private var inline: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space12) {
            prompt
            switch layout {
            case .sideBySide:
                // The current side first, as on the Mac.
                VStack(spacing: 0) {
                    HStack(spacing: NoteComparisonCardStyle.gap) {
                        cardHeader(.current)
                        cardHeader(.candidate)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: NoteComparisonCardStyle.gap) {
                        cardBody(.current)
                        cardBody(.candidate)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            case .oneAtATime:
                VStack(alignment: .leading, spacing: 0) {
                    sideTitles
                    content(model.shownSide, isChosen: false)
                }
                .padding(.horizontal, NoteComparisonCardStyle.padding)
                .padding(.bottom, NoteComparisonCardStyle.padding)
                .background { cardShape(top: true, bottom: true).fill(cardFill) }
                .preference(key: NoteComparisonFloatingChoice.Key.self, value: NoteComparisonFloatingChoice(
                    title: labels.action(model.shownSide), isEnabled: !isBusy, action: { choose(model.shownSide) }
                ))
            }
        }
        .disabled(isBusy)
        .modifier(DimmedWhenSlow(isBusy: isBusy && isReady, opacity: 0.6))
    }

    /// The card's two titles switch sides. They are plain text, so they don't
    /// read as a second row of tabs under Transcript and Summary.
    private var sideTitles: some View {
        let titles = ForEach(NoteComparisonSide.allCases, id: \.self) { side in
            let isShown = model.shownSide == side
            Button {
                model.shownSide = side
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: QuillSpacing.space4) {
                    // As wide as the wider of its two weights, so switching
                    // moves nothing.
                    ZStack(alignment: .leading) {
                        Text(verbatim: labels.title(side)).fontWeight(.bold).hidden()
                        Text(verbatim: labels.title(side)).fontWeight(.medium).hidden()
                        Text(verbatim: labels.title(side))
                            .fontWeight(isShown ? .bold : .medium)
                            .foregroundStyle(isShown ? .primary : .secondary)
                    }
                    .font(.subheadline)
                    // Using the new side replaces the person's own edits.
                    if side == .current, let note = labels.currentNote {
                        Text(verbatim: note)
                            .quillTextStyle(Self.detailStyle)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: QuillControlSize.touchMin)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoteComparisonButtonStyle())
            .accessibilityAddTraits(isShown ? .isSelected : [])
        }
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) { titles }
            } else {
                HStack(spacing: QuillSpacing.space16) { titles }
            }
        }
        .padding(.bottom, QuillSpacing.space4)
        .accessibilityElement(children: .contain)
    }

    // MARK: With its own scroll view

    private func scrolling(_ landing: NoteComparisonLanding) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // The prompt and titles fold away while the chosen side
            // stretches, so it lands where the note then shows it.
            if model.choice == nil {
                prompt
                    .padding(.horizontal, Self.sideMargin)
                    .padding(.top, QuillSpacing.space16)
                    .padding(.bottom, QuillSpacing.space12)
                    .transition(Self.folding)
            }
            GeometryReader { geometry in
                let total = geometry.size.width
                let half = max((total - Self.sideMargin * 2 - NoteComparisonCardStyle.gap) / 2, 0)
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        Section {
                            landingCards(half: half, landed: landing.width(total))
                                .padding(.top, model.choice.map(landing.topPadding) ?? 0)
                                .padding(.bottom, 96)
                        } header: {
                            if model.choice == nil {
                                HStack(spacing: NoteComparisonCardStyle.gap) {
                                    cardHeader(.current).frame(width: half)
                                    cardHeader(.candidate).frame(width: half)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity)
                                // The text scrolls away under the titles.
                                .background(QuillColor.surfaceNote(for: colorScheme))
                                .transition(Self.folding)
                            }
                        }
                    }
                }
            }
        }
    }

    private func landingCards(half: CGFloat, landed: CGFloat) -> some View {
        let choice = model.choice
        let pushes = choice != nil && !reduceMotion
        let currentWidth = pushes ? (choice == .current ? landed : 0) : half
        let newWidth = pushes ? (choice == .candidate ? landed : 0) : half
        return HStack(alignment: .top, spacing: pushes ? 0 : NoteComparisonCardStyle.gap) {
            // A pushed-out side keeps its width and slides out of its edge.
            landingCard(.current, width: choice == .current ? currentWidth : half)
                .frame(width: currentWidth, alignment: .trailing)
                .clipped()
                .opacity(choice == .candidate ? 0 : 1)
            landingCard(.candidate, width: choice == .candidate ? newWidth : half)
                .frame(width: newWidth, alignment: .leading)
                .clipped()
                .opacity(choice == .current ? 0 : 1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private func landingCard(_ side: NoteComparisonSide, width: CGFloat) -> some View {
        let isChosen = model.choice == side
        return VStack(alignment: .leading, spacing: QuillSpacing.space20) {
            if isChosen, side == .current { chosenCurrentHeader }
            content(side, isChosen: isChosen)
        }
        .padding([.horizontal, .bottom], isChosen ? 0 : NoteComparisonCardStyle.padding)
        .frame(width: max(width, 0), alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            if !isChosen { cardShape(top: false, bottom: true).fill(cardFill) }
        }
    }

    // MARK: A card

    private func content(_ which: NoteComparisonSide, isChosen: Bool) -> some View {
        side(which, isChosen, isChosen ? nil : which == .current ? changes?.current : changes?.new)
            .opacity(isReady ? 1 : 0)
    }

    private func cardBody(_ side: NoteComparisonSide) -> some View {
        content(side, isChosen: false)
            .padding([.horizontal, .bottom], NoteComparisonCardStyle.padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { cardShape(top: false, bottom: true).fill(cardFill) }
    }

    /// A side's title and its button, the top of its card.
    private func cardHeader(_ side: NoteComparisonSide) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: QuillSpacing.space8) {
                cardTitle(side)
                Spacer(minLength: QuillSpacing.space8)
                cardButton(side)
            }
            VStack(alignment: .leading, spacing: QuillSpacing.space8) {
                cardTitle(side)
                cardButton(side, wrapsTitle: true)
            }
        }
        .padding(NoteComparisonCardStyle.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { cardShape(top: true, bottom: false).fill(cardFill) }
    }

    private func cardTitle(_ side: NoteComparisonSide) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: QuillSpacing.space8) {
            Text(verbatim: labels.title(side))
                .quillTextStyle(.bannerTitle)
                .accessibilityAddTraits(.isHeader)
            if side == .current, let note = labels.currentNote {
                Text(verbatim: note)
                    .quillTextStyle(Self.detailStyle)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func cardButton(_ side: NoteComparisonSide, wrapsTitle: Bool = false) -> some View {
        let button = NoteComparisonButton(title: labels.action(side), wrapsTitle: wrapsTitle) { choose(side) }
        #if os(macOS)
        // Return keeps what is saved; replacing it takes a click.
        if side == .current {
            button.keyboardShortcut(.defaultAction).disabled(!isReady)
        } else {
            button.disabled(!isReady)
        }
        #else
        button
        #endif
    }

    private func choose(_ side: NoteComparisonSide) {
        guard landing != nil else {
            model.choose(side, actions: actions, animation: QuillCurve.comparisonSettle.animation)
            return
        }
        let curve = reduceMotion ? QuillCurve.comparisonSettle : QuillCurve.comparisonPush
        model.choose(side, actions: actions, animation: curve.animation, after: curve.duration)
    }

    private var cardFill: Color {
        Color.primary.opacity(
            QuillContrast.fillOpacity(NoteComparisonCardStyle.fillOpacity, increased: contrast == .increased)
        )
    }

    private func cardShape(top: Bool, bottom: Bool) -> UnevenRoundedRectangle {
        let radius = NoteComparisonCardStyle.cornerRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: top ? radius : 0, bottomLeadingRadius: bottom ? radius : 0,
            bottomTrailingRadius: bottom ? radius : 0, topTrailingRadius: top ? radius : 0,
            style: .continuous
        )
    }
}

/// A compact comparison's one button, which chooses the side on screen. The
/// comparison hands it up to the screen that floats it.
struct NoteComparisonFloatingChoice {
    let title: String
    let isEnabled: Bool
    let action: () -> Void

    struct Key: PreferenceKey {
        static var defaultValue: NoteComparisonFloatingChoice? { nil }

        static func reduce(value: inout NoteComparisonFloatingChoice?, nextValue: () -> NoteComparisonFloatingChoice?) {
            value = value ?? nextValue()
        }
    }
}

extension View {
    /// Floats a compact comparison's button at the bottom of this view, the
    /// note's scroll view, where the toolbar is otherwise. `place` gives it
    /// the screen's own margins.
    public func noteComparisonFloatingButton<Placed: View>(
        @ViewBuilder place: @escaping (NoteComparisonButton) -> Placed
    ) -> some View {
        overlayPreferenceValue(NoteComparisonFloatingChoice.Key.self, alignment: .bottom) { choice in
            if let choice {
                place(NoteComparisonButton(title: choice.title, isLarge: true, action: choice.action))
                    .disabled(!choice.isEnabled)
            }
        }
    }
}

/// A neutral glass capsule: neither side is recommended by its color.
public struct NoteComparisonButton: View {
    let title: String
    var isLarge = false
    /// In a card too narrow for its one-line title, so it stays in the card.
    var wrapsTitle = false
    let action: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    public var body: some View {
        Button(action: action) {
            label
                .lineLimit(wrapsTitle ? nil : 1)
                .multilineTextAlignment(.center)
                .foregroundStyle(.primary)
                .modifier(DimmedWhenSlow(isBusy: !isEnabled, opacity: 0.5))
                .padding(.horizontal, isLarge ? QuillSpacing.space24 : QuillSpacing.space12)
                .padding(.vertical, wrapsTitle ? QuillSpacing.space4 : 0)
                .frame(maxWidth: isLarge ? .infinity : nil, minHeight: height)
                .background { surface }
                .overlay {
                    if contrast == .increased {
                        Capsule().strokeBorder(Color.primary.opacity(0.5), lineWidth: 1)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(NoteComparisonButtonStyle())
        .fixedSize(horizontal: !isLarge && !wrapsTitle, vertical: true)
    }

    private var label: some View {
        #if os(macOS)
        Text(verbatim: title).quillTextStyle(.bannerTitle)
        #else
        Text(verbatim: title).font(.system(isLarge ? .body : .subheadline, weight: .semibold))
        #endif
    }

    private var height: CGFloat {
        #if os(macOS)
        QuillSpacing.space24
        #else
        isLarge ? QuillControlSize.noteToolbar : QuillControlSize.touchMin
        #endif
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
            .fill(colorScheme == .dark ? Color(white: 0.28) : .white)
            .shadow(color: .black.opacity(0.14), radius: 1.5, y: 0.5)
    }
}

/// Dims only what stays busy for a while: a short save would read as a flash
/// (#987). Nothing else is animated, so text that changes meanwhile doesn't
/// fade over the old one.
private struct DimmedWhenSlow: ViewModifier {
    let isBusy: Bool
    let opacity: Double
    @State private var isSlow = false

    func body(content: Content) -> some View {
        content
            .opacity(isBusy && isSlow ? opacity : 1)
            .task(id: isBusy) {
                isSlow = false
                guard isBusy else { return }
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(QuillCurve.comparisonSettle.animation) { isSlow = true }
            }
    }
}

/// Dims a press. The plain style also dims a disabled button at once; here
/// `DimmedWhenSlow` does, so a short save doesn't flash.
private struct NoteComparisonButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct NoteWindowWidthClassKey: EnvironmentKey {
    static let defaultValue = QuillWidthClass.compact
}

extension EnvironmentValues {
    /// The width class of the window (scene) the view is in, set by the
    /// app's root view. Views inside the note read it where the rule is the
    /// window's, such as `NoteComparisonLayout`.
    public var noteWindowWidthClass: QuillWidthClass {
        get { self[NoteWindowWidthClassKey.self] }
        set { self[NoteWindowWidthClassKey.self] = newValue }
    }
}
