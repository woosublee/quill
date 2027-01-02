import Foundation

/// What was typed in the note list's search field, and how it's compared
/// with a note's text: anywhere in it, ignoring case and accents.
public struct NoteSearchQuery: Equatable, Sendable {
    /// Which text matches however its spaces and line breaks were typed.
    public enum Whitespace: Sendable {
        /// Only the titles, which show on one line (the Mac).
        case titles
        /// All of it, as one text (the iPhone).
        case everywhere

        /// `text` as it's compared, to keep when a search reads it often:
        /// with `everywhere`, each run of spaces and line breaks is one space.
        public func comparable(_ text: String) -> String {
            switch self {
            case .titles: return text
            case .everywhere: return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
        }
    }

    public let text: String
    public let whitespace: Whitespace
    /// What titles are compared with: on one line, like the titles (a pasted
    /// "A\nB" finds the title "A B", #361).
    fileprivate let titleText: String

    public init(_ typed: String, whitespace: Whitespace) {
        self.whitespace = whitespace
        text = whitespace.comparable(typed).trimmingCharacters(in: .whitespacesAndNewlines)
        titleText = NoteTitleText.oneLine(text) ?? text
    }

    /// Nothing to search for, so every note shows.
    public var isEmpty: Bool { text.isEmpty }

    /// Whether `text`, already `comparable`, has the query in it.
    public func isFound(in text: String?) -> Bool { Self.isFound(self.text, in: text) }

    fileprivate static func isFound(_ query: String, in text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        return text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

/// The parts of a note that search reads, with its saved summary
/// (`MeetingSummaryContent.searchableText`), which each app reads when it's
/// needed. A note named only by its date isn't found by that date.
public struct NoteSearchFields: Equatable, Sendable {
    /// The title the person gave the note.
    public var customTitle: String?
    /// The title of its calendar event.
    public var calendarTitle: String?
    /// The transcript the note shows.
    public var transcript: String

    public init(customTitle: String?, calendarTitle: String?, transcript: String) {
        self.customTitle = customTitle
        self.calendarTitle = calendarTitle
        self.transcript = transcript
    }

    /// Everything as one text, compared with `Whitespace.everywhere`.
    public func searchText(summary: String?) -> String {
        NoteSearchQuery.Whitespace.everywhere.comparable(
            [customTitle ?? "", calendarTitle ?? "", transcript, summary ?? ""].joined(separator: "\n")
        )
    }

    /// Whether the note shows for `query`. `summary` is read only when it
    /// decides.
    public func matches(_ query: NoteSearchQuery, summary: @autoclosure () -> String?) -> Bool {
        if query.isEmpty { return true }
        switch query.whitespace {
        case .titles: return matchesOutsideSummary(query) || query.isFound(in: summary())
        case .everywhere: return query.isFound(in: searchText(summary: summary()))
        }
    }

    /// Whether only the saved summary has `query` in it, so the note opens
    /// on its Summary tab, where the match is visible.
    public func matchesOnlyInSummary(_ query: NoteSearchQuery, summary: @autoclosure () -> String?) -> Bool {
        guard !query.isEmpty, !matchesOutsideSummary(query) else { return false }
        return query.isFound(in: summary().map(query.whitespace.comparable))
    }

    private func matchesOutsideSummary(_ query: NoteSearchQuery) -> Bool {
        switch query.whitespace {
        case .titles:
            return NoteSearchQuery.isFound(query.titleText, in: NoteTitleText.oneLine(customTitle))
                || NoteSearchQuery.isFound(query.titleText, in: NoteTitleText.oneLine(calendarTitle))
                || query.isFound(in: transcript)
        case .everywhere:
            return query.isFound(in: searchText(summary: nil))
        }
    }
}
