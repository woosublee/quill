import Foundation

/// What is kept about one note's speakers (#190), in a file of its own on the
/// Mac. Both apps read it, so keep its keys.
public struct NoteSpeakerRecord: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public private(set) var version = NoteSpeakerRecord.currentVersion
    /// As they were last made or corrected, with the transcript they fit. A
    /// later change to the transcript is fitted from here each time, so
    /// undoing that change brings every label back.
    public private(set) var labels: NoteSpeakerLabels
    /// When the labels last changed. An app that doesn't know them can send
    /// back an old copy with a newer note, so the note's own time can't tell
    /// which copy is the latest.
    public private(set) var editedAt: Date
    /// The speakers the note's summary was made with
    /// (`NoteSpeakerLabels.summarySpeakers`), to tell when they changed.
    /// Empty when they were deleted since; nil when it used none.
    public var summarySpeakers: [String]?

    public init(labels: NoteSpeakerLabels, editedAt: Date, summarySpeakers: [String]? = nil) {
        self.labels = labels
        self.editedAt = editedAt
        self.summarySpeakers = summarySpeakers
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        labels = try values.decode(NoteSpeakerLabels.self, forKey: .labels)
        // Files from before these were kept.
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        editedAt = try values.decodeIfPresent(Date.self, forKey: .editedAt) ?? .distantPast
        summarySpeakers = try values.decodeIfPresent([String].self, forKey: .summarySpeakers)
    }

    /// False for a newer format, or labels that don't fit their own text.
    public var isValid: Bool { version == Self.currentVersion && labels.isValid }

    public mutating func setLabels(_ labels: NoteSpeakerLabels, at date: Date) {
        guard labels != self.labels else { return }
        self.labels = labels
        editedAt = date
    }

    /// The speakers were named or corrected after the summary used them.
    public func summarySpeakersChanged(now labels: NoteSpeakerLabels) -> Bool {
        summarySpeakers.map { $0 != labels.summarySpeakers } ?? false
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
