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

    /// The result with quotes the plain transcript has. Quotes from elsewhere,
    /// such as the calendar event's title, stay. One that is only a speaker's
    /// name was never said, so it leaves the summary unverified.
    public func plainQuotes(_ result: MeetingSummaryGenerationResult) -> MeetingSummaryGenerationResult {
        let named = namedSource.transcript
        var isVerified = true
        let event = source.calendar.map { [$0.title] + $0.attendees } ?? []
        func plain(_ quote: String) -> String {
            let isInTranscript = MeetingSummarySourceLocator.range(of: quote, in: named) != nil
            // An event's "Mina: Planning" isn't Mina saying "Planning".
            if !isInTranscript, event.contains(where: { $0.contains(quote) }) { return quote }
            if let found = labels.transcriptQuote(quote, name: name) { return found }
            if isInTranscript { isVerified = false }
            return quote
        }
        let changed = result.replacingSourceQuotes(plain)
        return isVerified ? changed : changed.replacingSourceQuotes(isVerified: false) { $0 }
    }
}
