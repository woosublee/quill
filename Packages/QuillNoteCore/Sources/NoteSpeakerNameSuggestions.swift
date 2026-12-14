import Foundation

/// Names offered while naming a speaker. They only save typing: any name can
/// be typed, and nothing here recognizes a voice.
public struct NoteSpeakerNameSuggestions {
    public struct Item: Identifiable, Equatable, Sendable {
        public let name: String
        /// The note a name from another note was used in.
        public let detail: String?
        public var id: String { name }

        public init(name: String, detail: String?) {
            self.name = name
            self.detail = detail
        }
    }

    public let attendees: [Item]
    public let recent: [Item]

    public init(attendees: [Item], recent: [Item]) {
        self.attendees = attendees
        self.recent = recent
    }

    /// How many recent names show before anything is typed. Typing searches
    /// all that were found.
    public static let shownRecentCount = 5
    private static let searchedRecentCount = 50
    /// How many notes to look for names in, the latest first.
    public static let searchedNoteCount = 100

    /// Names given in other notes, each once, with the latest note it was
    /// used in. `notes` come latest first and are read only as far as needed.
    public static func recentNames(
        in notes: some Sequence<(noteID: UUID, labels: NoteSpeakerLabels)>
    ) -> [(name: String, noteID: UUID)] {
        var result: [(name: String, noteID: UUID)] = []
        var seen = Set<String>()
        for (noteID, labels) in notes {
            for name in labels.speakers.compactMap(\.name) where seen.insert(name).inserted {
                result.append((name, noteID))
                if result.count == searchedRecentCount { return result }
            }
        }
        return result
    }

    /// Attendees with nothing typed, or recent names when there are none;
    /// with a name typed, what matches in both. The title is a copy key.
    public func matching(_ typed: String, unchanged: Bool) -> (titleKey: String, items: [Item])? {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty || unchanged {
            if !attendees.isEmpty { return ("Calendar Attendees", Array(attendees.prefix(8))) }
            return recent.isEmpty ? nil : ("Recently Used Names", Array(recent.prefix(Self.shownRecentCount)))
        }
        var seen = Set<String>()
        let found = (attendees + recent).filter {
            $0.name.localizedCaseInsensitiveContains(typed) && seen.insert($0.name).inserted
        }
        guard !found.isEmpty, found.map(\.name) != [typed] else { return nil }
        return ("Suggestions", Array(found.prefix(8)))
    }

    /// A typed name nobody on the attendee list has.
    public func isUnlisted(_ typed: String) -> Bool {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        return !typed.isEmpty && !attendees.isEmpty
            && !(attendees + recent).contains { $0.name.localizedCaseInsensitiveContains(typed) }
    }
}
