import Foundation

// What a sync engine reports to the coordinator and answers about iCloud
// or Drive: the Mac's CloudKit and Drive engines, and the iPhone's Drive
// engine through the shared `NoteSyncDriveEngine`.

/// What iCloud said of each audio part asked about.
public struct NoteAudioPartsLookup: Equatable, Sendable {
    public init(found: Set<NoteAudioPartID> = [], unread: Set<NoteAudioPartID> = []) {
        self.found = found
        self.unread = unread
    }

    /// Parts iCloud holds.
    public var found: Set<NoteAudioPartID> = []
    /// Parts whose own read failed: iCloud said nothing about them.
    public var unread: Set<NoteAudioPartID> = []

    /// The parts iCloud said it doesn't have. An unread part is neither
    /// there nor missing (#846, #853).
    public func missing(of parts: [NoteAudioPartID]) -> [NoteAudioPartID] {
        parts.filter { !found.contains($0) && !unread.contains($0) }
    }

    public func hasUnread(in parts: [NoteAudioPartID]) -> Bool {
        parts.contains(where: unread.contains)
    }
}

/// What iCloud's copy of a note says of its audio.
public enum NoteAudioInICloud: Equatable, Sendable {
    case noNote
    /// The record can't be read here (a newer version wrote it, say).
    case unreadable
    case noMarker
    case marker(NoteAudioManifest)

    /// From the record's payload, as fetched.
    public static func read(payload: Data?) -> NoteAudioInICloud {
        guard let payload, let record = try? NoteSyncPayload.decode(payload), !record.hasUnreadableKnownFields else {
            return .unreadable
        }
        // A newer build may name the note's audio in a way this one doesn't
        // know: its record decides nothing here.
        if case .int(let version)? = record.fields[NoteSyncRecord.schemaVersionKey], version > NoteSyncRecord.schemaVersion {
            return .unreadable
        }
        switch record.fields[NoteSyncField.audioManifest.rawValue] {
        case nil:
            return .noMarker
        case .data(let data)?:
            return NoteAudioManifest.decode(data).map(NoteAudioInICloud.marker) ?? .unreadable
        case _?:
            return .unreadable
        }
    }
}

public struct NoteAudioPartInICloud: Equatable, Sendable {
    public init(part: NoteAudioPartID, saved: Date) {
        self.part = part
        self.saved = saved
    }

    public let part: NoteAudioPartID
    public let saved: Date
}

public enum NoteAudioSendFailure: Equatable, Sendable {
    case quotaExceeded(NoteAudioPartID)
    /// Offline; the engine retries these itself.
    case network
    /// The iCloud account needs attention. Says so only: the engine keeps
    /// the part and sends it again itself.
    case accountNeedsAttention
    case failed(NoteAudioPartID)
    case deleteFailed(NoteAudioPartID)
}

public struct NoteSyncFetched: Equatable, Sendable {
    public init(noteID: UUID, payload: Data?, systemFields: Data) {
        self.noteID = noteID
        self.payload = payload
        self.systemFields = systemFields
    }

    public let noteID: UUID
    public let payload: Data?
    public let systemFields: Data
}

public enum NoteSyncSendFailure: Equatable, Sendable {
    case serverChanged(noteID: UUID, serverPayload: Data?, serverSystemFields: Data)
    case quotaExceeded(noteID: UUID)
    case network(noteID: UUID)
    /// The iCloud account needs attention. Says so only: the engine keeps
    /// the change and sends it again itself.
    case accountNeedsAttention
    case unknownItemOnDelete(noteID: UUID)
    /// iCloud has no record for the saved change tag (another Mac removed
    /// it): the save is tried again without the tag.
    case unknownItemOnSave(noteID: UUID)
    /// Any other failed delete: retried as a delete.
    case deleteFailed(noteID: UUID)
    case other(noteID: UUID)
}

/// A note's record as iCloud holds it now.
public enum NoteCloudCopy: Equatable, Sendable {
    case noNote
    /// This record couldn't be read from iCloud right now.
    case failed
    case found(NoteSyncFetched)
}

public enum NoteAudioPartFetchError: Error, Equatable, Sendable {
    /// iCloud has no such part.
    case missing
    case offline
    case failed
}
