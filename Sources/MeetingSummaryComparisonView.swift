import SwiftUI
import QuillDesignTokens
import QuillNoteCore
import QuillNoteUI
import QuillSummaryFormatCore

/// An edited summary next to a newly made one (#262).
struct MeetingSummaryComparisonView: View {
    let current: MeetingSummaryEnvelope
    let candidate: MeetingSummaryEnvelope
    let sourceQuoteIsValid: (String) -> Bool
    let onKeepCurrent: () -> Void
    let onUseNew: () -> Bool

    /// Matches the Summary tab's width, so the chosen side lands where the
    /// summary then shows.
    private static let summaryWidth = QuillLayoutSize.summaryMaxWidth
    private static let summaryMargin = QuillSpacing.space40

    var body: some View {
        NoteComparisonView(
            labels: NoteComparisonLabels(.summary, isCurrentEdited: current.isEdited) { localizedCatalogString($0) },
            layout: .sideBySide,
            landing: NoteComparisonLanding(
                width: { total in
                    min(max(total - Self.summaryMargin * 2, 0), Self.summaryWidth)
                },
                topPadding: { _ in 14 }
            ),
            actions: NoteComparisonActions(keepCurrent: onKeepCurrent, useNew: onUseNew)
        ) {
            if current.isEdited { editedMarker }
        } side: { side, isChosen, _ in
            MeetingSummaryReadOnlyContent(
                content: side == .current ? current.content : candidate.content,
                sourceQuoteIsValid: sourceQuoteIsValid,
                matchesEditor: isChosen
            )
        }
    }

    /// Looks like the Summary tab's marker, which takes its place next.
    private var editedMarker: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil")
                .font(.system(size: 11, weight: .medium))
            Text("Edited summary")
            Text(verbatim: "·")
                .foregroundStyle(.tertiary)
            Text("Revert to Original")
                .foregroundStyle(Color.accentColor)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

/// The current transcript next to a retranscribed one (#457). The chosen
/// side lands like the Transcript tab's text: full width, 40 pt insets. When
/// the note shows its speakers, each side shows them as the note will (#985).
struct TranscriptComparisonView: View {
    let current: String
    let candidate: String
    /// Nil when the note has no speakers, or hides them.
    let speakers: NoteSpeakerLabels?
    /// The speakers moved to the new transcript; nil when it's too different.
    let fittedToCandidate: () async -> SpeakerLabelController.LabelsAhead?
    let onKeepCurrent: () -> Void
    /// With the new side's speakers as they were shown here.
    let onUseNew: (SpeakerLabelController.LabelsAhead?) -> Bool

    @State private var fitted: Fitted?

    private struct FittingInput: Equatable {
        let candidate: String
        let speakers: NoteSpeakerLabels?
    }

    private struct Fitted {
        let input: FittingInput
        let ahead: SpeakerLabelController.LabelsAhead?
    }

    /// Where the note's first turn starts: below the strip of names, the fade
    /// above the list, and nothing more, since a turn brings its own margin.
    private static let turnsTopPadding: CGFloat = 38 + 14

    var body: some View {
        let input = FittingInput(candidate: candidate, speakers: speakers)
        let isReady = speakers == nil || fitted?.input == input
        let ahead = isReady && speakers != nil ? fitted?.ahead : nil
        let newSpeakers = ahead?.labels
        NoteComparisonView(
            labels: NoteComparisonLabels(.transcript) { localizedCatalogString($0) },
            layout: .sideBySide,
            comparedTexts: (current, candidate),
            landing: NoteComparisonLanding(
                width: { total in max(total - 80, 0) },
                topPadding: { side in
                    (side == .current ? speakers : newSpeakers) == nil ? 20 : Self.turnsTopPadding
                }
            ),
            notice: isReady && speakers != nil && newSpeakers == nil
                ? localizedCatalogString(NoteComparisonCopy.speakersDropped) : nil,
            isReady: isReady,
            actions: NoteComparisonActions(keepCurrent: onKeepCurrent, useNew: { onUseNew(ahead) })
        ) {
            EmptyView()
        } side: { side, _, pieces in
            Group {
                if let labels = side == .current ? speakers : newSpeakers {
                    NoteComparisonTurns(labels.comparisonTurns, transcript: labels.transcript, pieces: pieces)
                } else {
                    NoteComparisonText(side == .current ? current : candidate, pieces: pieces)
                }
            }
            .font(.system(size: 15))
            .lineSpacing(5)
        }
        .task(id: input) {
            guard speakers != nil else { return }
            let ahead = await fittedToCandidate()
            if !Task.isCancelled { fitted = Fitted(input: input, ahead: ahead) }
        }
    }
}

extension NoteSpeakerLabels {
    fileprivate var comparisonTurns: [NoteComparisonTurn] {
        turns.map { turn in
            let speaker = speaker(turn.speaker)
            return NoteComparisonTurn(
                id: turn.id, name: SpeakerLabelController.name(of: speaker), color: speaker?.shownColor,
                time: NoteAudioDuration.text(turn.start),
                overlap: turn.overlaps ? localizedCatalogString("Overlap") : nil, length: turn.length)
        }
    }
}

/// A summary's sections as plain text, for comparing. Laid out like
/// `MeetingSummaryView`, so the chosen side turns into the Summary tab
/// without moving; `matchesEditor` adds the rows only the editor has.
private struct MeetingSummaryReadOnlyContent: View {
    let content: MeetingSummaryContent
    let sourceQuoteIsValid: (String) -> Bool
    let matchesEditor: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            section("Overview") {
                Text(content.overview.text)
            }
            pointSection("Key Points", content.keyPoints)
            pointSection("Decisions", content.decisions)
            section("Action Items") {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(content.actionItems) { item in
                        actionRow(item)
                    }
                    trailingRow(isEmpty: content.actionItems.isEmpty, newRowTitle: "New Action Item", isAction: true)
                }
            }
            pointSection("Open Questions", content.openQuestions)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func pointSection(
        _ title: LocalizedStringKey,
        _ points: [MeetingSummaryPoint]
    ) -> some View {
        section(title) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(points) { point in
                    HStack(alignment: .top, spacing: 10) {
                        Circle()
                            .fill(Color.secondary.opacity(0.45))
                            .frame(width: 4, height: 4)
                            .padding(.top, 6)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(point.text)
                            sourceLine(point.sourceQuote)
                        }
                    }
                }
                trailingRow(isEmpty: points.isEmpty, newRowTitle: "New Item", isAction: false)
            }
        }
    }

    private func actionRow(_ item: MeetingSummaryActionItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle(item.task, isOn: .constant(item.isCompleted))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.task)
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                Text(metadata(item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                sourceLine(item.sourceQuote)
            }
        }
    }

    /// "None" for an empty section while comparing; the editor's dimmed
    /// new-row line once this side is chosen.
    @ViewBuilder
    private func trailingRow(
        isEmpty: Bool,
        newRowTitle: LocalizedStringKey,
        isAction: Bool
    ) -> some View {
        if matchesEditor {
            HStack(spacing: 10) {
                if isAction {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1)
                        .frame(width: 13, height: 13)
                } else {
                    Circle()
                        .fill(Color.secondary.opacity(0.45))
                        .frame(width: 4, height: 4)
                }
                Text(newRowTitle)
            }
            .foregroundStyle(.tertiary)
        } else if isEmpty {
            Text("None")
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func sourceLine(_ quote: String?) -> some View {
        if let quote = quote?.trimmingCharacters(in: .whitespacesAndNewlines),
           !quote.isEmpty,
           sourceQuoteIsValid(quote) {
            Label("View in Transcript", systemImage: "text.magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func section<Content: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space12) {
            Text(title)
                .quillTextStyle(.summarySectionTitle)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func metadata(_ item: MeetingSummaryActionItem) -> String {
        let owner = item.owner.flatMap { $0.isEmpty ? nil : $0 }
            ?? localizedCatalogString("Owner needs review")
        let dueDate = item.dueDate.flatMap { $0.isEmpty ? nil : $0 }
            ?? localizedCatalogString("Due date needs review")
        return "\(owner) · \(dueDate)"
    }
}
