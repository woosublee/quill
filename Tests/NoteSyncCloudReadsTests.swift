import CloudKit
import Foundation
import QuillNoteSyncCore

/// The rules both CloudKit engines read iCloud's answers by, run on made-up
/// answers: no test here reaches iCloud.
@main
@MainActor
struct NoteSyncCloudReadsTests {
    static func main() async throws {
        testOnlyARecordOwnErrorIsAboutIt()
        testZoneDeleteRefusal()
        await testNotesZoneExists()
        testAccountID()
        try await testPartsAreLookedUpInChunks()
        try await testAPartReadsAsFoundMissingOrUnread()
        try await testALookupFailsOnAnErrorAboutICloud()
        try await testAllAudioPartsReadsEveryPage()
        try await testAllAudioPartsOfAMissingZone()
        try await testNoteRecords()
        print("NoteSyncCloudReadsTests passed")
    }

    /// #846: a per-record error about that record alone leaves it unread, so
    /// only its note waits; iCloud being busy, offline, or the account still
    /// fails the whole lookup, so no note is held back for a day.
    private static func testOnlyARecordOwnErrorIsAboutIt() {
        for code in [CKError.Code.permissionFailure, .serverRejectedRequest, .invalidArguments, .assetFileNotFound] {
            precondition(NoteSyncCloudReads.isAboutThisRecordOnly(CKError(code)), "\(code) is about the record")
        }
        for code in [CKError.Code.networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited,
                     .zoneBusy, .notAuthenticated, .quotaExceeded, .accountTemporarilyUnavailable] {
            precondition(!NoteSyncCloudReads.isAboutThisRecordOnly(CKError(code)), "\(code) is about iCloud")
        }
        precondition(!NoteSyncCloudReads.isAboutThisRecordOnly(URLError(.timedOut)))
    }

    private static func testZoneDeleteRefusal() {
        func refusal(_ result: Result<Void, Error>?) -> Error? {
            NoteSyncCloudReads.zoneDeleteRefusal(result, unanswered: CocoaError(.fileNoSuchFile))
        }
        precondition(refusal(.success(())) == nil)
        precondition(refusal(.failure(CKError(.zoneNotFound))) == nil, "already gone")
        precondition(refusal(.failure(CKError(.userDeletedZone))) == nil, "already gone")
        precondition((refusal(.failure(CKError(.serviceUnavailable))) as? CKError)?.code == .serviceUnavailable)
        precondition(refusal(.failure(URLError(.timedOut))) is URLError)
        precondition(refusal(nil) is CocoaError, "no answer isn't a delete")
    }

    private static func testNotesZoneExists() async {
        let there = await NoteSyncCloudReads.notesZoneExists {}
        precondition(there == true)
        for code in [CKError.Code.zoneNotFound, .userDeletedZone] {
            let gone = await NoteSyncCloudReads.notesZoneExists { throw CKError(code) }
            precondition(gone == false)
        }
        for error in [CKError(.networkFailure) as Error, URLError(.timedOut)] {
            let unknown = await NoteSyncCloudReads.notesZoneExists { throw error }
            precondition(unknown == nil, "couldn't be asked")
        }
    }

    /// Saved on both apps, so the hash must never change.
    private static func testAccountID() {
        precondition(NoteSyncCloudReads.accountID(recordName: "abc")
            == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    // MARK: Audio parts

    private static func parts(_ count: Int) -> [NoteAudioPartID] {
        let id = UUID()
        return (0..<count).map { NoteAudioPartID(noteID: id, key: "0123456789abcdef", index: $0) }
    }

    private static func record(_ part: NoteAudioPartID) -> CKRecord {
        CKRecord(recordType: NoteAudioCloudRecord.recordType, recordID: NoteAudioCloudRecord.recordID(for: part))
    }

    private static func testPartsAreLookedUpInChunks() async throws {
        let parts = parts(450)
        var sizes: [Int] = []
        let lookup = try await NoteSyncCloudReads.lookUpAudioParts(parts, unansweredIsUnread: false) { ids in
            sizes.append(ids.count)
            // The second chunk meets a missing zone: its parts are absent.
            if sizes.count == 2 { throw CKError(.zoneNotFound) }
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, .success(record(NoteAudioCloudRecord.part(from: $0)!))) })
        }
        precondition(sizes == [200, 200, 50])
        precondition(lookup.found == Set(parts[..<200] + parts[400...]) && lookup.unread.isEmpty)
        let none = try await NoteSyncCloudReads.lookUpAudioParts([], unansweredIsUnread: true) { _ in
            preconditionFailure("nothing to ask")
        }
        precondition(none == NoteAudioPartsLookup())
    }

    private static func testAPartReadsAsFoundMissingOrUnread() async throws {
        let parts = parts(5)
        let results: NoteSyncCloudReads.RecordResults = [
            NoteAudioCloudRecord.recordID(for: parts[0]): .success(record(parts[0])),
            NoteAudioCloudRecord.recordID(for: parts[1]): .failure(CKError(.unknownItem)),
            NoteAudioCloudRecord.recordID(for: parts[2]): .failure(CKError(.zoneNotFound)),
            NoteAudioCloudRecord.recordID(for: parts[3]): .failure(CKError(.permissionFailure)),
        ]
        let mac = try await NoteSyncCloudReads.lookUpAudioParts(parts, unansweredIsUnread: false) { _ in results }
        precondition(mac.found == [parts[0]] && mac.unread == [parts[3]])
        precondition(mac.missing(of: parts) == [parts[1], parts[2], parts[4]], "a part left out reads as absent")
        let iPhone = try await NoteSyncCloudReads.lookUpAudioParts(parts, unansweredIsUnread: true) { _ in results }
        precondition(iPhone.found == [parts[0]] && iPhone.unread == [parts[3], parts[4]], "or as unread")
    }

    private static func testALookupFailsOnAnErrorAboutICloud() async throws {
        let parts = parts(1)
        do {
            _ = try await NoteSyncCloudReads.lookUpAudioParts(parts, unansweredIsUnread: true) {
                [$0[0]: .failure(CKError(.requestRateLimited))]
            }
            preconditionFailure("one part's busy answer fails the lookup")
        } catch let error as CKError {
            precondition(error.code == .requestRateLimited)
        }
        do {
            _ = try await NoteSyncCloudReads.lookUpAudioParts(parts, unansweredIsUnread: true) { _ in throw CKError(.networkFailure) }
            preconditionFailure("so does the request's own error")
        } catch let error as CKError {
            precondition(error.code == .networkFailure)
        }
    }

    private static func testAllAudioPartsReadsEveryPage() async throws {
        let parts = parts(3)
        let note = NoteSyncCloudRecord.recordID(for: UUID())
        var tokens: [Int?] = []
        let before = Date()
        let all = try await NoteSyncCloudReads.allAudioParts { (since: Int?) in
            tokens.append(since)
            guard since != nil else {
                return .init(records: [
                    NoteAudioCloudRecord.recordID(for: parts[0]): .success(record(parts[0])),
                    note: .failure(CKError(.unknownItem)),
                ], token: 1, moreComing: true)
            }
            return .init(records: [
                NoteAudioCloudRecord.recordID(for: parts[1]): .failure(CKError(.permissionFailure)),
                NoteAudioCloudRecord.recordID(for: parts[2]): .success(record(parts[2])),
            ], token: 2, moreComing: false)
        }
        precondition(tokens == [nil, 1], "each page starts where the last one ended")
        precondition(all.count == 3 && Set(all.map(\.part)) == Set(parts), "a part whose record can't be read is still there")
        precondition(all.allSatisfy { $0.saved >= before }, "without a date it counts as just saved")
    }

    private static func testAllAudioPartsOfAMissingZone() async throws {
        let part = parts(1)[0]
        let all = try await NoteSyncCloudReads.allAudioParts { (since: Int?) in
            // Deleted between two pages.
            if since != nil { throw CKError(.userDeletedZone) }
            return .init(records: [NoteAudioCloudRecord.recordID(for: part): .success(record(part))], token: 1, moreComing: true)
        }
        precondition(all.isEmpty)
        do {
            _ = try await NoteSyncCloudReads.allAudioParts { (_: Int?) in throw CKError(.networkFailure) }
            preconditionFailure("offline says nothing of the parts")
        } catch let error as CKError {
            precondition(error.code == .networkFailure)
        }
    }

    // MARK: Notes

    private static func testNoteRecords() async throws {
        let ids = Set((0..<150).map { _ in UUID() })
        var asked: [[UUID]] = []
        var refused: UUID?, absent: UUID?
        let notes = try await NoteSyncCloudReads.noteRecords(ids) { recordIDs in
            let batch = recordIDs.compactMap(NoteSyncCloudRecord.noteID(from:))
            asked.append(batch)
            if asked.count == 2 { throw CKError(.zoneNotFound) }
            refused = batch[0]
            absent = batch[1]
            return Dictionary(uniqueKeysWithValues: recordIDs.enumerated().map { index, id in
                switch index {
                case 0: (id, .failure(CKError(.permissionFailure)))
                case 1: (id, .failure(CKError(.unknownItem)))
                default: (id, .success(CKRecord(recordType: NoteSyncCloudRecord.recordType, recordID: id)))
                }
            })
        }
        precondition(asked.map(\.count) == [100, 50] && Set(asked.joined()) == ids && notes.count == 150)
        for (id, result) in notes {
            switch result {
            case .success(let record?): precondition(record.recordID == NoteSyncCloudRecord.recordID(for: id) && asked[0].contains(id))
            case .success(nil): precondition(id == absent || asked[1].contains(id), "no record, or no zone")
            case .failure(let error): precondition(id == refused && (error as? CKError)?.code == .permissionFailure)
            }
        }
        do {
            _ = try await NoteSyncCloudReads.noteRecords([UUID()]) { _ in throw CKError(.networkFailure) }
            preconditionFailure("offline says nothing of the notes")
        } catch let error as CKError {
            precondition(error.code == .networkFailure)
        }
    }
}
