import CloudKit
import CryptoKit
import Foundation

/// What both apps' CloudKit engines ask iCloud apart from `CKSyncEngine`:
/// which parts and notes it holds, whether the notes zone is there, and what
/// it said of a zone's delete. Each app keeps its engine, and what it does
/// with the answers. The versions that take `read` hold the rules, so tests
/// run them without iCloud.
public enum NoteSyncCloudReads {
    public typealias RecordResults = [CKRecord.ID: Result<CKRecord, Error>]

    /// A stalled request gives up rather than wait for CloudKit's long
    /// default. For requests that carry no audio.
    public static func timeLimit() -> CKOperation.Configuration {
        let limit = CKOperation.Configuration()
        limit.timeoutIntervalForRequest = 30
        limit.timeoutIntervalForResource = 60
        return limit
    }

    // MARK: - Errors

    /// The zone isn't there: never made, deleted by Quill, or deleted by
    /// the user in the system's settings.
    public static func isZoneGone(_ code: CKError.Code) -> Bool {
        NoteSyncCloudRecord.sendErrorKind(code) == .zoneGone
    }

    /// A per-record lookup error that is about that record alone (#846), not
    /// iCloud being busy, offline, or the account: those can come back on
    /// every record and should fail the whole lookup.
    public static func isAboutThisRecordOnly(_ error: Error) -> Bool {
        guard let code = (error as? CKError)?.code else { return false }
        switch code {
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited,
             .zoneBusy, .notAuthenticated, .accountTemporarilyUnavailable, .quotaExceeded,
             .managedAccountRestricted, .operationCancelled, .badContainer, .missingEntitlement,
             .internalError, .partialFailure, .serverResponseLost, .incompatibleVersion:
            return false
        default:
            return true
        }
    }

    // MARK: - Zones

    /// Why iCloud didn't delete a zone, from that zone's own result: a
    /// request can go through with one zone refused. Nil when the zone is
    /// gone, also when it already was; `unanswered` when iCloud said nothing
    /// of it.
    public static func zoneDeleteRefusal(_ result: Result<Void, Error>?, unanswered: Error) -> Error? {
        switch result {
        case .success?:
            return nil
        case .failure(let error)?:
            if let code = (error as? CKError)?.code, isZoneGone(code) { return nil }
            return error
        case nil:
            return unanswered
        }
    }

    /// Whether iCloud has the notes zone; nil when it couldn't be asked.
    public static func notesZoneExists(in database: CKDatabase) async -> Bool? {
        await notesZoneExists { _ = try await database.recordZone(for: NoteSyncCloudRecord.zoneID()) }
    }

    public static func notesZoneExists(read: () async throws -> Void) async -> Bool? {
        do {
            try await read()
            return true
        } catch let error as CKError where isZoneGone(error.code) {
            return false
        } catch {
            return nil
        }
    }

    // MARK: - Account

    /// Tells iCloud accounts apart, to know whose audio was left behind: a
    /// hash of the account's record name, so the name itself isn't kept.
    /// Nil when iCloud can't say who is signed in.
    public static func accountID(in container: CKContainer) async -> String? {
        guard let name = try? await container.userRecordID().recordName else { return nil }
        return accountID(recordName: name)
    }

    public static func accountID(recordName: String) -> String {
        SHA256.hash(data: Data(recordName.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Audio parts

    /// Looks parts up a few hundred at a time, asking for one small field
    /// only. A part iCloud doesn't have, or a missing zone, reads as absent;
    /// a part whose own read failed is listed as unread (#846); any other
    /// error throws. `unansweredIsUnread` says whether a part iCloud's reply
    /// leaves out reads as unread, or as absent.
    public static func lookUpAudioParts(
        _ parts: [NoteAudioPartID], in database: CKDatabase, unansweredIsUnread: Bool
    ) async throws -> NoteAudioPartsLookup {
        try await lookUpAudioParts(parts, unansweredIsUnread: unansweredIsUnread) { recordIDs in
            try await database.configuredWith(configuration: timeLimit()) { database in
                try await database.records(for: recordIDs, desiredKeys: NoteAudioCloudRecord.lookupKeys)
            }
        }
    }

    public static func lookUpAudioParts(
        _ parts: [NoteAudioPartID], unansweredIsUnread: Bool, read: ([CKRecord.ID]) async throws -> RecordResults
    ) async throws -> NoteAudioPartsLookup {
        var lookup = NoteAudioPartsLookup()
        for start in stride(from: 0, to: parts.count, by: 200) {
            let chunk = parts[start..<min(start + 200, parts.count)]
            let results: RecordResults
            do {
                results = try await read(chunk.map(NoteAudioCloudRecord.recordID(for:)))
            } catch let error as CKError where isZoneGone(error.code) {
                continue
            }
            for part in chunk {
                switch results[NoteAudioCloudRecord.recordID(for: part)] {
                case .success?:
                    lookup.found.insert(part)
                case .failure(let error)?:
                    if let code = (error as? CKError)?.code, code == .unknownItem || isZoneGone(code) { continue }
                    // Only an error about this record alone leaves it unread;
                    // one about iCloud or the account says nothing of any part.
                    guard isAboutThisRecordOnly(error) else { throw error }
                    lookup.unread.insert(part)
                case nil:
                    if unansweredIsUnread { lookup.unread.insert(part) }
                }
            }
        }
        return lookup
    }

    /// One page of the audio zone's changes. `Token` is CloudKit's change
    /// token.
    public struct AudioPartsPage<Token> {
        let records: RecordResults
        let token: Token
        let moreComing: Bool

        public init(records: RecordResults, token: Token, moreComing: Bool) {
            self.records = records
            self.token = token
            self.moreComing = moreComing
        }
    }

    /// Every part in the audio zone, read from the start of its changes;
    /// only part names and save dates, never the audio. None when the zone
    /// is missing.
    public static func allAudioParts(in database: CKDatabase) async throws -> [NoteAudioPartInICloud] {
        try await allAudioParts { (since: CKServerChangeToken?) in
            let changes = try await database.configuredWith(configuration: timeLimit()) { database in
                try await database.recordZoneChanges(
                    inZoneWith: NoteAudioCloudRecord.zoneID(),
                    since: since,
                    desiredKeys: NoteAudioCloudRecord.lookupKeys
                )
            }
            return AudioPartsPage(
                records: changes.modificationResultsByID.mapValues { $0.map(\.record) },
                token: changes.changeToken,
                moreComing: changes.moreComing
            )
        }
    }

    public static func allAudioParts<Token>(
        read: (Token?) async throws -> AudioPartsPage<Token>
    ) async throws -> [NoteAudioPartInICloud] {
        var parts: [NoteAudioPartInICloud] = []
        var token: Token?
        var moreComing = true
        while moreComing {
            let page: AudioPartsPage<Token>
            do {
                page = try await read(token)
            } catch let error as CKError where isZoneGone(error.code) {
                return []
            }
            for (recordID, result) in page.records {
                guard let part = NoteAudioCloudRecord.part(from: recordID) else { continue }
                // The last save counts; without a date, a part counts as just
                // saved, so it stays.
                let record = try? result.get()
                parts.append(NoteAudioPartInICloud(part: part, saved: record?.modificationDate ?? record?.creationDate ?? Date()))
            }
            token = page.token
            moreComing = page.moreComing
        }
        return parts
    }

    // MARK: - Notes

    /// These notes' records in iCloud, payload only, in batches: nil for a
    /// note iCloud doesn't hold (or no zone), or that one record's error.
    /// `timeLimited` keeps a stalled request from holding up its caller.
    public static func noteRecords(
        _ ids: Set<UUID>, in database: CKDatabase, timeLimited: Bool
    ) async throws -> [UUID: Result<CKRecord?, Error>] {
        try await noteRecords(ids) { recordIDs in
            guard timeLimited else {
                return try await database.records(for: recordIDs, desiredKeys: NoteSyncCloudRecord.payloadKeys)
            }
            return try await database.configuredWith(configuration: timeLimit()) { database in
                try await database.records(for: recordIDs, desiredKeys: NoteSyncCloudRecord.payloadKeys)
            }
        }
    }

    public static func noteRecords(
        _ ids: Set<UUID>, read: ([CKRecord.ID]) async throws -> RecordResults
    ) async throws -> [UUID: Result<CKRecord?, Error>] {
        var notes: [UUID: Result<CKRecord?, Error>] = [:]
        let all = Array(ids)
        for start in stride(from: 0, to: all.count, by: 100) {
            let batch = all[start..<min(start + 100, all.count)].map(NoteSyncCloudRecord.recordID(for:))
            let results: RecordResults
            do {
                results = try await read(batch)
            } catch let error as CKError where isZoneGone(error.code) {
                for recordID in batch { NoteSyncCloudRecord.noteID(from: recordID).map { notes[$0] = .success(nil) } }
                continue
            }
            for (recordID, result) in results {
                guard let id = NoteSyncCloudRecord.noteID(from: recordID) else { continue }
                switch result {
                case .success(let record):
                    notes[id] = .success(record)
                case .failure(let error as CKError) where error.code == .unknownItem || isZoneGone(error.code):
                    notes[id] = .success(nil)
                case .failure(let error):
                    notes[id] = .failure(error)
                }
            }
        }
        return notes
    }
}
