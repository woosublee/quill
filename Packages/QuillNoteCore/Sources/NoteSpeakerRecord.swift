import Foundation

/// What is kept and synced about one note's speakers (#190): the labels, and
/// the speakers the note's summary was made with. Each has the time it last
/// changed, and the later one wins when two devices differ. An app that
/// doesn't know them can send back an old copy with a newer note, so the
/// note's own times can't tell.
///
/// The bytes are a JSON object of entries by key, each with its time (`at`,
/// in milliseconds) and its value as JSON text. Both apps read it: keep the
/// keys. A value or a key from a newer build is kept and synced, not shown.
public struct NoteSpeakerRecord: Equatable, Sendable {
    private struct Entry: Codable, Equatable, Sendable {
        var at: Date
        /// Nil once it was deleted: the time stays, so an older copy can't
        /// bring it back.
        var json: String?
    }

    private static let labelsKey = "labels"
    private static let summaryKey = "summarySpeakers"

    private var entries: [String: Entry]
    /// As they were last made or corrected, with the transcript they fit. A
    /// later change to the transcript is fitted from here each time, so
    /// undoing that change brings every label back. Nil when there are none,
    /// or none this build can read.
    public private(set) var labels: NoteSpeakerLabels?
    /// The speakers the note's summary was made with
    /// (`NoteSpeakerLabels.summarySpeakers`), to tell when they changed.
    /// Empty when they were deleted since; nil when it used none.
    public private(set) var summarySpeakers: [String]?

    public init() { entries = [:] }

    public init(labels: NoteSpeakerLabels, at date: Date, summarySpeakers: [String]? = nil) {
        self.init()
        setLabels(labels, at: date)
        setSummarySpeakers(summarySpeakers, at: date)
    }

    private init(entries: [String: Entry]) {
        self.entries = entries
        labels = entries[Self.labelsKey]?.json.flatMap(Self.decode).flatMap { (labels: NoteSpeakerLabels) in
            labels.isValid ? labels : nil
        }
        summarySpeakers = entries[Self.summaryKey]?.json.flatMap(Self.decode)
    }

    /// Nil for bytes that aren't a record.
    public init?(data: Data) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let entries = try? decoder.decode([String: Entry].self, from: data) else { return nil }
        self.init(entries: entries)
    }

    /// The same bytes for the same record on every device.
    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return (try? encoder.encode(entries)) ?? Data("{}".utf8)
    }

    /// Nothing was ever kept.
    public var isEmpty: Bool { entries.isEmpty }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.entries == rhs.entries }

    /// Nil deletes them. The summary's speakers go with them, and are kept
    /// only as "some were used": ones found later still differ.
    public mutating func setLabels(_ labels: NoteSpeakerLabels?, at date: Date) {
        guard labels != self.labels else { return }
        self.labels = labels
        set(Self.labelsKey, labels.flatMap(Self.encode), at: date)
        if labels == nil, summarySpeakers != nil { setSummarySpeakers([], at: date) }
    }

    /// Keeps the time also when the speakers are the same: it's that of the
    /// latest summary, which another device's may be older than.
    public mutating func setSummarySpeakers(_ speakers: [String]?, at date: Date) {
        guard speakers != nil || entries[Self.summaryKey] != nil else { return }
        summarySpeakers = speakers
        set(Self.summaryKey, speakers.flatMap(Self.encode), at: date)
    }

    /// The note's text changed: keeps labels for that text only, so nothing
    /// deleted from the transcript stays here, or syncs. `base` is the record
    /// from before the changes, which labels are fitted from, when an earlier
    /// text had more of them. Labels that don't fit any more go.
    public mutating func fitLabels(to transcript: String, from base: NoteSpeakerRecord? = nil, at date: Date) {
        guard let from = base?.labels ?? labels, labels?.fits(transcript) != true else { return }
        let isBlank = transcript.allSatisfy(\.isWhitespace)
        let hadLabels = labels != nil
        setLabels(isBlank ? nil : from.fits(transcript) ? from : from.fitted(to: transcript), at: date)
        // Back with the text, and so is what the summary used, unless one
        // was made since.
        if !hadLabels, labels != nil, summarySpeakers == [], let used = base?.summarySpeakers {
            setSummarySpeakers(used, at: date)
        }
    }

    /// The speakers were named or corrected after the summary used them.
    public func summarySpeakersChanged(now labels: NoteSpeakerLabels) -> Bool {
        summarySpeakers.map { $0 != labels.summarySpeakers } ?? false
    }

    /// The later change of each, and on a tie the one that sorts higher, so
    /// every device settles on the same.
    public func merged(with other: NoteSpeakerRecord) -> NoteSpeakerRecord {
        NoteSpeakerRecord(entries: entries.merging(other.entries) { mine, theirs in
            if mine.at != theirs.at { return mine.at > theirs.at ? mine : theirs }
            return (mine.json ?? "") >= (theirs.json ?? "") ? mine : theirs
        })
    }

    /// Always later than what it replaces, also when another device's clock
    /// is ahead: the person saw that one and changed it.
    private mutating func set(_ key: String, _ json: String?, at date: Date) {
        let milliseconds = { (date: Date) in (date.timeIntervalSince1970 * 1000).rounded() }
        let previous = entries[key].map { milliseconds($0.at) + 1 } ?? -.infinity
        entries[key] = Entry(
            at: Date(timeIntervalSince1970: max(milliseconds(date), previous) / 1000), json: json)
    }

    private static func decode<T: Decodable>(_ json: String) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private static func encode<T: Encodable>(_ value: T) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) }
    }
}

extension NoteSpeakerLabels {
    /// Who says each turn, in order, and from which second: changes with a
    /// name, a moved turn, or part of one, not with typing in a turn or the
    /// app's language. A name never starts with a line
    /// break, so it can't be taken for a number.
    public var summarySpeakers: [String] {
        turns.map { turn in
            (speaker(turn.speaker).map { $0.name ?? "\n\($0.id)" } ?? "\n") + "\n@\(Int(turn.start))"
        }
    }
}
