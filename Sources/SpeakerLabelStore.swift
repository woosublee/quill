import Foundation
import QuillNoteCore

/// Speaker labels in files of their own, one per note, beside the note store
/// (#190): the note itself doesn't change, and deleting the folder takes
/// nothing else with it. With iCloud sync on they go with the note
/// (`PipelineHistoryStore.speakers`).
struct SpeakerLabelStore: Sendable {
    let directory: URL

    private func url(_ noteID: UUID) -> URL {
        directory.appendingPathComponent(noteID.uuidString).appendingPathExtension("json")
    }

    /// Nil when there is none, or when the file can't be used.
    func load(_ noteID: UUID) -> NoteSpeakerRecord? {
        guard let data = try? Data(contentsOf: url(noteID)) else { return nil }
        return NoteSpeakerRecord(data: data) ?? Self.unsynced(data)
    }

    /// Files from before labels synced, made only by development builds.
    private static func unsynced(_ data: Data) -> NoteSpeakerRecord? {
        struct File: Decodable {
            let labels: NoteSpeakerLabels
            let editedAt: Date?
            let summarySpeakers: [String]?
        }
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.labels.isValid else { return nil }
        return NoteSpeakerRecord(
            labels: file.labels, at: file.editedAt ?? Date(timeIntervalSince1970: 0), summarySpeakers: file.summarySpeakers)
    }

    /// The note's record as it syncs.
    func data(_ noteID: UUID) -> Data? { load(noteID)?.data }

    func save(_ stored: NoteSpeakerRecord, for noteID: UUID) throws {
        try save(stored.data, for: noteID)
    }

    func save(_ data: Data, for noteID: UUID) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: url(noteID), options: .atomic)
    }

    /// Having none to delete isn't a failure.
    func delete(_ noteID: UUID) throws {
        do { try FileManager.default.removeItem(at: url(noteID)) } catch CocoaError.fileNoSuchFile {}
    }

    /// Removes files of notes that are gone. A file saved after `date`, when
    /// the notes were listed, stays: its note may be newer than the list.
    func sweep(keeping noteIDs: Set<UUID>, savedBefore date: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "json" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  !noteIDs.contains(id),
                  let saved = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  saved < date else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Names given in other notes, the latest first, each with a note it was
    /// used in.
    func recentNames(excluding noteID: UUID) -> [(name: String, noteID: UUID)] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let newest = files.compactMap { file -> (UUID, Date)? in
            guard file.pathExtension == "json", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), id != noteID,
                  let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { return nil }
            return (id, date)
        }.sorted { $0.1 > $1.1 }
        return NoteSpeakerNameSuggestions.recentNames(
            in: newest.prefix(NoteSpeakerNameSuggestions.searchedNoteCount).lazy.compactMap { id, _ in
                load(id)?.labels.map { (noteID: id, labels: $0) }
            })
    }
}
