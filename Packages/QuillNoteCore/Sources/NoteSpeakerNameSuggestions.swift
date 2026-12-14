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

    /// Attendees with nothing typed, or recent names when there are none;
    /// with a name typed, what matches in both. The title is a copy key.
    public func matching(_ typed: String, unchanged: Bool) -> (titleKey: String, items: [Item])? {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty || unchanged {
            if !attendees.isEmpty { return ("Calendar Attendees", Array(attendees.prefix(8))) }
            return recent.isEmpty ? nil : ("Recently Used Names", recent)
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
