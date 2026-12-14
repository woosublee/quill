import Foundation
import QuillNoteCore

/// What is kept about one note's speakers.
struct StoredSpeakerLabels: Codable, Equatable, Sendable {
    /// As they were last made or corrected, with the transcript they fit. A
    /// later change to the transcript is fitted from here each time, so
    /// undoing that change brings every label back.
    var labels: NoteSpeakerLabels
    /// The names the note's summary was made with, to tell when they changed.
    var summaryNames: [String]?
}

/// Speaker labels in files of their own, one per note, beside the note store
/// (#190): the note itself doesn't change, and deleting the folder takes
/// nothing else with it. They stay on this Mac.
struct SpeakerLabelStore: Sendable {
    let directory: URL

    private func url(_ noteID: UUID) -> URL {
        directory.appendingPathComponent(noteID.uuidString).appendingPathExtension("json")
    }

    /// Nil when there is none, or when the file can't be used.
    func load(_ noteID: UUID) -> StoredSpeakerLabels? {
        guard let data = try? Data(contentsOf: url(noteID)),
              let stored = try? JSONDecoder().decode(StoredSpeakerLabels.self, from: data),
              stored.labels.isValid else { return nil }
        return stored
    }

    func save(_ stored: StoredSpeakerLabels, for noteID: UUID) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(stored).write(to: url(noteID), options: .atomic)
    }

    func delete(_ noteID: UUID) {
        try? FileManager.default.removeItem(at: url(noteID))
    }

    /// An empty file: the note's summary used speaker names that were deleted
    /// since. The names themselves aren't kept.
    private func namedSummaryURL(_ noteID: UUID) -> URL {
        directory.appendingPathComponent(noteID.uuidString).appendingPathExtension("named-summary")
    }

    func hasNamedSummary(_ noteID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: namedSummaryURL(noteID).path)
    }

    func setNamedSummary(_ isNamed: Bool, for noteID: UUID) {
        if isNamed {
            try? Data().write(to: namedSummaryURL(noteID))
        } else {
            try? FileManager.default.removeItem(at: namedSummaryURL(noteID))
        }
    }

    /// Removes files of notes that are gone. A file saved after `date`, when
    /// the notes were listed, stays: its note may be newer than the list.
    func sweep(keeping noteIDs: Set<UUID>, savedBefore date: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where ["json", "named-summary"].contains(file.pathExtension) {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  !noteIDs.contains(id),
                  let saved = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  saved < date else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Names given in other notes, the latest first, each with a note it was
    /// used in.
    func recentNames(excluding noteID: UUID, limit: Int) -> [(name: String, noteID: UUID)] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let newest = files.compactMap { file -> (UUID, Date)? in
            guard file.pathExtension == "json", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), id != noteID,
                  let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { return nil }
            return (id, date)
        }.sorted { $0.1 > $1.1 }
        var result: [(String, UUID)] = []
        var seen = Set<String>()
        for (id, _) in newest.prefix(50) {
            for name in load(id)?.labels.speakers.compactMap(\.name) ?? [] where seen.insert(name).inserted {
                result.append((name, id))
                if result.count == limit { return result }
            }
        }
        return result
    }
}
