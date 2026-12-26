import Foundation
import QuillNoteCore
import QuillSummaryFormatCore

extension PipelineHistoryItem {
    var meetingSummary: MeetingSummaryEnvelope? {
        guard let meetingSummaryJSON else { return nil }
        return try? JSONDecoder().decode(
            MeetingSummaryEnvelope.self,
            from: meetingSummaryJSON
        )
    }

    func withMeetingSummary(
        _ summary: MeetingSummaryEnvelope?
    ) -> PipelineHistoryItem {
        let encoded = summary.flatMap { try? JSONEncoder().encode($0) }
        return copying(
            meetingSummaryJSON: encoded,
            spokenLanguageCode: spokenLanguageCode,
            spokenLanguageResolution: spokenLanguageResolution,
            meetingSummaryAttempt: meetingSummaryAttempt,
            customTitle: customTitle,
            postProcessedTranscript: postProcessedTranscript
        )
    }

    func withMeetingSummaryAttempt(
        _ attempt: MeetingSummaryAttempt?
    ) -> PipelineHistoryItem {
        copying(
            meetingSummaryJSON: meetingSummaryJSON,
            spokenLanguageCode: spokenLanguageCode,
            spokenLanguageResolution: spokenLanguageResolution,
            meetingSummaryAttempt: attempt,
            customTitle: customTitle,
            postProcessedTranscript: postProcessedTranscript
        )
    }
}

/// Matches notes against the Note Browser search text, with the search shared
/// with the iPhone app (`NoteSearchFields`). It checks the title, calendar
/// title, the transcript the detail view shows (processed, or raw when there
/// is no processed text), and saved meeting summary.
/// Decoded summary text is cached per note and reused while the stored JSON
/// is unchanged, so typing does not decode every summary on each keystroke.
final class NoteSearchMatcher {
    private var summaryTextCache: [UUID: (json: Data, text: String)] = [:]

    func matches(_ item: PipelineHistoryItem, query: String) -> Bool {
        item.searchFields.matches(Self.query(query), summary: summaryText(for: item))
    }

    /// True when a non-empty query matches the note only through its saved
    /// meeting summary, not its title, calendar title, or processed
    /// transcript. The Note Browser uses this to open such a note on the
    /// Summary tab, where the match is visible.
    func matchesOnlyInSummary(_ item: PipelineHistoryItem, query: String) -> Bool {
        item.searchFields.matchesOnlyInSummary(Self.query(query), summary: summaryText(for: item))
    }

    /// Drops cached summary text for notes that no longer exist, so a
    /// deleted note's summary doesn't linger in memory.
    func retainCache(for ids: Set<UUID>) {
        summaryTextCache = summaryTextCache.filter { ids.contains($0.key) }
    }

    /// Drops all cached summary text, for example when search is cleared.
    func clearCache() {
        summaryTextCache.removeAll()
    }

    var cachedNoteCount: Int { summaryTextCache.count }

    private static func query(_ typed: String) -> NoteSearchQuery {
        NoteSearchQuery(typed, whitespace: .titles)
    }

    private func summaryText(for item: PipelineHistoryItem) -> String? {
        guard let json = item.meetingSummaryJSON else {
            summaryTextCache[item.id] = nil
            return nil
        }
        if let cached = summaryTextCache[item.id], cached.json == json {
            return cached.text
        }
        let text = item.meetingSummary?.content.searchableText ?? ""
        summaryTextCache[item.id] = (json, text)
        return text
    }
}

private extension PipelineHistoryItem {
    /// With the transcript the note shows: the processed one, or the raw one
    /// when there is no processed text.
    var searchFields: NoteSearchFields {
        NoteSearchFields(
            customTitle: customTitle,
            calendarTitle: calendarMatch?.title,
            transcript: postProcessedTranscript.isEmpty ? rawTranscript : postProcessedTranscript
        )
    }
}
