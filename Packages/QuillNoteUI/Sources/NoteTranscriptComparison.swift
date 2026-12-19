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
        let isReady = !isFittingCurrent && (currentTurns == nil || fitted?.input == input)
        let newTurns = isReady && currentTurns != nil ? fitted?.turns : nil
        NoteComparisonView(
            labels: labels,
            layout: layout,
            comparedTexts: (current, candidate),
            landing: landing.map { landing in
                NoteComparisonLanding(width: landing.width, topPadding: { side in
                    (side == .current ? currentTurns : newTurns) == nil ? landing.textTop : landing.turnsTop
                })
            },
            notice: isReady && currentTurns != nil && newTurns == nil ? labels.speakersDropped : nil,
            isReady: isReady,
            isSaving: isSaving,
            actions: actions
        ) {
            EmptyView()
        } side: { side, _, pieces in
            let text = side == .current ? current : candidate
            Group {
                if let turns = side == .current ? currentTurns : newTurns {
                    NoteComparisonTurns(turns, transcript: text, pieces: pieces)
                } else {
                    NoteComparisonText(text, pieces: pieces)
                }
            }
            .quillTextStyle(.transcript)
        }
        .task(id: input) {
            guard currentTurns != nil else { return }
            let turns = await fitTurns()
            if !Task.isCancelled { fitted = Fitted(input: input, turns: turns) }
        }
    }
}
