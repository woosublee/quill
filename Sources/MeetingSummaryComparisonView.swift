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
        NoteSummaryComparison(
            labels: NoteComparisonLabels(.summary, isCurrentEdited: current.isEdited) { localizedCatalogString($0) },
            layout: .sideBySide,
            current: MeetingSummaryReadOnlyContent.items(current.content),
            new: MeetingSummaryReadOnlyContent.items(candidate.content),
            landing: NoteComparisonLanding(
                width: { total in
                    min(max(total - Self.summaryMargin * 2, 0), Self.summaryWidth)
                },
                topPadding: { _ in 14 }
            ),
            actions: NoteComparisonActions(keepCurrent: onKeepCurrent, useNew: onUseNew)
        ) {
            if current.isEdited { editedMarker }
        } side: { side, isChosen in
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

/// The current transcript next to a retranscribed one (#457), in the view
/// shared with the iPhone. The chosen side lands like the Transcript tab's
/// text: full width, 40 pt insets.
struct TranscriptComparisonView: View {
    let current: String
    let candidate: String
    /// Nil when the note has no speakers, or hides them.
    let speakers: NoteSpeakerLabels?
    /// They are still being moved to the current transcript.
    let isFittingSpeakers: Bool
    /// The speakers moved to the new transcript; nil when it's too different.
    let fitSpeakers: () async -> NoteSpeakerLabels?
    let onKeepCurrent: () -> Void
    let onUseNew: () -> Bool

    var body: some View {
        NoteTranscriptComparison(
            labels: NoteComparisonLabels(.transcript) { localizedCatalogString($0) },
            layout: .sideBySide,
            current: current,
            candidate: candidate,
            currentTurns: speakers.map(Self.turns),
            isFittingCurrent: isFittingSpeakers,
            fitTurns: { await fitSpeakers().map(Self.turns) },
            // The first turn is below the strip of names (38) and the fade
            // above the list (14), and brings its own margin.
            landing: .init(width: { total in max(total - 80, 0) }, textTop: 20, turnsTop: 38 + 14),
            actions: NoteComparisonActions(keepCurrent: onKeepCurrent, useNew: onUseNew)
        )
    }

    private static func turns(_ labels: NoteSpeakerLabels) -> [NoteComparisonTurn] {
        labels.turns.map { turn in
            let speaker = labels.speaker(turn.speaker)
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

    /// The overview has no id of its own.
    private static let overviewID = UUID()

    /// What each section draws, in order, for finding what changed.
    static func items(_ content: MeetingSummaryContent) -> [[NoteSummaryMarks.Item]] {
        func points(_ points: [MeetingSummaryPoint]) -> [NoteSummaryMarks.Item] {
            points.map { .init(id: $0.id, text: $0.text) }
        }
        return [
            [.init(id: overviewID, text: content.overview.text)], points(content.keyPoints), points(content.decisions),
            content.actionItems.map { .init(id: $0.id, text: $0.task, detail: metadata($0)) },
            points(content.openQuestions)
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            section("Overview") {
                NoteSummaryMarkedText(content.overview.text, item: Self.overviewID)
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
                            NoteSummaryMarkedText(point.text, item: point.id)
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
                NoteSummaryMarkedText(item.task, item: item.id)
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                NoteSummaryMarkedText(Self.metadata(item), item: item.id, isDetail: true)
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

    private static func metadata(_ item: MeetingSummaryActionItem) -> String {
        let owner = item.owner.flatMap { $0.isEmpty ? nil : $0 }
            ?? localizedCatalogString("Owner needs review")
        let dueDate = item.dueDate.flatMap { $0.isEmpty ? nil : $0 }
            ?? localizedCatalogString("Due date needs review")
        return "\(owner) · \(dueDate)"
    }
}
