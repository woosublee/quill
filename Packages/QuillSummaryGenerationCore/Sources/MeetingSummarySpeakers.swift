import Foundation
import QuillNoteCore
import QuillSummaryFormatCore

/// A summary of a transcript with speakers (#190). The generator reads the
/// transcript with names, so action items can name their owner. The saved
/// summary doesn't: its quotes and fingerprint stay those of the plain
/// transcript, which every device has.
public struct MeetingSummarySpeakers: Sendable {
    private let labels: NoteSpeakerLabels
    private let source: MeetingSummarySource
    private let name: @Sendable (NoteSpeakerLabels.Speaker?) -> String

    /// Nil for labels made for another transcript.
    public init?(
        labels: NoteSpeakerLabels, source: MeetingSummarySource,
        name: @escaping @Sendable (NoteSpeakerLabels.Speaker?) -> String
    ) {
        guard labels.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            == source.transcript.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        self.labels = labels
        self.source = source
        self.name = name
    }

    /// What the generator reads in place of the plain source.
    public var namedSource: MeetingSummarySource {
        MeetingSummarySource(
            transcript: labels.summaryText(name: name),
            calendar: source.calendar,
            languageContext: source.languageContext
        )
    }

    /// The result with quotes the plain transcript has.
    public func plainQuotes(_ result: MeetingSummaryGenerationResult) -> MeetingSummaryGenerationResult {
        result.replacingSourceQuotes { labels.transcriptQuote($0, name: name) }
    }
}
