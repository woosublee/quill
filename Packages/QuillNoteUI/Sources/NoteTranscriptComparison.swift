import QuillDesignTokens
import SwiftUI

/// The current transcript with a retranscribed one (#457), on both apps. When
/// the note shows its speakers, each side shows them as the note will (#985);
/// a new transcript too different to keep them is plain text, and the prompt
/// says so.
public struct NoteTranscriptComparison: View {
    private let labels: NoteComparisonLabels
    private let layout: NoteComparisonLayout
    private let current: String
    private let candidate: String
    private let currentTurns: [NoteComparisonTurn]?
    private let isFittingCurrent: Bool
    private let fitTurns: () async -> [NoteComparisonTurn]?
    private let landing: Landing?
    private let isSaving: Bool
    private let actions: NoteComparisonActions

    @State private var fitted: Fitted?
    /// What the sides showed when one was chosen. The note gets its new text
    /// before the comparison closes, and until then nothing on screen changes
    /// (#987). Nil again when the choice couldn't be saved.
    @State private var chosen: Shown?

    private struct Shown {
        let current: String
        let candidate: String
        let currentTurns: [NoteComparisonTurn]?
        let newTurns: [NoteComparisonTurn]?
    }

    /// Where the chosen side lands, when the comparison has its own scroll
    /// view (the Mac).
    public struct Landing {
        let width: (CGFloat) -> CGFloat
        let textTop: CGFloat
        let turnsTop: CGFloat

        /// - Parameters:
        ///   - textTop: the space above the note's plain text.
        ///   - turnsTop: the space above its first turn.
        public init(width: @escaping (CGFloat) -> CGFloat, textTop: CGFloat, turnsTop: CGFloat) {
            self.width = width
            self.textTop = textTop
            self.turnsTop = turnsTop
        }
    }

    private struct FittingInput: Equatable {
        let candidate: String
        let currentTurns: [NoteComparisonTurn]?
    }

    /// Also runs again when a choice couldn't be saved, since the note's
    /// speakers may have changed during the save.
    private struct FittingTask: Equatable {
        let input: FittingInput
        let isChosen: Bool
    }

    private struct Fitted {
        let input: FittingInput
        let turns: [NoteComparisonTurn]?
    }

    /// - Parameters:
    ///   - currentTurns: the speakers the note shows; nil when it has none or
    ///     hides them, and then neither side shows any.
    ///   - isFittingCurrent: the note's speakers are still being moved to its
    ///     current text, so `currentTurns` isn't known yet. No side can be
    ///     chosen until it is.
    ///   - fitTurns: the same speakers moved to the new transcript; nil when
    ///     it's too different.
    public init(
        labels: NoteComparisonLabels,
        layout: NoteComparisonLayout,
        current: String,
        candidate: String,
        currentTurns: [NoteComparisonTurn]?,
        isFittingCurrent: Bool = false,
        fitTurns: @escaping () async -> [NoteComparisonTurn]?,
        landing: Landing? = nil,
        isSaving: Bool = false,
        actions: NoteComparisonActions
    ) {
        self.labels = labels
        self.layout = layout
        self.current = current
        self.candidate = candidate
        self.currentTurns = currentTurns
        self.isFittingCurrent = isFittingCurrent
        self.fitTurns = fitTurns
        self.landing = landing
        self.isSaving = isSaving
        self.actions = actions
    }

    public var body: some View {
        let input = FittingInput(candidate: candidate, currentTurns: currentTurns)
        let isFitted = !isFittingCurrent && (currentTurns == nil || fitted?.input == input)
        let live = Shown(
            current: current, candidate: candidate, currentTurns: currentTurns,
            newTurns: isFitted && currentTurns != nil ? fitted?.turns : nil)
        let isReady = isFitted || chosen != nil
        let shown = chosen ?? live
        NoteComparisonView(
            labels: labels,
            layout: layout,
            comparedTexts: (shown.current, shown.candidate),
            landing: landing.map { landing in
                NoteComparisonLanding(width: landing.width, topPadding: { side in
                    (side == .current ? shown.currentTurns : shown.newTurns) == nil ? landing.textTop : landing.turnsTop
                })
            },
            notice: isReady && shown.currentTurns != nil && shown.newTurns == nil ? labels.speakersDropped : nil,
            isReady: isReady,
            isSaving: isSaving,
            actions: NoteComparisonActions(
                keepCurrent: {
                    chosen = live
                    actions.keepCurrent()
                },
                useNew: {
                    chosen = live
                    let isSaved = await actions.useNew()
                    if !isSaved { chosen = nil }
                    return isSaved
                }
            )
        ) {
            EmptyView()
        } side: { side, _, pieces in
            let text = side == .current ? shown.current : shown.candidate
            Group {
                if let turns = side == .current ? shown.currentTurns : shown.newTurns {
                    NoteComparisonTurns(turns, transcript: text, pieces: pieces)
                } else {
                    NoteComparisonText(text, pieces: pieces)
                }
            }
            .quillTextStyle(.transcript)
        }
        .task(id: FittingTask(input: input, isChosen: chosen != nil)) {
            guard currentTurns != nil, chosen == nil, fitted?.input != input else { return }
            let turns = await fitTurns()
            if !Task.isCancelled { fitted = Fitted(input: input, turns: turns) }
        }
    }
}
