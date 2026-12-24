import Foundation
import QuillNoteSyncCore

@main
struct NoteSyncCoordinatorTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    /// What the coordinator reads as now; each `make` sets it back to t0.
    @MainActor static var clock = t0

    /// Moves the clock on, past a retry's wait (one minute by default).
    @MainActor
    static func passTime(_ seconds: TimeInterval = 60) {
        clock = clock.addingTimeInterval(seconds)
    }

    @MainActor
    static func main() async throws {
        try await testFirstUploadSkipsNotesAlreadyThere()
        try await testFirstUploadSkipsAMarkedNoteAlreadyThere()
        try await testFirstUploadSendsAHeldNoteEditedMeanwhile()
        try await testFirstUploadSendsAHeldNoteWhoseMarkerIsCleared()
        testLocalSaveEnqueuesOnlySettledNotes()
        testSettlingNoteIsEnqueued()
        testDeleteEnqueuesOnlyWhenSynced()
        try testFetchedRecordIsAppliedWithoutEcho()
        try testFetchedRecordNeedingUploadIsEnqueued()
        try testUndecodableRecordIsSkippedAndCounted()
        testRemoteDeletionPurgesAndReturnsAssets()
        try testServerChangedMergesAndResends()
        try testServerChangedWithSameContentIsNotResent()
        testQuotaAndNetworkPause()
        testInitialUploadEnqueuesEverySyncableNote()
        testAccountChangePausesWithoutDeleting()
        testZoneDeletedElsewherePausesWithoutPurging()
        testOutgoingSkipsGoneAndInProgressNotes()
        try testServerChangedForDeletedNoteDeletesInsteadOfReviving()
        testServerChangedWithUnreadableServerCopyIsNotOverwritten()
        testSavedNoteThatIsGoneIsDeletedFromICloud()
        try testStoppedCoordinatorIgnoresEverything()
        testUnsavedChangeTagIsNotCountedAsUploaded()
        testAccountChangeStaysPausedWhenClearingFails()
        try testUnavailableStoreAsksForFullRefetch()
        testFailedSavesAreRetriedAfterTheNextSync()
        testFailedDeleteIsRetriedAsADelete()
        testDeleteRetryWaitsWhileTheStoreCantBeRead()
        testAccountNeedingAttentionPausesUntilAChangeGoesThrough()
        testAudioAccountFailureOnlyPauses()
        testAccountNoticeClearsWhenNothingIsLeftToSend()
        testLateDeleteDoesNotRestartAStoppedSync()
        testUnreadableSaveStillCountsAsUploaded()
        testOfflineDoesNotReplaceTheAccountNotice()
        testFullStorageOutranksAccountAndOffline()
        await testUnreadableNoteIsNeverDeletedAfterASend()
        try await testUnreadableNoteKeepsItsParts()
        testLateFailuresDoNotRestartStoppedSync()
        try testNoteBackFromAnotherMacCancelsItsDelete()
        testSaveOfAMissingRecordStartsFresh()
        testLosingTheNetworkShowsOffline()
        try await testAudioIsNamedAfterItsFileAndQueuedInParts()
        try await testAudioIsQueuedOnceAndNeverWhenInICloud()
        try await testManifestIsWrittenAfterTheLastPart()
        try await testFirstUploadCountsAudio()
        try await testFailedNotesShowAheadOfTheFirstUpload()
        try await testFirstUploadKeepsCountingThroughANotice()
        testFailedNoteStaysShownWhileItsRetryRuns()
        try await testDeleteRemovesMarkedParts()
        try await testDeleteMidUploadLooksUpItsParts()
        try testAudioFailuresPauseAndRetry()
        try testOutgoingAudioDropsStaleParts()
        try await testResumeQueuesAudioLeftFromLastRun()
        try await testResumeFinishesAudioWithoutReadingItAgain()
        try await testManifestWaitsForEveryPartInICloud()
        try await testPartWaitingForRetryKeepsTheMarkerOff()
        try await testReplacedAudioDeletesTheEarlierParts()
        try await testCleanUpKeepsPartsTheNoteStillUses()
        try await testStaleMarkerIsClearedAtTurnOn()
        try await testLookupFailureIsRetriedAfterTheNextSync()
        try await testUnreadableAudioIsTriedAgain()
        try await testRemoteDeletionRemovesThisMacsParts()
        try await testRemoteDeletionUsesThisMacsMarker()
        try await testPurgeFindsPartsAnotherMacLeft()
        await testPartSavedAfterItsNoteIsGoneIsDeleted()
        try testFailingPartIsGivenUpAfterFourTries()
        try testFullICloudKeepsTryingWithLongerWaits()
        try await testTurnOnReadsWaitingPartsOnce()
        try testDeletedNoteNoLongerHoldsUpProgress()
        try testEmptyAudioDoesNotHoldUpProgress()
        try testAccountChangeKeepsAudioMarkers()
        try testZoneDeletedElsewhereForgetsAudioMarkers()
        try await testMarkerClearedElsewhereIsCheckedAgain()
        try await testMarkersWithoutLocalAudioAreCheckedAtTurnOn()
        try await testStoppedCoordinatorWritesNoMarker()
        try await testMarkedNotesGoUpOnlyAfterTheCheck()
        try await testHeldNoteEditedDuringItsCheckStillWaits()
        try await testHeldNoteDeletedDuringItsCheckIsNotSent()
        try await testEditRetriesAGivenUpPartAfterCheckingICloud()
        try testStatusStaysBusyWhileAudioIsRetried()
        try await testAudioChangedDuringCheckIsCheckedAgain()
        try await testEmptyLocalFileStillChecksTheMarker()
        try testGivenUpNotesAreNotLookedUpOnRemoteEdits()
        try await testTurnOnSendsEachNoteAsSoonAsItIsRead()
        try await testReplacedWithTheSameBytesKeepsTheParts()
        try await testFileChangedOnAnotherMacCleansUpThisMacsParts()
        try testReturnedNoteKeepsItsAudio()
        try await testMissingPartChecksTheMarker()
        try await testReturnedNoteDropsItsWaitingCleanUp()
        try await testUnbackedMarkerForAnotherFileUploadsTheFileHere()
        try await testLocalReplaceCleansUpPartsNoMarkerNamed()
        try await testLocalReplaceLeavesAnotherMacsUpload()
        try await testLocalReplaceLooksUpPartsWaitingToRetry()
        try await testNoteBackDuringItsCleanUpKeepsItsParts()
        testFailingNoteWaitsLongerEachTimeThenGivesUp()
        testEditTriesAGivenUpNoteAgain()
        try await testSyncNowTriesEverythingThatFailedAgain()
        testFailedDeletesAreNotShownAsFailingNotes()
        testWaitingForSpaceDoesNotUseUpTries()
        testFailedDeleteIsNeverGivenUp()
        testNoteDeletedElsewhereLeavesTheFailedList()
        try await testEditKeepsAWaitingPartsWait()
        try testFetchedCopyClearsAFailedSave()
        testNoteGivenUpThenWaitingForSpaceIsNotBoth()
        testRetriesWaitWhileThisMacDeletes()
        testSkippedSyncCountsUploadsPutBack()
        testUndoneDeletePutsBackOnlyDeletesStillWanted()
        try await testTurnOnReadsEveryNoteInOneGo()
        await testLeftoverScanRemovesOnlyPartsNothingUses()
        await testLeftoverScanLeavesNotesItCantRead()
        testStoppedSearchReportsBack()
        await testPausedSearchRemovesNothing()
        testFailedNoteChangesAreReported()
        testFailedNoteChangesAreSentAgainAfterARelaunch()
        testRetryOfANoteNotSettledIsDropped()
        testSyncNowKeepsFailedChanges()
        testSyncNowSendsChangesKeptFromTheLastRun()
        testNoteNotSettledIsNotShownAsFailing()
        testAudioPartDeleteThatWentThroughIsNotSentAgain()
        testConfirmationsEndKeptChanges()
        testDeletesWaitingInADroppedStateAreKept()
        testFailedWriteIsTriedAgain()
        await testLeftoverScanKeepsNotesWhoseMarkedPartsAreBeingDeleted()
        try testAudioInICloudIsReadFromThePayload()
        try await testConfirmedAudioHasEveryPartInICloud()
        try await testConfirmingAMissingPartStartsTheRepair()
        try await testConfirmingAMissingPartResendsTheFileHere()
        try await testConfirmingWithoutICloudConfirmsNothing()
        try await testAnUnreadPartLeavesOnlyItsNoteOut()
        try await testAnUnreadPartLeavesOnlyItsNoteUnsettled()
        await testAnUnreadPartKeepsOnlyItsNotesLeftovers()
        try await testAnUnreadPartDoesNotHoldItsNotesText()
        try await testAMissingPartBesideAnUnreadOneStillStartsTheRepair()
        try await testConfirmingLeavesOutNotesWithAudioInFlight()
        try await testConfirmingLeavesOutWhatChangedWhileWaiting()
        try await testConfirmingNeedsICloudsNoteToNameTheRecording()
        try await testConfirmingReadsICloudsNoteWithATimeLimit()
        try await testReceivingNeverCountsAsSending()
        await testADroppedPartIsCountedOut()
        await testAFailedChangeWaitingForItsNextTryIsCounted()
        await testAQueueKeptFromBeforeALaunchIsCounted()
        await testOneTurnCountsTheQueueOnce()
        try await testSendingCountsNotesWithTheirRecordings()
        try await testCheckingRecordingsIsNotSending()
        testLineShowsCountsThenTheLastSync()
        testAFailedFetchDoesNotReadAsRunning()
        print("NoteSyncCoordinatorTests passed")
    }

    final class FakeStore: NoteSyncLocalStore {
        var records: [UUID: NoteSyncRecord] = [:]
        var systemFields: [UUID: Data] = [:]
        var syncable: Set<UUID> = []
        var applyResult: NoteSyncApplyResult = .inserted
        var applyError: Error?
        var applied: [(NoteSyncRecord, Data?)] = []
        var removed: [UUID] = []
        var clearedSystemFields = false
        var isReadyForSync = true

        func syncRecord(id: UUID) -> NoteSyncRecord? { records[id] }
        /// The store couldn't be read.
        var readFails = false
        func noteExists(id: UUID) -> Bool? { readFails ? nil : records[id] != nil }
        func syncSystemFields(id: UUID) -> Data? { systemFields[id] }
        var systemFieldsSaveError: Error?
        func setSyncSystemFields(_ data: Data?, id: UUID) throws {
            if let systemFieldsSaveError { throw systemFieldsSaveError }
            systemFields[id] = data
        }
        func clearAllSyncSystemFields(forgettingAudio: Bool) throws {
            if let systemFieldsSaveError { throw systemFieldsSaveError }
            clearedSystemFields = true
            systemFields = [:]
            if forgettingAudio { manifests = [:] }
        }
        func syncableNoteIDs() -> [UUID] { records.keys.filter(syncable.contains).sorted { $0.uuidString < $1.uuidString } }
        func isSyncable(id: UUID) -> Bool { syncable.contains(id) && records[id] != nil }
        func applySynced(_ record: NoteSyncRecord, systemFields: Data?) throws -> NoteSyncApplyResult {
            if let applyError { throw applyError }
            applied.append((record, systemFields))
            onApply?(record)
            return applyResult
        }
        var manifests: [UUID: NoteAudioManifest] = [:]
        var manifestReads = 0
        func audioManifest(id: UUID) -> NoteAudioManifest? {
            manifestReads += 1
            return manifests[id]
        }
        func audioSnapshotsOfEveryNote() -> [NoteAudioSyncSnapshot]? { audioSyncSnapshots() }
        var snapshotReads = 0
        func audioSyncSnapshots() -> [NoteAudioSyncSnapshot] {
            snapshotReads += 1
            return syncableNoteIDs().map { id in
                var name: String?
                if case .string(let value)? = records[id]?.fields[NoteSyncField.audioFileName.rawValue] { name = value }
                return NoteAudioSyncSnapshot(id: id, audioFileName: name, manifest: manifests[id], uploadKey: uploadKeys[id])
            }
        }
        func setAudioManifest(_ manifest: NoteAudioManifest?, id: UUID) throws { manifests[id] = manifest }
        var uploadKeys: [UUID: String] = [:]
        func audioUploadKey(id: UUID) -> String? { uploadKeys[id] }
        func setAudioUploadKey(_ key: String?, id: UUID) throws { uploadKeys[id] = key }
        var clearedKeys: [UUID: String] = [:]
        func takeClearedAudioUploadKeys() -> [UUID: String] {
            defer { clearedKeys = [:] }
            return clearedKeys
        }
        /// What the real store does to the note when a record is applied.
        var onApply: ((NoteSyncRecord) -> Void)?
        func removeSynced(id: UUID) throws -> DeletedPipelineHistoryAssets? {
            removed.append(id)
            records[id] = nil
            return DeletedPipelineHistoryAssets(historyID: id, audioFileName: "synthetic.m4a", transcriptFileName: nil)
        }
    }

    final class FakeEngine: NoteSyncEngineClient {
        var saves: [UUID] = []
        var deletes: [UUID] = []
        /// Note saves still waiting, as CKSyncEngine keeps them.
        var pendingNotes: [UUID] = []
        func enqueueSaves(_ ids: [UUID]) { saves += ids; pendingNotes += ids }
        func cancelSaves(_ ids: [UUID]) { pendingNotes.removeAll(where: ids.contains) }
        /// How often the queue was read to count it.
        var queueCounts = 0
        func notesWaitingToGoUp() -> (text: Set<UUID>, audio: Set<UUID>) {
            queueCounts += 1
            return (Set(pendingNotes), Set(pendingAudio.map(\.noteID)))
        }
        func enqueueDeletes(_ ids: [UUID]) { deletes += ids }
        var cancelledDeletes: [UUID] = []
        func cancelDeletes(_ ids: [UUID]) { cancelledDeletes += ids }
        var audioSaves: [NoteAudioPartID] = []
        var audioDeletes: [NoteAudioPartID] = []
        var pendingAudio: [NoteAudioPartID] = []
        func enqueueAudioSaves(_ parts: [NoteAudioPartID]) { audioSaves += parts; pendingAudio += parts }
        func enqueueAudioDeletes(_ parts: [NoteAudioPartID]) { audioDeletes += parts }
        func pendingAudioDeletes() -> [NoteAudioPartID] { audioDeletes }
        func pendingNoteDeletes() -> [UUID] { deletes }
        var pendingAudioReads = 0
        var pendingCount = 0
        func pendingChangeCount() -> Int { pendingCount }
        func pendingAudioSaves() -> [NoteAudioPartID] {
            pendingAudioReads += 1
            return pendingAudio
        }
        func cancelAudioSaves(noteID: UUID) { pendingAudio.removeAll { $0.noteID == noteID } }
        var cancelledAudioDeletes: [UUID] = []
        func cancelAudioDeletes(noteID: UUID) {
            cancelledAudioDeletes.append(noteID)
            audioDeletes.removeAll { $0.noteID == noteID }
        }
        func cancelAudioDeletes(_ parts: [NoteAudioPartID]) {
            audioDeletes.removeAll(where: parts.contains)
        }
        /// Parts iCloud holds.
        var iCloud: Set<NoteAudioPartID> = []
        var lookupError: Error?
        var onLookup: (() -> Void)?
        var lookups = 0
        /// Runs while iCloud is being asked, before it answers.
        var whileLookingUp: (@MainActor () async -> Void)?
        /// Every part asked about, in order.
        var askedParts: [NoteAudioPartID] = []
        /// Parts whose own read fails (#846).
        var unreadParts: Set<NoteAudioPartID> = []
        func lookUpAudioParts(_ parts: [NoteAudioPartID]) async throws -> NoteAudioPartsLookup {
            lookups += 1
            askedParts += parts
            onLookup?()
            await whileLookingUp?()
            if let lookupError { throw lookupError }
            let unread = unreadParts.intersection(parts)
            return NoteAudioPartsLookup(found: iCloud.intersection(parts).subtracting(unread), unread: unread)
        }
        /// Runs while the notes' parts are being listed.
        var onListParts: (() -> Void)?
        func audioParts(ofNotes ids: Set<UUID>) async throws -> [NoteAudioPartID] {
            lookups += 1
            onListParts?()
            if let lookupError { throw lookupError }
            return iCloud.filter { ids.contains($0.noteID) }.sorted { $0.recordName < $1.recordName }
        }
        /// When each part was saved to iCloud; unlisted ones are old.
        var savedAt: [NoteAudioPartID: Date] = [:]
        /// Runs while the search lists every part.
        var onListAllParts: (() -> Void)?
        func allAudioParts() async throws -> [NoteAudioPartInICloud] {
            lookups += 1
            onListAllParts?()
            if let lookupError { throw lookupError }
            return iCloud.sorted { $0.recordName < $1.recordName }
                .map { NoteAudioPartInICloud(part: $0, saved: savedAt[$0] ?? .distantPast) }
        }
        /// What iCloud's copy of each note says of its audio; unlisted
        /// notes aren't in iCloud.
        var notesInCloud: [UUID: NoteAudioInICloud] = [:]
        /// Thrown by the note read alone.
        var notesInCloudError: Error?
        /// Whether each note read asked for a time limit.
        var noteReadTimeLimits: [Bool] = []
        func audioOfNotesInICloud(_ ids: Set<UUID>, timeLimited: Bool) async throws -> [UUID: NoteAudioInICloud] {
            noteReadTimeLimits.append(timeLimited)
            if let lookupError { throw lookupError }
            if let notesInCloudError { throw notesInCloudError }
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, notesInCloud[$0] ?? .noNote) })
        }
        /// What CKSyncEngine does when a part is saved.
        func finish(_ part: NoteAudioPartID) {
            pendingAudio.removeAll { $0 == part }
            iCloud.insert(part)
        }
        /// And when a note is.
        func finishNote(_ id: UUID) { pendingNotes.removeAll { $0 == id } }
    }

    /// Lets this turn of the main loop end, after which what goes up is counted.
    @MainActor
    static func endTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    /// The first upload runs, with this many notes not all up yet.
    @MainActor
    static func isUploading(_ coordinator: NoteSyncCoordinator, waiting: Int) -> Bool {
        coordinator.status == .uploading && coordinator.firstUploadWaiting.count == waiting
    }

    static func record(_ id: UUID = UUID(), title: String = "Synthetic") -> NoteSyncRecord {
        NoteSyncRecord(
            noteID: id,
            fields: [NoteSyncField.customTitle.rawValue: .string(title)],
            clock: NoteFieldClock.uniform(t0),
            deletedAt: nil
        )
    }

    @MainActor
    static func make() -> (NoteSyncCoordinator, FakeStore, FakeEngine) {
        let store = FakeStore()
        let engine = FakeEngine()
        clock = t0
        let coordinator = NoteSyncCoordinator(store: store, engine: engine, now: { clock })
        return (coordinator, store, engine)
    }

    @MainActor
    static func fetched(_ record: NoteSyncRecord, fields: Data = Data([7])) throws -> NoteSyncFetched {
        NoteSyncFetched(noteID: record.noteID, payload: try NoteSyncPayload.encode(record), systemFields: fields)
    }

    /// A sparse file of `bytes` bytes in a fresh directory; quick even at 120 MB.
    static func audioDirectory(files: [String: Int64]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("quill-sync-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, bytes) in files {
            let url = dir.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(bytes))
            try handle.close()
        }
        return dir
    }

    /// A made-up SHA-256 for a synthetic file, different per file name.
    static func sha(_ name: String) -> String {
        let hex = name.utf8.map { String(format: "%02x", $0) }.joined()
        return String((hex + String(repeating: "0", count: 64)).prefix(64))
    }

    /// Reads of audio files to hash them, and whether they fail.
    @MainActor static var hashReads = 0
    @MainActor static var hashFails = false
    @MainActor static var onHash: (() -> Void)?

    @MainActor
    static func makeWithAudio(_ files: [String: Int64]) throws -> (NoteSyncCoordinator, FakeStore, FakeEngine, URL) {
        let store = FakeStore()
        let engine = FakeEngine()
        let dir = try audioDirectory(files: files)
        hashReads = 0
        hashFails = false
        onHash = nil
        clock = t0
        let coordinator = NoteSyncCoordinator(
            store: store,
            engine: engine,
            now: { clock },
            localAudioURL: { name in
                let url = dir.appendingPathComponent(name)
                return FileManager.default.fileExists(atPath: url.path) ? url : nil
            },
            hashFile: { url in
                await MainActor.run {
                    hashReads += 1
                    onHash?()
                }
                if await MainActor.run(body: { hashFails }) { throw CocoaError(.fileReadUnknown) }
                return sha(url.lastPathComponent)
            }
        )
        return (coordinator, store, engine, dir)
    }

    static func record(_ id: UUID = UUID(), audio: String) -> NoteSyncRecord {
        var note = record(id)
        note.fields[NoteSyncField.audioFileName.rawValue] = .string(audio)
        return note
    }

    /// The parts of `file`'s audio for this note.
    static func parts(_ id: UUID, _ count: Int, _ file: String = "a.wav") -> [NoteAudioPartID] {
        NoteAudioPartID.parts(of: id, sha256: sha(file), count: count)
    }

    static func manifest(_ file: String = "a.wav", bytes: Int64 = 10, parts: Int = 1) -> NoteAudioManifest {
        NoteAudioManifest(sha256: sha(file), bytes: bytes, partSize: 50_000_000, parts: parts)
    }

    @MainActor
    static func noteWithAudio(_ store: FakeStore, _ file: String = "a.wav") -> UUID {
        let note = record(audio: file)
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        return note.noteID
    }

    @MainActor
    static func testAudioIsNamedAfterItsFileAndQueuedInParts() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 120_000_000])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        coordinator.handleLocalChanges([.saved(id)])
        precondition(engine.saves == [id], "text goes first")
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves == parts(id, 3))
        precondition(engine.audioSaves[0].recordName == "\(id.uuidString)-\(sha("a.wav").prefix(16))-0")
        precondition(store.uploadKeys[id] == sha("a.wav"), "the hash is kept, so it is read once")
    }

    @MainActor
    static func testAudioIsQueuedOnceAndNeverWhenInICloud() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10, "b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let queued = noteWithAudio(store), uploaded = noteWithAudio(store, "b.wav"), missing = noteWithAudio(store, "c.wav")
        store.manifests[uploaded] = manifest("b.wav")
        coordinator.handleLocalChanges([.saved(queued), .saved(uploaded), .saved(missing)])
        await coordinator.lastAudioCheck?.value
        coordinator.handleLocalChanges([.saved(queued)])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves == parts(queued, 1), "once, and only audio that is here and not in iCloud")
    }

    @MainActor
    static func testManifestIsWrittenAfterTheLastPart() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 60_000_000])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        coordinator.handleLocalChanges([.saved(id)])
        await coordinator.lastAudioCheck?.value
        engine.saves = []
        let both = parts(id, 2)
        engine.finish(both[0])
        await coordinator.handleAudioPartSaved(both[0])
        precondition(store.manifests[id] == nil, "a part is still waiting")
        engine.finish(both[1])
        await coordinator.handleAudioPartSaved(both[1])
        precondition(store.manifests[id] == manifest(bytes: 60_000_000, parts: 2))
        precondition(engine.saves == [id], "the note goes up again with its manifest")
        precondition(hashReads == 1, "the file is read once, before its parts go up")
    }

    @MainActor
    static func testFirstUploadCountsAudio() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let withAudio = noteWithAudio(store), textOnly = record()
        store.records[textOnly.noteID] = textOnly
        store.syncable.insert(textOnly.noteID)
        coordinator.startInitialUpload()
        precondition(isUploading(coordinator, waiting: 2))
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves == parts(withAudio, 1), "iCloud doesn't have it yet")
        coordinator.handleSaved(id: withAudio, systemFields: Data([1]))
        coordinator.handleSaved(id: textOnly.noteID, systemFields: Data([1]))
        precondition(isUploading(coordinator, waiting: 1), "the note with audio isn't done yet")
        engine.finish(parts(withAudio, 1)[0])
        await coordinator.handleAudioPartSaved(parts(withAudio, 1)[0])
        precondition(isUploading(coordinator, waiting: 0))
    }

    /// Turning sync on sends only what differs (#1033): a note read there
    /// unchanged leaves the queue; one that differs, and one the read never
    /// named, still go up.
    @MainActor
    static func testFirstUploadSkipsNotesAlreadyThere() async throws {
        let (coordinator, store, engine) = make()
        let same = record(), edited = record(), notThere = record()
        for note in [same, edited, notThere] {
            store.records[note.noteID] = note
            store.syncable.insert(note.noteID)
        }
        coordinator.startInitialUpload()
        precondition(Set(engine.pendingNotes).count == 3, "a read that fails leaves them all to go up")
        store.applyResult = .updated(needsUpload: false)
        _ = coordinator.handleFetched([try fetched(same)], deletions: [])
        store.applyResult = .updated(needsUpload: true)
        _ = coordinator.handleFetched([try fetched(edited)], deletions: [])
        precondition(Set(engine.pendingNotes) == [edited.noteID, notThere.noteID])
        precondition(isUploading(coordinator, waiting: 2), "\(coordinator.status)")
        // Changed here later: it goes up as any edit does.
        coordinator.handleLocalChanges([.saved(same.noteID)])
        precondition(engine.pendingNotes.contains(same.noteID))
    }

    /// A marked note already there: its marker is checked, nothing is sent,
    /// and the check ends the first upload, as no send will.
    @MainActor
    static func testFirstUploadSkipsAMarkedNoteAlreadyThere() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest(bytes: 10, parts: 1)
        engine.iCloud = Set(parts(id, 1))
        store.applyResult = .updated(needsUpload: false)
        let there = try fetched(store.records[id]!)
        engine.whileLookingUp = { _ = coordinator.handleFetched([there], deletions: []) }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(engine.saves.isEmpty && engine.audioSaves.isEmpty, "nothing differs")
        precondition(coordinator.status == .upToDate(t0), "\(coordinator.status)")
    }

    /// Edited while its marker was being checked: it is no longer the same.
    @MainActor
    static func testFirstUploadSendsAHeldNoteEditedMeanwhile() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest(bytes: 10, parts: 1)
        engine.iCloud = Set(parts(id, 1))
        store.applyResult = .updated(needsUpload: false)
        let there = try fetched(store.records[id]!)
        engine.whileLookingUp = {
            _ = coordinator.handleFetched([there], deletions: [])
            coordinator.handleLocalChanges([.saved(id)])
        }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(engine.saves == [id], "the edit goes up")
    }

    /// The note is there, but not the recording its marker names: the note
    /// goes up with its marker cleared, and the recording again.
    @MainActor
    static func testFirstUploadSendsAHeldNoteWhoseMarkerIsCleared() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest(bytes: 10, parts: 1)
        store.applyResult = .updated(needsUpload: false)
        let there = try fetched(store.records[id]!)
        engine.whileLookingUp = { _ = coordinator.handleFetched([there], deletions: []) }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil && engine.saves.contains(id), "its marker's change goes up")
        precondition(engine.audioSaves == parts(id, 1), "and the recording")
    }

    /// A new Mac with no notes only receives (#1032): the spinner alone
    /// while the engine can't say how many come, and never an upload.
    @MainActor
    static func testReceivingNeverCountsAsSending() async throws {
        let (coordinator, store, engine) = make()
        coordinator.startInitialUpload()
        await endTurn()
        precondition(coordinator.status == .starting && coordinator.sendingCount == 0)
        store.applyResult = .updated(needsUpload: false)
        let coming = (0..<3).map { _ in record() }
        coordinator.handleNotesComing(Set(coming.map(\.noteID)))
        _ = coordinator.handleFetched(try coming.map { try fetched($0) }, deletions: [])
        await endTurn()
        precondition(coordinator.sendingCount == 0 && engine.saves.isEmpty)
        precondition(coordinator.comingNotes.count == 3)
        coordinator.handleNotesComing([])
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.comingNotes.isEmpty && coordinator.status == .upToDate(t0))
    }

    /// Up counts notes: one whose text and recording both go up is one, and
    /// it stays counted, without a dip, until its marker is up too.
    @MainActor
    static func testSendingCountsNotesWithTheirRecordings() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let withAudio = noteWithAudio(store), textOnly = record()
        store.records[textOnly.noteID] = textOnly
        store.syncable.insert(textOnly.noteID)
        coordinator.handleLocalChanges([.saved(withAudio), .saved(textOnly.noteID)])
        await coordinator.lastAudioCheck?.value
        await endTurn()
        precondition(coordinator.sendingCount == 2)
        var counts: [Int] = []
        coordinator.onTrafficChange = { counts.append(coordinator.sendingCount) }
        for id in [textOnly.noteID, withAudio] {
            engine.finishNote(id)
            coordinator.handleSaved(id: id, systemFields: Data([1]))
        }
        coordinator.handleSendApplied()
        await endTurn()
        precondition(coordinator.sendingCount == 1, "its recording still goes up")
        // As the CloudKit engine reports a send: the batch first, and the
        // part's own check only later, after the batch was counted.
        let part = parts(withAudio, 1)[0]
        engine.finish(part)
        coordinator.handleAudioPartsWentUp([part])
        coordinator.handleChangesWentThrough()
        coordinator.handleSendApplied()
        await endTurn()
        precondition(coordinator.sendingCount == 1, "its check hasn't run yet")
        engine.whileLookingUp = { await endTurn() }
        await coordinator.handleAudioPartSaved(part)
        await endTurn()
        precondition(coordinator.sendingCount == 1, "its marker still goes up")
        engine.finishNote(withAudio)
        coordinator.handleSaved(id: withAudio, systemFields: Data([2]))
        coordinator.handleFetchFinished(pending: 0)
        await endTurn()
        precondition(counts == [1, 0], "\(counts)")
    }

    /// A stale part the Drive engine drops from its queue is told only as a
    /// change that went through: it leaves the count then.
    @MainActor
    static func testADroppedPartIsCountedOut() async {
        let (coordinator, _, engine) = make()
        engine.pendingAudio = parts(UUID(), 1)
        coordinator.handleSendApplied()
        await endTurn()
        precondition(coordinator.sendingCount == 1)
        engine.pendingAudio = []
        coordinator.handleChangesWentThrough()
        await endTurn()
        precondition(coordinator.sendingCount == 0)
    }

    /// A note, or a recording, that failed once stays in the count until its
    /// next try goes through (#1032): the row reads "↑1" beside Sync Now.
    @MainActor
    static func testAFailedChangeWaitingForItsNextTryIsCounted() async {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        coordinator.handleSendFailures([.other(noteID: note.noteID)])
        await endTurn()
        precondition(engine.saves.isEmpty && coordinator.sendingCount == 1)
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        await endTurn()
        precondition(engine.saves == [note.noteID] && coordinator.sendingCount == 1, "still one while it goes again")
        engine.finishNote(note.noteID)
        coordinator.handleSaved(id: note.noteID, systemFields: Data([1]))
        await endTurn()
        precondition(coordinator.sendingCount == 0)
        coordinator.handleSendFailures([.other(noteID: note.noteID)])
        store.records[note.noteID] = nil
        store.syncable = []
        coordinator.handleLocalChanges([.deleted(note.noteID, wasSynced: false)])
        await endTurn()
        precondition(coordinator.sendingCount == 0, "a note deleted for good leaves the count")
    }

    /// Saves the engine kept from before a relaunch count from the start,
    /// with no recording to check and nothing sent yet.
    @MainActor
    static func testAQueueKeptFromBeforeALaunchIsCounted() async {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        engine.enqueueSaves([note.noteID])
        precondition(coordinator.sendingCount == 0)
        coordinator.resumeAudioUploads()
        await endTurn()
        precondition(coordinator.sendingCount == 1)
    }

    /// However much changes in one turn of the main loop, the queue is read
    /// once to count it, after the last change.
    @MainActor
    static func testOneTurnCountsTheQueueOnce() async {
        let (coordinator, store, engine) = make()
        let notes = (0..<20).map { _ in record() }
        for note in notes {
            store.records[note.noteID] = note
            store.syncable.insert(note.noteID)
            coordinator.handleLocalChanges([.saved(note.noteID)])
        }
        coordinator.handleSendApplied()
        coordinator.handleFetchFinished(pending: 20)
        await endTurn()
        precondition(engine.queueCounts == 1 && coordinator.sendingCount == 20, "\(engine.queueCounts)")
        for note in notes {
            engine.finishNote(note.noteID)
            coordinator.handleSaved(id: note.noteID, systemFields: Data([1]))
        }
        precondition(engine.queueCounts == 1 && coordinator.sendingCount == 0, "saves count down without reading it")
        coordinator.handleSendApplied()
        await endTurn()
        precondition(engine.queueCounts == 2 && coordinator.sendingCount == 0)
    }

    /// Asking iCloud which recordings it holds is neither up nor down.
    @MainActor
    static func testCheckingRecordingsIsNotSending() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        engine.iCloud = Set(parts(id, 1))
        var whileChecking: [Int] = []
        engine.whileLookingUp = {
            await endTurn()
            whileChecking.append(coordinator.sendingCount)
        }
        coordinator.resumeAudioUploads()
        await coordinator.lastAudioCheck?.value
        precondition(whileChecking == [0], "\(whileChecking)")
        await endTurn()
        precondition(engine.audioSaves.isEmpty && coordinator.sendingCount == 1, "only its marker goes up")
    }

    /// The row's right side (#1032): counts, the spinner alone, or the time.
    @MainActor
    static func testLineShowsCountsThenTheLastSync() {
        func line(_ status: NoteSyncStatus, up: Int = 0, down: Int = 0, running: Bool = true, syncingNow: Bool = false) -> NoteSyncLine? {
            status.line(traffic: NoteSyncTraffic(up: up, down: down), isRunning: running, isSyncingNow: syncingNow)
        }
        precondition(line(.starting) == .syncing(.init(up: 0, down: 0)), "the spinner alone")
        precondition(line(.starting, down: 24) == .syncing(.init(up: 0, down: 24)))
        precondition(line(.uploading, up: 2, down: 5) == .syncing(.init(up: 2, down: 5)))
        precondition(line(.upToDate(t0)) == .upToDate(t0))
        precondition(line(.upToDate(t0), up: 1) == .syncing(.init(up: 1, down: 0)))
        precondition(line(.upToDate(t0), syncingNow: true) == .syncing(.init(up: 0, down: 0)))
        for reason: NoteSyncPauseReason in [.offline, .quotaExceeded(pending: 1), .accountNeedsAttention, .notesFailed(count: 1, willRetry: true)] {
            precondition(line(.paused(reason), up: 2, down: 5) == nil, "a warning shows first")
        }
        precondition(line(.off, up: 1) == nil)
        // Nothing runs between tries: Sync Now, with the last sync's time
        // once there was one, never a spinner that doesn't end.
        precondition(line(.starting, running: false) == .upToDate(nil))
        precondition(line(.upToDate(t0), running: false) == .upToDate(t0))
        // What waits to go up, and a recording that downloads with no pass
        // running, keep their counts.
        precondition(line(.uploading, up: 2, running: false) == .syncing(.init(up: 2, down: 0)))
        precondition(line(.upToDate(t0), up: 1, running: false) == .syncing(.init(up: 1, down: 0)))
        precondition(line(.upToDate(t0), up: 1, down: 1, running: false) == .syncing(.init(up: 1, down: 1)))
        precondition(line(.starting, running: false, syncingNow: true) == .syncing(.init(up: 0, down: 0)))
    }

    /// CloudKit's fetch that throws has ended, even when the engine never
    /// said so; a send of its own goes on.
    @MainActor
    static func testAFailedFetchDoesNotReadAsRunning() {
        var activity = NoteSyncPassActivity()
        precondition(!activity.isRunning)
        activity.askedFetchBegan()
        activity.fetching(true)
        precondition(activity.isRunning)
        activity.askedFetchEnded(nothingToSend: false)
        precondition(!activity.isRunning, "the failed fetch ended")
        activity.sending(true)
        activity.askedFetchBegan()
        activity.askedFetchEnded(nothingToSend: false)
        precondition(activity.isRunning, "a send still runs")
        activity.sending(false)
        precondition(!activity.isRunning)
        activity.askedSendBegan()
        activity.sending(true)
        precondition(activity.isRunning)
        activity.askedSendEnded()
        precondition(!activity.isRunning, "a send asked for ended with its call")
        activity.sending(true)
        activity.askedFetchBegan()
        activity.askedFetchEnded(nothingToSend: true)
        precondition(!activity.isRunning, "nothing is left to send")
        activity.fetching(true)
        precondition(activity.isRunning, "a fetch after a push")
        activity.fetching(false)
        precondition(!activity.isRunning)
    }

    /// During the first upload, a note whose audio keeps failing shows as
    /// "couldn't sync" ahead of the upload's progress, as on the iPhone
    /// (#815); the progress shows again, still counted, once it goes up.
    @MainActor
    static func testFailedNotesShowAheadOfTheFirstUpload() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let withAudio = noteWithAudio(store), textOnly = record()
        store.records[textOnly.noteID] = textOnly
        store.syncable.insert(textOnly.noteID)
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        let part = parts(withAudio, 1)[0]
        precondition(engine.audioSaves == [part])
        coordinator.handleSaved(id: withAudio, systemFields: Data([1]))
        for _ in 0..<4 {
            coordinator.handleAudioSendFailures([.failed(part)])
            passTime(3600)
            // The text-only note is still going up.
            coordinator.handleFetchFinished(pending: 1)
        }
        precondition(
            coordinator.status == .paused(.notesFailed(count: 1, willRetry: false)),
            "the failed note shows first: \(coordinator.status)"
        )
        coordinator.handleSaved(id: textOnly.noteID, systemFields: Data([1]))
        precondition(
            coordinator.status == .paused(.notesFailed(count: 1, willRetry: false)),
            "progress kept counting behind it: \(coordinator.status)"
        )
        engine.finish(part)
        await coordinator.handleAudioPartSaved(part)
        precondition(isUploading(coordinator, waiting: 0), "\(coordinator.status)")
    }

    /// An account notice, or going offline, during the first upload: the
    /// upload's line comes back once it clears, and keeps counting.
    @MainActor
    static func testFirstUploadKeepsCountingThroughANotice() async throws {
        let (coordinator, store, _, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = (0..<3).map { _ in record() }
        for note in notes {
            store.records[note.noteID] = note
            store.syncable.insert(note.noteID)
        }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        coordinator.handleSaved(id: notes[0].noteID, systemFields: Data([1]))
        precondition(isUploading(coordinator, waiting: 2))
        coordinator.handleAudioSendFailures([.accountNeedsAttention])
        precondition(coordinator.status == .paused(.accountNeedsAttention))
        coordinator.handleSaved(id: notes[1].noteID, systemFields: Data([1]))
        precondition(coordinator.status == .paused(.accountNeedsAttention), "the notice stays until a change goes through")
        coordinator.handleChangesWentThrough()
        precondition(isUploading(coordinator, waiting: 1), "\(coordinator.status)")
        coordinator.handleNetworkChange(isOnline: false)
        precondition(coordinator.status == .paused(.offline))
        coordinator.handleNetworkChange(isOnline: true)
        precondition(isUploading(coordinator, waiting: 1), "\(coordinator.status)")
        coordinator.handleSaved(id: notes[2].noteID, systemFields: Data([1]))
        precondition(isUploading(coordinator, waiting: 0), "still counted: \(coordinator.status)")
    }

    /// During the first upload, a note that keeps failing stays shown
    /// while its retry is in flight, rather than flipping back to the
    /// progress at every try; an edit, which starts its tries over, clears it.
    @MainActor
    static func testFailedNoteStaysShownWhileItsRetryRuns() {
        let (coordinator, store, engine) = make()
        let failing = record(), other = record()
        for note in [failing, other] {
            store.records[note.noteID] = note
            store.syncable.insert(note.noteID)
        }
        coordinator.startInitialUpload()
        for wait: TimeInterval in [60, 5 * 60] {
            coordinator.handleSendFailures([.other(noteID: failing.noteID)])
            coordinator.handleFetchFinished(pending: 1)
            passTime(wait)
        }
        precondition(coordinator.status == .paused(.notesFailed(count: 1, willRetry: true)), "\(coordinator.status)")
        let sent = engine.saves.count
        coordinator.handleFetchFinished(pending: 1)
        precondition(engine.saves.count == sent + 1, "its retry is sent")
        precondition(coordinator.status == .paused(.notesFailed(count: 1, willRetry: true)), "still shown while it's tried: \(coordinator.status)")
        coordinator.handleLocalChanges([.saved(failing.noteID)])
        precondition(isUploading(coordinator, waiting: 2), "an edit starts its tries over: \(coordinator.status)")
    }

    @MainActor
    static func testDeleteRemovesMarkedParts() async throws {
        let (coordinator, _, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let marker = manifest(bytes: 120_000_000, parts: 3)
        coordinator.handleLocalChanges([.deleted(id, wasSynced: true, audio: NoteAudioSyncState(manifest: marker, uploadKey: marker.sha256))])
        precondition(engine.audioDeletes == marker.partIDs(noteID: id))
        precondition(coordinator.lastAudioCheck == nil, "the marker names every part: nothing to look up")
    }

    /// Deleted mid-upload: waiting parts never go up, and the parts already
    /// sent are found and deleted.
    @MainActor
    static func testDeleteMidUploadLooksUpItsParts() async throws {
        let (coordinator, _, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let all = parts(id, 3)
        engine.iCloud = [all[0]]
        engine.pendingAudio = Array(all.suffix(2))
        coordinator.handleLocalChanges([.deleted(id, wasSynced: true, audio: NoteAudioSyncState(uploadKey: sha("a.wav")))])
        precondition(engine.pendingAudio.isEmpty, "waiting parts never go up")
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes == [all[0]])
    }

    @MainActor
    static func testAudioFailuresPauseAndRetry() throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        let part = parts(id, 1)[0]
        let gone = parts(UUID(), 1)[0]
        coordinator.handleAudioSendFailures([.quotaExceeded(part), .deleteFailed(gone)])
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 1)))
        passTime()
        coordinator.handleFetchFinished(pending: 1)
        precondition(engine.audioSaves == [part], "the part is tried again after a minute")
        precondition(engine.audioDeletes == [gone])
    }

    @MainActor
    static func testOutgoingAudioDropsStaleParts() throws {
        let (coordinator, store, _, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        let part = parts(id, 1)[0]
        precondition(coordinator.outgoingAudio(for: part) == nil, "a part with no upload key behind it")
        store.uploadKeys[id] = sha("a.wav")
        precondition(coordinator.outgoingAudio(for: part) == NoteSyncOutgoingAudio(
            part: part, fileURL: dir.appendingPathComponent("a.wav"), byteCount: 10
        ))
        precondition(coordinator.outgoingAudio(for: parts(id, 2)[1]) == nil, "past the end")
        precondition(coordinator.outgoingAudio(for: parts(id, 1, "old.wav")[0]) == nil, "named for another file")
        store.manifests[id] = manifest()
        precondition(coordinator.outgoingAudio(for: part) == nil, "already in iCloud")
    }

    @MainActor
    static func testResumeQueuesAudioLeftFromLastRun() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10, "b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let waiting = noteWithAudio(store), notStarted = noteWithAudio(store, "b.wav")
        engine.pendingAudio = parts(waiting, 1)
        coordinator.resumeAudioUploads()
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves == parts(notStarted, 1, "b.wav"), "parts still waiting are not queued twice")
    }

    /// Quit after the last part went up but before the marker was written:
    /// the marker is written without reading or sending the audio again.
    @MainActor
    static func testResumeFinishesAudioWithoutReadingItAgain() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        engine.iCloud = Set(parts(id, 1))
        coordinator.resumeAudioUploads()
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves.isEmpty && hashReads == 0)
        precondition(store.manifests[id] == manifest() && engine.saves == [id])
    }

    /// A part dropped before it was sent leaves the marker off, and goes up again.
    @MainActor
    static func testManifestWaitsForEveryPartInICloud() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 60_000_000])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        coordinator.handleLocalChanges([.saved(id)])
        await coordinator.lastAudioCheck?.value
        let both = parts(id, 2)
        engine.pendingAudio.removeAll { $0 == both[1] }
        engine.audioSaves = []
        engine.finish(both[0])
        await coordinator.handleAudioPartSaved(both[0])
        precondition(store.manifests[id] == nil, "a part iCloud doesn't have keeps the marker off")
        precondition(engine.audioSaves == [both[1]], "the missing part goes up again")
        engine.finish(both[1])
        await coordinator.handleAudioPartSaved(both[1])
        precondition(store.manifests[id]?.parts == 2)
    }

    @MainActor
    static func testPartWaitingForRetryKeepsTheMarkerOff() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 60_000_000])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        coordinator.handleLocalChanges([.saved(id)])
        await coordinator.lastAudioCheck?.value
        let both = parts(id, 2)
        engine.pendingAudio.removeAll { $0 == both[1] }
        coordinator.handleAudioSendFailures([.failed(both[1])])
        engine.audioSaves = []
        engine.finish(both[0])
        await coordinator.handleAudioPartSaved(both[0])
        precondition(store.manifests[id] == nil && engine.audioSaves.isEmpty, "the failed part waits for its retry")
    }

    /// The store reports the earlier audio before the note's save: its
    /// marked parts are deleted and the new file goes up under its own name.
    @MainActor
    static func testReplacedAudioDeletesTheEarlierParts() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store, "b.wav")
        let earlier = manifest("a.wav", bytes: 120_000_000, parts: 3)
        coordinator.handleLocalChanges([
            .audioReplaced(id, previous: NoteAudioSyncState(manifest: earlier, uploadKey: earlier.sha256)),
            .saved(id)
        ])
        precondition(engine.audioDeletes == earlier.partIDs(noteID: id), "queued at once, so a quit can't lose them")
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes == earlier.partIDs(noteID: id))
        precondition(engine.audioSaves == parts(id, 1, "b.wav"))
    }

    /// The new file has the same bytes as the earlier one: its parts are
    /// the same parts, so none is deleted.
    @MainActor
    static func testReplacedWithTheSameBytesKeepsTheParts() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store, "b.wav")
        let earlier = manifest("b.wav")
        engine.iCloud = Set(earlier.partIDs(noteID: id))
        coordinator.handleLocalChanges([
            .audioReplaced(id, previous: NoteAudioSyncState(manifest: earlier, uploadKey: earlier.sha256)),
            .saved(id)
        ])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes.isEmpty && store.manifests[id] == earlier)
    }

    /// Turning sync on with a large library: the first note's parts go up
    /// before the next file is read, and marked notes don't wait for it.
    @MainActor
    static func testTurnOnSendsEachNoteAsSoonAsItIsRead() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10, "b.wav": 10, "c.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = noteWithAudio(store, "a.wav")
        _ = noteWithAudio(store, "b.wav")
        let marked = noteWithAudio(store, "c.wav")
        store.manifests[marked] = manifest("c.wav")
        engine.iCloud = Set(parts(marked, 1, "c.wav"))
        var sentBeforeEachRead: [Int] = []
        var markedReleased = false
        onHash = {
            sentBeforeEachRead.append(engine.audioSaves.count)
            markedReleased = markedReleased || engine.saves.contains(marked)
        }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(sentBeforeEachRead == [0, 1], "each note goes up as soon as its file is read")
        precondition(markedReleased, "a marked note goes up without waiting for files to be read")
    }

    /// Another Mac gave the note a new audio file while this Mac was
    /// sending the old one: what this Mac sent is cleaned up.
    @MainActor
    static func testFileChangedOnAnotherMacCleansUpThisMacsParts() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 120_000_000])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        let sent = parts(id, 3)
        engine.iCloud = [sent[0]]
        store.applyResult = .updated(needsUpload: false)
        store.onApply = { record in
            store.records[id] = record
            store.clearedKeys[id] = store.uploadKeys[id]
            store.uploadKeys[id] = nil
        }
        // The other Mac's upload of its new file, still without a marker.
        let theirs = parts(id, 1, "elsewhere.wav")
        engine.iCloud.formUnion(theirs)
        _ = coordinator.handleFetched([try fetched(record(id, audio: "elsewhere.wav"))], deletions: [])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes == [sent[0]], "only what this Mac sent; the other Mac's upload stays")
    }

    /// A marker iCloud can't back, for a file of another size than this
    /// Mac's: the file here is read and sent under its own name.
    @MainActor
    static func testUnbackedMarkerForAnotherFileUploadsTheFileHere() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = NoteAudioManifest(sha256: sha("other.wav"), bytes: 99, partSize: 50_000_000, parts: 1)
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil && engine.audioSaves == parts(id, 1))
    }

    /// The audio here changed while this Mac's upload of the earlier file
    /// had stopped partway (no marker): those parts are found and go.
    @MainActor
    static func testLocalReplaceCleansUpPartsNoMarkerNamed() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store, "b.wav")
        let left = parts(id, 2, "a.wav")
        engine.iCloud = Set(left)
        coordinator.handleLocalChanges([.audioReplaced(id, previous: NoteAudioSyncState(uploadKey: sha("a.wav"))), .saved(id)])
        await coordinator.lastAudioCheck?.value
        engine.lookups = 0
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(Set(engine.audioDeletes) == Set(left))
        precondition(engine.audioSaves == parts(id, 1, "b.wav"))
    }

    /// The note is still here, so only what this Mac sent goes: another
    /// Mac's upload for the same note, still without a marker, stays.
    @MainActor
    static func testLocalReplaceLeavesAnotherMacsUpload() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store, "b.wav")
        let mine = parts(id, 1, "a.wav"), theirs = parts(id, 2, "elsewhere.wav")
        engine.iCloud = Set(mine + theirs)
        coordinator.handleLocalChanges([.audioReplaced(id, previous: NoteAudioSyncState(uploadKey: sha("a.wav"))), .saved(id)])
        await coordinator.lastAudioCheck?.value
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(Set(engine.audioDeletes) == Set(mine), "the other Mac's upload stays")

        let (quiet, quietStore, quietEngine, quietDir) = try makeWithAudio(["b.wav": 10])
        defer { try? FileManager.default.removeItem(at: quietDir) }
        let quietID = noteWithAudio(quietStore, "b.wav")
        quietEngine.iCloud = Set(parts(quietID, 2, "elsewhere.wav"))
        quiet.handleLocalChanges([.audioReplaced(quietID, previous: NoteAudioSyncState())])
        await quiet.lastAudioCheck?.value
        precondition(quietEngine.audioDeletes.isEmpty && quietEngine.lookups == 0, "nothing sent from here, nothing to look up")
    }

    /// A part of the earlier file failed and waits to be retried (its
    /// upload key already cleared): it was sent from here, so the file's
    /// parts are looked up and go.
    @MainActor
    static func testLocalReplaceLooksUpPartsWaitingToRetry() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store, "b.wav")
        let mine = parts(id, 2, "a.wav")
        engine.iCloud = [mine[0]]
        coordinator.handleAudioSendFailures([.failed(mine[1])])
        coordinator.handleLocalChanges([.audioReplaced(id, previous: NoteAudioSyncState())])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes == [mine[0]], "the part already saved goes")
    }

    /// Deleted here with no marker, so every part of the note is looked
    /// for; while the lookup runs, a fetch brings the note back with
    /// another Mac's upload. Nothing of it is deleted.
    @MainActor
    static func testNoteBackDuringItsCleanUpKeepsItsParts() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let note = record(audio: "b.wav")
        let theirs = parts(note.noteID, 2, "b.wav")
        engine.iCloud = Set(theirs)
        engine.onListParts = {
            engine.onListParts = nil
            store.records[note.noteID] = note
        }
        coordinator.handleLocalChanges([.deleted(note.noteID, wasSynced: true, audio: NoteAudioSyncState())])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes.isEmpty, "a note that came back keeps its parts")
    }

    /// A note deleted here while offline and edited on another Mac comes
    /// back with its marker: its audio deletes are cancelled too.
    @MainActor
    static func testReturnedNoteKeepsItsAudio() throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let note = record(audio: "b.wav")
        let marker = manifest("b.wav")
        coordinator.handleLocalChanges([.deleted(note.noteID, wasSynced: true, audio: NoteAudioSyncState(manifest: marker))])
        coordinator.handleAudioSendFailures([.deleteFailed(marker.partIDs(noteID: note.noteID)[0])])
        store.applyResult = .inserted
        _ = coordinator.handleFetched([try fetched(note)], deletions: [])
        precondition(engine.cancelledAudioDeletes == [note.noteID] && engine.audioDeletes.isEmpty)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.audioDeletes.isEmpty, "the failed delete isn't retried either")
    }

    /// A marked note whose parts are gone from iCloud: a delete this Mac
    /// or another sent before the note came back can't be recalled.
    @MainActor
    static func lostMarkedNote() throws -> (NoteSyncCoordinator, FakeStore, FakeEngine, URL, UUID) {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        let note = record(audio: "b.wav")
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        store.manifests[note.noteID] = manifest("b.wav")
        return (coordinator, store, engine, dir, note.noteID)
    }

    /// A download found a part missing: the marker is checked, and cleared
    /// so the Mac with the file sends it again.
    @MainActor
    static func testMissingPartChecksTheMarker() async throws {
        let (coordinator, store, engine, dir, id) = try lostMarkedNote()
        defer { try? FileManager.default.removeItem(at: dir) }
        coordinator.handleAudioMissing(noteID: id)
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil, "a marker iCloud can't back is cleared")
        precondition(engine.saves.contains(id), "the cleared marker goes up")
    }

    /// Deleted here while offline, with a clean-up still waiting; another
    /// Mac edited it and is uploading new audio. The note comes back, and
    /// the waiting clean-up must not delete that upload.
    @MainActor
    static func testReturnedNoteDropsItsWaitingCleanUp() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let note = record(audio: "b.wav")
        engine.lookupError = URLError(.notConnectedToInternet)
        coordinator.handleLocalChanges([.deleted(note.noteID, wasSynced: true, audio: NoteAudioSyncState())])
        await coordinator.lastAudioCheck?.value
        engine.lookupError = nil
        let theirs = parts(note.noteID, 1, "b.wav")
        engine.iCloud = Set(theirs)
        store.applyResult = .inserted
        store.onApply = { store.records[$0.noteID] = $0 }
        _ = coordinator.handleFetched([try fetched(note)], deletions: [])
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes.isEmpty, "the other Mac's upload stays")
    }

    /// An upload of an earlier file was cut short (no marker names its
    /// parts): they are found and deleted; the new file's parts stay.
    @MainActor
    static func testCleanUpKeepsPartsTheNoteStillUses() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store, "b.wav")
        store.uploadKeys[id] = sha("b.wav")
        let marked = noteWithAudio(store, "c.wav")
        store.manifests[marked] = manifest("c.wav")
        let old = parts(id, 2, "a.wav"), current = parts(id, 1, "b.wav")
        let markedOld = parts(marked, 1, "a.wav"), markedCurrent = parts(marked, 1, "c.wav")
        engine.iCloud = Set(old + current + markedOld + markedCurrent)
        func keys(_ files: String...) -> Set<String> { Set(files.map { NoteAudioPartID.key(sha256: sha($0)) }) }
        // Each note's target names its current key too: the upload key
        // keeps one, the marker the other.
        await coordinator.cleanUpAudio([id: keys("a.wav", "b.wav"), marked: keys("a.wav", "c.wav")])
        precondition(Set(engine.audioDeletes) == Set(old + markedOld))
    }

    /// A Mac that was off when iCloud lost the audio still holds the
    /// marker; turning sync on finds the parts missing and sends them.
    @MainActor
    static func testStaleMarkerIsClearedAtTurnOn() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest()
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil, "iCloud lost this audio")
        precondition(engine.audioSaves == parts(id, 1) && store.uploadKeys[id] == sha("a.wav"))
        precondition(engine.saves == [id], "the note goes up once, with its marker cleared")
        precondition(hashReads == 1, "the file here is read, not assumed to be the marked one")

        let (kept, keptStore, keptEngine, keptDir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: keptDir) }
        let keptID = noteWithAudio(keptStore)
        keptStore.manifests[keptID] = manifest()
        keptEngine.iCloud = Set(parts(keptID, 1))
        kept.startInitialUpload()
        await kept.lastAudioCheck?.value
        precondition(keptStore.manifests[keptID] != nil && keptEngine.audioSaves.isEmpty, "audio in iCloud stays marked")
    }

    @MainActor
    static func testLookupFailureIsRetriedAfterTheNextSync() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        engine.lookupError = URLError(.notConnectedToInternet)
        coordinator.resumeAudioUploads()
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves.isEmpty)
        engine.lookupError = nil
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves == parts(id, 1), "checked again after the next sync")
    }

    @MainActor
    static func testUnreadableAudioIsTriedAgain() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        hashFails = true
        coordinator.handleLocalChanges([.saved(id)])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves.isEmpty && store.uploadKeys[id] == nil)
        hashFails = false
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves == parts(id, 1))
    }

    /// Another Mac deleted the note for good while this Mac was sending its
    /// audio: nothing more goes up, and what went up is found and removed.
    @MainActor
    static func testRemoteDeletionRemovesThisMacsParts() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 120_000_000])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        coordinator.handleLocalChanges([.saved(id)])
        await coordinator.lastAudioCheck?.value
        let all = parts(id, 3)
        engine.finish(all[0])
        _ = coordinator.handleFetched([], deletions: [id])
        precondition(engine.pendingAudio.isEmpty, "nothing more goes up")
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes == [all[0]])
    }

    @MainActor
    static func testRemoteDeletionUsesThisMacsMarker() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store, "b.wav")
        store.manifests[id] = manifest("b.wav", bytes: 120_000_000, parts: 3)
        _ = coordinator.handleFetched([], deletions: [id])
        precondition(engine.audioDeletes == parts(id, 3, "b.wav"))
    }

    /// A note this Mac can't read might still be here: its parts stay.
    @MainActor
    static func testUnreadableNoteKeepsItsParts() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        engine.iCloud = Set(parts(id, 2, "x.wav"))
        store.readFails = true
        coordinator.handleLocalChanges([.deleted(id, wasSynced: true, audio: NoteAudioSyncState())])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioDeletes.isEmpty, "a note that can't be read isn't taken for gone")
        store.readFails = false
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(Set(engine.audioDeletes) == Set(parts(id, 2, "x.wav")), "looked at again once it reads as gone")
    }

    /// A failed delete is sent again only once the store says the note is
    /// gone; while it can't be read, the delete waits.
    @MainActor
    static func testDeleteRetryWaitsWhileTheStoreCantBeRead() {
        let (coordinator, store, engine) = make()
        let id = UUID()
        store.readFails = true
        coordinator.handleSendFailures([.deleteFailed(noteID: id)])
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.deletes.isEmpty, "a note that can't be read isn't deleted")
        store.readFails = false
        passTime(3600)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.deletes == [id], "the delete goes once the note reads as gone")
    }

    /// iCloud needs the account looked at (a password, new terms): sync
    /// says so, and sending again is left to the engine (or the failure's
    /// own retry). The notice stays until a change goes through, then gives
    /// way to the sync it interrupted.
    @MainActor
    static func testAccountNeedingAttentionPausesUntilAChangeGoesThrough() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        coordinator.handleSendFailures([.accountNeedsAttention])
        precondition(coordinator.status == .paused(.accountNeedsAttention))
        coordinator.handleFetchFinished(pending: 1)
        precondition(coordinator.status == .paused(.accountNeedsAttention), "a sync with changes still waiting doesn't clear it")
        precondition(engine.saves.isEmpty && engine.deletes.isEmpty, "nothing is queued again by the coordinator")
        coordinator.handleChangesWentThrough()
        precondition(coordinator.status == .starting, "a change that went through clears it")
        // A send with successes and an account failure: the successes come
        // first, so the failure's notice stays.
        coordinator.handleChangesWentThrough()
        coordinator.handleSendFailures([.accountNeedsAttention])
        precondition(coordinator.status == .paused(.accountNeedsAttention))
    }

    /// The change that failed on the account was dropped (its note was
    /// deleted): with nothing left to send, nothing waits on the account.
    @MainActor
    static func testAccountNoticeClearsWhenNothingIsLeftToSend() {
        let (coordinator, _, _) = make()
        coordinator.handleSendFailures([.accountNeedsAttention])
        coordinator.handleFetchFinished(pending: 0)
        if case .upToDate = coordinator.status {} else { preconditionFailure("\(coordinator.status)") }
    }

    /// A stopped sync isn't changed by a late delete confirmation.
    @MainActor
    static func testLateDeleteDoesNotRestartAStoppedSync() {
        let (coordinator, _, _) = make()
        coordinator.handleSendFailures([.accountNeedsAttention])
        coordinator.stop()
        coordinator.handleChangesWentThrough()
        precondition(coordinator.status == .paused(.accountNeedsAttention))
    }

    /// A save that went through counts toward the first upload even when
    /// its note can't be read at that moment.
    @MainActor
    static func testUnreadableSaveStillCountsAsUploaded() {
        let (coordinator, store, _) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        coordinator.startInitialUpload()
        precondition(isUploading(coordinator, waiting: 1))
        store.readFails = true
        coordinator.handleSaved(id: note.noteID, systemFields: Data([1]))
        precondition(isUploading(coordinator, waiting: 0))
    }

    /// An audio part that fails on the account says so; it isn't queued
    /// again by the coordinator.
    @MainActor
    static func testAudioAccountFailureOnlyPauses() {
        let (coordinator, _, engine) = make()
        coordinator.handleAudioSendFailures([.accountNeedsAttention])
        precondition(coordinator.status == .paused(.accountNeedsAttention))
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.audioSaves.isEmpty && engine.audioDeletes.isEmpty)
    }

    /// Being offline doesn't hide an account to look at: coming back online
    /// would clear the notice while the account still needs attention.
    @MainActor
    static func testOfflineDoesNotReplaceTheAccountNotice() {
        let (coordinator, _, _) = make()
        coordinator.handleSendFailures([.accountNeedsAttention])
        coordinator.handleSendFailures([.network(noteID: UUID())])
        coordinator.handleNetworkChange(isOnline: false)
        precondition(coordinator.status == .paused(.accountNeedsAttention))
    }

    /// A full iCloud outranks an account to look at, which outranks being
    /// offline, whichever comes first (#283, shared `NoteSyncProblem`).
    @MainActor
    static func testFullStorageOutranksAccountAndOffline() {
        let (coordinator, store, _) = make()
        let a = record()
        store.records[a.noteID] = a
        store.syncable = [a.noteID]
        coordinator.handleSendFailures([.accountNeedsAttention, .network(noteID: UUID()), .quotaExceeded(noteID: a.noteID)])
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 1)), "storage first when all fail at once")
        coordinator.handleSendFailures([.accountNeedsAttention])
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 1)), "an account notice doesn't replace full storage")
        coordinator.handleNetworkChange(isOnline: false)
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 1)), "offline doesn't replace full storage")

        let (other, _, _) = make()
        other.handleSendFailures([.network(noteID: UUID())])
        precondition(other.status == .paused(.offline))
        other.handleSendFailures([.accountNeedsAttention])
        precondition(other.status == .paused(.accountNeedsAttention), "an account notice replaces offline")
    }

    /// Notes that can't be read are left alone: a finished save, a
    /// conflict and a saved audio part never turn into deletes.
    @MainActor
    static func testUnreadableNoteIsNeverDeletedAfterASend() async {
        let (coordinator, store, engine) = make()
        let id = UUID()
        store.readFails = true
        coordinator.handleSaved(id: id, systemFields: Data([1]))
        coordinator.handleSendFailures([.serverChanged(noteID: id, serverPayload: nil, serverSystemFields: Data())])
        await coordinator.handleAudioPartSaved(parts(id, 1)[0])
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.deletes.isEmpty && engine.audioDeletes.isEmpty, "nothing is deleted for a note that can't be read")
        // The saved part's note is checked once it can be read.
        store.readFails = false
        store.records[id] = record(id)
        store.manifests[id] = manifest()
        engine.lookups = 0
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(engine.lookups > 0, "the note whose part went up is checked later")
    }

    /// A Mac erased mid-upload left parts and no marker; deleting the note
    /// for good here finds those parts and deletes them.
    @MainActor
    static func testPurgeFindsPartsAnotherMacLeft() async throws {
        let (coordinator, _, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID(), other = UUID()
        engine.iCloud = Set(parts(id, 3, "x.wav") + parts(other, 1, "x.wav"))
        coordinator.handleLocalChanges([.deleted(id, wasSynced: true, audio: NoteAudioSyncState())])
        await coordinator.lastAudioCheck?.value
        precondition(Set(engine.audioDeletes) == Set(parts(id, 3, "x.wav")), "only this note's parts")
        let quiet = UUID()
        engine.audioDeletes = []
        engine.lookups = 0
        coordinator.handleLocalChanges([.deleted(quiet, wasSynced: true)])
        precondition(engine.audioDeletes.isEmpty && engine.lookups == 0, "a note without audio has nothing to find")
    }

    @MainActor
    static func testPartSavedAfterItsNoteIsGoneIsDeleted() async {
        let (coordinator, _, engine) = make()
        let part = parts(UUID(), 1)[0]
        await coordinator.handleAudioPartSaved(part)
        precondition(engine.audioDeletes == [part], "a part in flight when its note was deleted is removed")
    }

    @MainActor
    static func testFailingPartIsGivenUpAfterFourTries() throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        let part = parts(id, 1)[0]
        for _ in 0..<4 {
            coordinator.handleAudioSendFailures([.failed(part)])
            passTime(3600)
            coordinator.handleFetchFinished(pending: 0)
        }
        precondition(engine.audioSaves == [part, part, part], "three retries, then it waits")
        precondition(coordinator.status == .paused(.notesFailed(count: 1, willRetry: false)))
    }

    /// With iCloud full, a 50 MB part isn't sent again after every sync,
    /// but it keeps being tried, at most every 30 minutes.
    @MainActor
    static func testFullICloudKeepsTryingWithLongerWaits() throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        let part = parts(id, 1)[0]
        for _ in 0..<6 {
            coordinator.handleAudioSendFailures([.quotaExceeded(part)])
            passTime(29 * 60)
            coordinator.handleFetchFinished(pending: 0)
        }
        // Waits of 1, 5, then 30 minutes: tried after the first two.
        precondition(engine.audioSaves == [part, part], "\(engine.audioSaves.count)")
        passTime(60)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.audioSaves.count == 3, "never given up")
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 1)), "still shown as out of space")
    }

    /// Notes whose part names are known are checked together, so waiting
    /// parts are read once for them, not once per note.
    @MainActor
    static func testTurnOnReadsWaitingPartsOnce() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        for _ in 0..<50 {
            let id = noteWithAudio(store)
            store.uploadKeys[id] = sha("a.wav")
        }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(engine.pendingAudioReads <= 2, "not once per note: \(engine.pendingAudioReads)")
    }

    @MainActor
    static func testDeletedNoteNoLongerHoldsUpProgress() throws {
        let (coordinator, store, _, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let withAudio = noteWithAudio(store)
        let textOnly = record()
        store.records[textOnly.noteID] = textOnly
        store.syncable.insert(textOnly.noteID)
        coordinator.startInitialUpload()
        coordinator.handleSaved(id: withAudio, systemFields: Data([1]))
        coordinator.handleSaved(id: textOnly.noteID, systemFields: Data([1]))
        store.records[withAudio] = nil
        coordinator.handleLocalChanges([.deleted(withAudio, wasSynced: true)])
        precondition(isUploading(coordinator, waiting: 0))
    }

    @MainActor
    static func testEmptyAudioDoesNotHoldUpProgress() throws {
        let (coordinator, store, _, dir) = try makeWithAudio(["a.wav": 0])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        coordinator.startInitialUpload()
        coordinator.handleSaved(id: id, systemFields: Data([1]))
        precondition(isUploading(coordinator, waiting: 0), "an empty file has nothing to send")
    }

    /// Signing back into the same account finds the audio still there, so
    /// markers stay; turning sync on checks them against iCloud.
    @MainActor
    static func testAccountChangeKeepsAudioMarkers() throws {
        let (coordinator, store, _, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest()
        coordinator.handleAccountChange(signedOut: true)
        precondition(store.clearedSystemFields && store.manifests[id] != nil)
    }

    @MainActor
    static func testZoneDeletedElsewhereForgetsAudioMarkers() throws {
        let (coordinator, store, _, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest()
        coordinator.handleZoneDeleted()
        precondition(store.manifests[id] == nil, "iCloud lost this audio")
    }

    /// Another Mac cleared the marker (it learned late that iCloud lost the
    /// audio): the Mac with the file checks iCloud and marks it again.
    @MainActor
    static func testMarkerClearedElsewhereIsCheckedAgain() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        engine.iCloud = Set(parts(id, 1))
        store.applyResult = .updated(needsUpload: false)
        _ = coordinator.handleFetched([try fetched(store.records[id]!)], deletions: [])
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] != nil && engine.audioSaves.isEmpty)
    }

    /// Audio another Mac recorded: kept marked when iCloud has it, cleared
    /// when it doesn't.
    @MainActor
    static func testMarkersWithoutLocalAudioAreCheckedAtTurnOn() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let backed = noteWithAudio(store, "b.wav"), lost = noteWithAudio(store, "c.wav")
        store.manifests[backed] = manifest("b.wav", bytes: 60_000_000, parts: 2)
        store.manifests[lost] = manifest("c.wav", bytes: 60_000_000, parts: 2)
        engine.iCloud = Set(parts(backed, 2, "b.wav") + [parts(lost, 1, "c.wav")[0]])
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[backed] != nil)
        precondition(store.manifests[lost] == nil && engine.audioSaves.isEmpty)
        precondition(engine.saves.filter { $0 == lost }.count == 1, "the cleared marker goes up")
        precondition(engine.saves.contains(backed))
    }

    /// A coordinator replaced by a restart must not write a marker whose
    /// note save goes to its stopped engine.
    @MainActor
    static func testStoppedCoordinatorWritesNoMarker() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        engine.iCloud = Set(parts(id, 1))
        engine.onLookup = { coordinator.stop() }
        coordinator.resumeAudioUploads()
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil && engine.saves.isEmpty)
    }

    /// After switching accounts, an old account's marker must not reach the
    /// new account's iCloud before the check clears it.
    @MainActor
    static func testMarkedNotesGoUpOnlyAfterTheCheck() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let marked = noteWithAudio(store)
        store.manifests[marked] = manifest()
        let plain = record()
        store.records[plain.noteID] = plain
        store.syncable.insert(plain.noteID)
        engine.lookupError = URLError(.notConnectedToInternet)
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(engine.saves == [plain.noteID], "the marked note waits for its check")
        engine.lookupError = nil
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(engine.saves == [plain.noteID, marked] && store.manifests[marked] == nil)
    }

    /// A held note (its marker not yet checked) edited during the check
    /// still waits, so an old account's marker can't slip out.
    @MainActor
    static func testHeldNoteEditedDuringItsCheckStillWaits() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest()
        var savesDuringCheck: [UUID] = []
        engine.onLookup = {
            engine.onLookup = nil
            coordinator.handleLocalChanges([.saved(id)])
            savesDuringCheck = engine.saves
        }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(savesDuringCheck.isEmpty, "the edit waits for the check")
        precondition(engine.saves == [id] && store.manifests[id] == nil)
    }

    @MainActor
    static func testHeldNoteDeletedDuringItsCheckIsNotSent() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest()
        engine.onLookup = {
            store.records[id] = nil
            coordinator.handleLocalChanges([.deleted(id, wasSynced: false, audio: NoteAudioSyncState(manifest: manifest()))])
        }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(!engine.saves.contains(id), "a deleted note isn't sent")
    }

    @MainActor
    static func testEditRetriesAGivenUpPartAfterCheckingICloud() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 60_000_000])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        let both = parts(id, 2)
        engine.iCloud = [both[0]]
        for _ in 0..<4 { coordinator.handleAudioSendFailures([.failed(both[1])]) }
        engine.audioSaves = []
        coordinator.handleLocalChanges([.saved(id)])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves == [both[1]], "the part in iCloud isn't sent again, and the given-up one is tried again")
    }

    @MainActor
    static func testStatusStaysBusyWhileAudioIsRetried() throws {
        let (coordinator, store, _, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        coordinator.handleAudioSendFailures([.failed(parts(id, 1)[0])])
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status != .upToDate(t0), "a part just queued again isn't up to date")
    }

    @MainActor
    static func testAudioChangedDuringCheckIsCheckedAgain() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10, "b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        engine.iCloud = Set(parts(id, 1))
        engine.onLookup = {
            engine.onLookup = nil
            // What the store does when the file changes.
            store.records[id] = record(id, audio: "b.wav")
            store.uploadKeys[id] = nil
        }
        coordinator.resumeAudioUploads()
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil, "the check saw the file change")
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves == parts(id, 1, "b.wav"), "the new file goes up")
    }

    @MainActor
    static func testEmptyLocalFileStillChecksTheMarker() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 0])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest()
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil && engine.saves == [id], "the marker is checked, then the note goes up")
    }

    @MainActor
    static func testGivenUpNotesAreNotLookedUpOnRemoteEdits() throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        for _ in 0..<4 { coordinator.handleAudioSendFailures([.failed(parts(id, 1)[0])]) }
        store.applyResult = .updated(needsUpload: false)
        _ = coordinator.handleFetched([try fetched(store.records[id]!)], deletions: [])
        precondition(coordinator.lastAudioCheck == nil && engine.lookups == 0)
    }

    /// CKSyncEngine doesn't try to send without a network, so no send fails;
    /// the network monitor reports it instead.
    @MainActor
    static func testLosingTheNetworkShowsOffline() {
        let (coordinator, _, _) = make()
        coordinator.handleFetchFinished(pending: 0)
        coordinator.handleNetworkChange(isOnline: false)
        precondition(coordinator.status == .paused(.offline))
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .paused(.offline), "nothing reads as up to date while offline")
        coordinator.handleNetworkChange(isOnline: true)
        precondition(coordinator.status == .starting, "back online, sync runs again")
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .upToDate(t0))

        coordinator.handleSendFailures([.quotaExceeded(noteID: UUID())])
        coordinator.handleNetworkChange(isOnline: true)
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 1)), "coming online doesn't hide a quota pause")

        let (stopped, _, _) = make()
        stopped.handleZoneDeleted()
        stopped.handleNetworkChange(isOnline: false)
        precondition(stopped.status == .paused(.deletedElsewhere), "a stop isn't replaced by offline")
    }

    @MainActor
    static func testLocalSaveEnqueuesOnlySettledNotes() {
        let (coordinator, store, engine) = make()
        let settled = record(), inProgress = record()
        store.records = [settled.noteID: settled, inProgress.noteID: inProgress]
        store.syncable = [settled.noteID]
        coordinator.handleLocalChanges([.saved(settled.noteID), .saved(inProgress.noteID)])
        precondition(engine.saves == [settled.noteID], "only settled notes are sent")
    }

    @MainActor
    static func testSettlingNoteIsEnqueued() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        coordinator.handleLocalChanges([.saved(note.noteID)])
        precondition(engine.saves.isEmpty)
        store.syncable.insert(note.noteID)
        coordinator.handleLocalChanges([.saved(note.noteID)])
        precondition(engine.saves == [note.noteID], "the update that settles a note sends it")
    }

    @MainActor
    static func testDeleteEnqueuesOnlyWhenSynced() {
        let (coordinator, _, engine) = make()
        let synced = UUID(), local = UUID()
        coordinator.handleLocalChanges([.deleted(synced, wasSynced: true), .deleted(local, wasSynced: false)])
        precondition(engine.deletes == [synced])
    }

    @MainActor
    static func testFetchedRecordIsAppliedWithoutEcho() throws {
        let (coordinator, store, engine) = make()
        let remote = record(title: "From another Mac")
        store.applyResult = .inserted
        let change = coordinator.handleFetched([try fetched(remote)], deletions: [])
        precondition(store.applied.count == 1 && store.applied[0].0 == remote && store.applied[0].1 == Data([7]))
        precondition(change.changed == [remote.noteID] && change.skipped == 0)
        precondition(engine.saves.isEmpty, "a fetched record is never sent back")
    }

    @MainActor
    static func testFetchedRecordNeedingUploadIsEnqueued() throws {
        let (coordinator, store, engine) = make()
        let remote = record()
        store.applyResult = .updated(needsUpload: true)
        _ = coordinator.handleFetched([try fetched(remote)], deletions: [])
        precondition(engine.saves == [remote.noteID], "this Mac's newer groups go back up")
    }

    @MainActor
    static func testUndecodableRecordIsSkippedAndCounted() throws {
        let (coordinator, store, _) = make()
        let good = record()
        let change = coordinator.handleFetched([
            NoteSyncFetched(noteID: UUID(), payload: Data("not json".utf8), systemFields: Data()),
            NoteSyncFetched(noteID: UUID(), payload: nil, systemFields: Data()),
            try fetched(good)
        ], deletions: [])
        precondition(change.skipped == 2 && change.changed == [good.noteID])
        precondition(store.applied.count == 1)

        store.applyError = PipelineHistorySyncError.incompleteRecord
        let incomplete = coordinator.handleFetched([try fetched(record())], deletions: [])
        precondition(incomplete.skipped == 1 && incomplete.changed.isEmpty)
    }

    @MainActor
    static func testRemoteDeletionPurgesAndReturnsAssets() {
        let (coordinator, store, engine) = make()
        let id = UUID()
        let change = coordinator.handleFetched([], deletions: [id])
        precondition(store.removed == [id])
        precondition(change.purged.map(\.historyID) == [id])
        precondition(engine.deletes.isEmpty && engine.saves.isEmpty)
    }

    @MainActor
    static func testServerChangedMergesAndResends() throws {
        let (coordinator, store, engine) = make()
        let server = record(title: "Server")
        store.applyResult = .updated(needsUpload: true)
        store.records[server.noteID] = record(server.noteID, title: "Local")
        coordinator.handleSendFailures([
            .serverChanged(noteID: server.noteID, serverPayload: try NoteSyncPayload.encode(server), serverSystemFields: Data([3]))
        ])
        precondition(store.applied.count == 1 && store.applied[0].0 == server && store.applied[0].1 == Data([3]))
        precondition(engine.saves == [server.noteID], "the merged note is sent again with the server's tag")
    }

    @MainActor
    static func testServerChangedWithSameContentIsNotResent() throws {
        let (coordinator, store, engine) = make()
        let server = record()
        store.applyResult = .updated(needsUpload: false)
        store.records[server.noteID] = record(server.noteID, title: "Local")
        coordinator.handleSendFailures([
            .serverChanged(noteID: server.noteID, serverPayload: try NoteSyncPayload.encode(server), serverSystemFields: Data([3]))
        ])
        precondition(engine.saves.isEmpty)
    }

    @MainActor
    static func testQuotaAndNetworkPause() {
        let (coordinator, store, engine) = make()
        coordinator.handleSendFailures([.network(noteID: UUID())])
        precondition(coordinator.status == .paused(.offline))
        let a = record(), b = record()
        store.records[a.noteID] = a
        store.records[b.noteID] = b
        store.syncable = [a.noteID, b.noteID]
        coordinator.handleSendFailures([.quotaExceeded(noteID: a.noteID), .quotaExceeded(noteID: b.noteID)])
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 2)))
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 2)), "notes still waiting for space aren't up to date")
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(Set(engine.saves) == [a.noteID, b.noteID], "tried again after a minute")
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 2)))
        coordinator.handleSaved(id: a.noteID, systemFields: Data([1]))
        coordinator.handleSaved(id: b.noteID, systemFields: Data([1]))
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .upToDate(clock), "once the retried notes went up, the pause clears")
    }

    @MainActor
    static func testInitialUploadEnqueuesEverySyncableNote() {
        let (coordinator, store, engine) = make()
        let a = record(), b = record(), c = record()
        store.records = [a.noteID: a, b.noteID: b, c.noteID: c]
        store.syncable = [a.noteID, b.noteID]
        var statuses: [NoteSyncStatus] = []
        coordinator.onStatusChange = { statuses.append($0) }
        coordinator.startInitialUpload()
        precondition(Set(engine.saves) == [a.noteID, b.noteID])
        precondition(isUploading(coordinator, waiting: 2))
        coordinator.handleSaved(id: a.noteID, systemFields: Data([1]))
        precondition(isUploading(coordinator, waiting: 1))
        precondition(store.systemFields[a.noteID] == Data([1]))
        coordinator.handleSaved(id: b.noteID, systemFields: Data([2]))
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .upToDate(t0))
        precondition(statuses.last == .upToDate(t0))
    }

    @MainActor
    static func testAccountChangePausesWithoutDeleting() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        coordinator.handleAccountChange(signedOut: false)
        precondition(coordinator.status == .paused(.accountChanged))
        precondition(store.clearedSystemFields && store.removed.isEmpty)
        coordinator.handleLocalChanges([.saved(note.noteID)])
        precondition(engine.saves.isEmpty, "nothing is sent after the account changed")
        let (signedOut, _, _) = make()
        signedOut.handleAccountChange(signedOut: true)
        precondition(signedOut.status == .paused(.signedOut))
    }

    @MainActor
    static func testZoneDeletedElsewherePausesWithoutPurging() {
        let (coordinator, store, engine) = make()
        coordinator.handleZoneDeleted()
        precondition(coordinator.status == .paused(.deletedElsewhere))
        precondition(store.clearedSystemFields && store.removed.isEmpty && engine.deletes.isEmpty)
    }

    @MainActor
    static func testOutgoingSkipsGoneAndInProgressNotes() {
        let (coordinator, store, _) = make()
        let settled = record(), inProgress = record()
        store.records = [settled.noteID: settled, inProgress.noteID: inProgress]
        store.syncable = [settled.noteID]
        store.systemFields[settled.noteID] = Data([4])
        precondition(coordinator.outgoing(for: settled.noteID) == NoteSyncOutgoing(record: settled, systemFields: Data([4])))
        precondition(coordinator.outgoing(for: inProgress.noteID) == nil)
        precondition(coordinator.outgoing(for: UUID()) == nil)
    }

    @MainActor
    static func testServerChangedForDeletedNoteDeletesInsteadOfReviving() throws {
        let (coordinator, store, engine) = make()
        let server = record()
        coordinator.handleSendFailures([
            .serverChanged(noteID: server.noteID, serverPayload: try NoteSyncPayload.encode(server), serverSystemFields: Data([3]))
        ])
        precondition(store.applied.isEmpty, "a note deleted here is not brought back")
        precondition(engine.saves.isEmpty && engine.deletes == [server.noteID])
    }

    @MainActor
    static func testServerChangedWithUnreadableServerCopyIsNotOverwritten() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        store.systemFields[note.noteID] = Data([1])
        coordinator.handleSendFailures([
            .serverChanged(noteID: note.noteID, serverPayload: nil, serverSystemFields: Data([3])),
            .serverChanged(noteID: note.noteID, serverPayload: Data("not json".utf8), serverSystemFields: Data([3]))
        ])
        store.applyError = PipelineHistorySyncError.unreadableRecord
        coordinator.handleSendFailures([
            .serverChanged(noteID: note.noteID, serverPayload: try! NoteSyncPayload.encode(note), serverSystemFields: Data([3]))
        ])
        precondition(engine.saves.isEmpty, "an unmerged local copy never overwrites the server")
        precondition(store.systemFields[note.noteID] == Data([1]), "the old change tag is kept, so the next send conflicts again")
    }

    @MainActor
    static func testSavedNoteThatIsGoneIsDeletedFromICloud() {
        let (coordinator, store, engine) = make()
        let id = UUID()
        coordinator.handleSaved(id: id, systemFields: Data([1]))
        precondition(engine.deletes == [id], "a note deleted while its upload was in flight is deleted from iCloud")
        precondition(store.systemFields[id] == nil)
    }

    @MainActor
    static func testStoppedCoordinatorIgnoresEverything() throws {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        coordinator.handleZoneDeleted()
        let change = coordinator.handleFetched([try fetched(record())], deletions: [UUID()])
        precondition(change == NoteSyncRemoteChange() && store.applied.isEmpty && store.removed.isEmpty)
        precondition(coordinator.outgoing(for: note.noteID) == nil, "queued saves are dropped")
        coordinator.handleSaved(id: note.noteID, systemFields: Data([5]))
        precondition(store.systemFields[note.noteID] == nil && engine.deletes.isEmpty)
    }

    @MainActor
    static func testUnsavedChangeTagIsNotCountedAsUploaded() {
        let (coordinator, store, _) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        coordinator.startInitialUpload()
        store.systemFieldsSaveError = PipelineHistoryStoreError.storeUnavailable
        coordinator.handleSaved(id: note.noteID, systemFields: Data([1]))
        precondition(isUploading(coordinator, waiting: 1), "a save this Mac couldn't record isn't counted as done")
    }

    @MainActor
    static func testAccountChangeStaysPausedWhenClearingFails() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        store.systemFieldsSaveError = PipelineHistoryStoreError.storeUnavailable
        coordinator.handleAccountChange(signedOut: false)
        precondition(coordinator.status == .paused(.accountChanged))
        coordinator.handleLocalChanges([.saved(note.noteID)])
        precondition(engine.saves.isEmpty, "sync stays stopped even if clearing failed")
    }

    @MainActor
    static func testUnavailableStoreAsksForFullRefetch() throws {
        let (coordinator, store, _) = make()
        var refetches = 0
        coordinator.onNeedsFullRefetch = { refetches += 1 }
        store.applyError = PipelineHistoryStoreError.storeUnavailable
        _ = coordinator.handleFetched([try fetched(record())], deletions: [])
        precondition(refetches == 1, "a record the store couldn't take is fetched again from the start")
        store.applyError = nil
        store.isReadyForSync = false
        let change = coordinator.handleFetched([try fetched(record())], deletions: [UUID()])
        precondition(refetches == 2 && store.applied.isEmpty && store.removed.isEmpty && change == NoteSyncRemoteChange())
    }

    @MainActor
    static func testFailedSavesAreRetriedAfterTheNextSync() {
        let (coordinator, store, engine) = make()
        let fullNote = record(), otherNote = record()
        let full = fullNote.noteID, other = otherNote.noteID
        store.records[full] = fullNote
        store.records[other] = otherNote
        store.syncable = [full, other]
        coordinator.handleSendFailures([.quotaExceeded(noteID: full), .other(noteID: other)])
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves.isEmpty, "a sync right after the failure doesn't send them again")
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(Set(engine.saves) == [full, other], "notes that couldn't upload are tried again after a minute")
        passTime(3600)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves.count == 2, "each failure is retried once per failure")
    }

    /// A note deleted here whose iCloud delete failed is deleted again,
    /// never re-sent as a save that is dropped and leaves it in iCloud.
    @MainActor
    static func testFailedDeleteIsRetriedAsADelete() {
        let (coordinator, store, engine) = make()
        let gone = UUID()
        coordinator.handleSendFailures([.deleteFailed(noteID: gone)])
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.deletes == [gone] && engine.saves.isEmpty)
        passTime(3600)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.deletes == [gone], "retried once per failure")

        // A note back on this Mac (another Mac's edit arrived) isn't deleted.
        let back = record()
        coordinator.handleSendFailures([.deleteFailed(noteID: back.noteID)])
        store.records[back.noteID] = back
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(!engine.deletes.contains(back.noteID))
    }

    /// A send that fails after sync stopped (for an account change) must
    /// not replace the stop with a quota or offline pause and resume.
    @MainActor
    static func testLateFailuresDoNotRestartStoppedSync() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        coordinator.handleAccountChange(signedOut: false)
        coordinator.handleSendFailures([.quotaExceeded(noteID: note.noteID), .network(noteID: note.noteID), .deleteFailed(noteID: UUID())])
        precondition(coordinator.status == .paused(.accountChanged))
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves.isEmpty && engine.deletes.isEmpty, "nothing reaches the new account")
    }

    /// A note deleted here while offline, then edited on another Mac, comes
    /// back with that edit; the delete still waiting to go up is cancelled
    /// so it can't remove the note from iCloud.
    @MainActor
    static func testNoteBackFromAnotherMacCancelsItsDelete() throws {
        let (coordinator, store, engine) = make()
        let note = record()
        coordinator.handleSendFailures([.deleteFailed(noteID: note.noteID)])
        _ = coordinator.handleFetched([try fetched(note)], deletions: [])
        precondition(engine.cancelledDeletes == [note.noteID])
        store.records[note.noteID] = nil
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.deletes.isEmpty, "the retry is cancelled too")
    }

    /// Saving with a change tag for a record iCloud no longer has keeps
    /// failing; the tag is dropped so the next try saves it fresh.
    @MainActor
    static func testSaveOfAMissingRecordStartsFresh() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        store.systemFields[note.noteID] = Data([7])
        coordinator.handleSendFailures([.unknownItemOnSave(noteID: note.noteID)])
        precondition(store.systemFields[note.noteID] == nil)
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves == [note.noteID])
    }

    /// A note iCloud keeps rejecting is tried again after 1, 5 and 30
    /// minutes, never in between, then given up; Settings says so all along.
    @MainActor
    static func testFailingNoteWaitsLongerEachTimeThenGivesUp() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        for (tries, wait) in [(1, 60.0), (2, 5 * 60), (3, 30 * 60)] {
            coordinator.handleSendFailures([.other(noteID: note.noteID)])
            coordinator.handleFetchFinished(pending: 0)
            if tries == 1 {
                precondition(coordinator.status == .starting, "one failure isn't shown: the next try usually works")
            } else {
                precondition(coordinator.status == .paused(.notesFailed(count: 1, willRetry: true)), "\(coordinator.status)")
            }
            let sent = engine.saves.count
            passTime(wait - 1)
            coordinator.handleFetchFinished(pending: 0)
            precondition(engine.saves.count == sent, "not before its wait is over")
            passTime(1)
            coordinator.handleFetchFinished(pending: 0)
            precondition(engine.saves.count == sent + 1, "tried again once the wait is over")
        }
        coordinator.handleSendFailures([.other(noteID: note.noteID)])
        passTime(24 * 3600)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves.count == 3, "given up after the fourth failure")
        precondition(coordinator.status == .paused(.notesFailed(count: 1, willRetry: false)))
    }

    @MainActor
    static func testEditTriesAGivenUpNoteAgain() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable = [note.noteID]
        for _ in 0..<4 { coordinator.handleSendFailures([.other(noteID: note.noteID)]) }
        coordinator.handleLocalChanges([.saved(note.noteID)])
        precondition(engine.saves == [note.noteID], "the edit goes up")
        coordinator.handleSendFailures([.other(noteID: note.noteID)])
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves == [note.noteID, note.noteID], "and its tries start over")
    }

    /// Sync Now tries every failed change again, given up or still waiting,
    /// with its tries started over.
    @MainActor
    static func testSyncNowTriesEverythingThatFailedAgain() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        let part = parts(id, 1)[0]
        let gone = UUID()
        for _ in 0..<4 { coordinator.handleSendFailures([.other(noteID: id)]) }
        coordinator.handleAudioSendFailures([.failed(part)])
        coordinator.handleSendFailures([.deleteFailed(noteID: gone)])
        coordinator.retryFailedNow()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves == [id] && engine.audioSaves == [part] && engine.deletes == [gone])
        coordinator.handleSendFailures([.other(noteID: id)])
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves == [id, id], "tries started over: the next wait is a minute")
    }

    /// A failed delete waits like any other change, but isn't shown as a
    /// note that couldn't sync: the note is already gone here.
    @MainActor
    static func testFailedDeletesAreNotShownAsFailingNotes() {
        let (coordinator, _, _) = make()
        coordinator.handleSendFailures([.deleteFailed(noteID: UUID())])
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .upToDate(clock), "\(coordinator.status)")
    }

    /// Tries spent waiting for iCloud space don't count: once space is
    /// free, a note that fails for another reason gets its full tries.
    @MainActor
    static func testWaitingForSpaceDoesNotUseUpTries() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        for _ in 0..<4 { coordinator.handleSendFailures([.quotaExceeded(noteID: note.noteID)]) }
        coordinator.handleSendFailures([.other(noteID: note.noteID)])
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves == [note.noteID], "tried again after a minute, not given up")
    }

    /// A delete that keeps failing is never given up, or the note would
    /// stay in iCloud and on other Macs; it waits at most 30 minutes.
    @MainActor
    static func testFailedDeleteIsNeverGivenUp() {
        let (coordinator, _, engine) = make()
        let gone = UUID()
        for tries in 1...6 {
            coordinator.handleSendFailures([.deleteFailed(noteID: gone)])
            passTime(30 * 60)
            coordinator.handleFetchFinished(pending: 0)
            precondition(engine.deletes.count == tries, "\(engine.deletes.count) after \(tries)")
        }
        coordinator.handleSendFailures([.deleteFailed(noteID: gone)])
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .upToDate(clock), "a waiting delete isn't shown as a note that couldn't sync")
    }

    /// A note given up here and then deleted on another Mac no longer
    /// counts as a note that couldn't sync.
    @MainActor
    static func testNoteDeletedElsewhereLeavesTheFailedList() {
        let (coordinator, store, _) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        for _ in 0..<4 { coordinator.handleSendFailures([.other(noteID: note.noteID)]) }
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .paused(.notesFailed(count: 1, willRetry: false)))
        _ = coordinator.handleFetched([], deletions: [note.noteID])
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .upToDate(clock), "\(coordinator.status)")
    }

    /// Editing a note doesn't send a part still waiting for its retry right
    /// away: with iCloud full, every edit would send 50 MB again.
    @MainActor
    static func testEditKeepsAWaitingPartsWait() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.uploadKeys[id] = sha("a.wav")
        let part = parts(id, 1)[0]
        coordinator.handleAudioSendFailures([.quotaExceeded(part)])
        coordinator.handleLocalChanges([.saved(id)])
        await coordinator.lastAudioCheck?.value
        precondition(engine.audioSaves.isEmpty, "the part keeps its wait")
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.audioSaves == [part])
    }

    /// A note given up here that another Mac's copy brought up to date is
    /// no longer shown as one that couldn't sync.
    @MainActor
    static func testFetchedCopyClearsAFailedSave() throws {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        for _ in 0..<4 { coordinator.handleSendFailures([.other(noteID: note.noteID)]) }
        store.applyResult = .updated(needsUpload: false)
        _ = coordinator.handleFetched([try fetched(note)], deletions: [])
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .upToDate(clock), "\(coordinator.status)")
        passTime(3600)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves.isEmpty, "nothing is sent again for it")
    }

    /// A given-up note sent again some other way (a merge) that then waits
    /// for space only waits for space.
    @MainActor
    static func testNoteGivenUpThenWaitingForSpaceIsNotBoth() {
        let (coordinator, store, _) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        for _ in 0..<4 { coordinator.handleSendFailures([.other(noteID: note.noteID)]) }
        coordinator.handleSendFailures([.quotaExceeded(noteID: note.noteID)])
        coordinator.handleFetchFinished(pending: 0)
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .paused(.quotaExceeded(pending: 1)), "\(coordinator.status)")
        var retries = NoteSyncRetries<UUID>()
        for _ in 0..<4 { retries.failed(note.noteID, at: t0) }
        retries.failed(note.noteID, at: t0, keepTrying: true)
        precondition(retries.givenUp.isEmpty && retries.failing.isEmpty, "waiting for space, not given up")
    }

    /// While this Mac deletes its iCloud data, failed changes wait: sending
    /// them would go into the zone being deleted.
    @MainActor
    static func testRetriesWaitWhileThisMacDeletes() {
        let (coordinator, store, engine) = make()
        let note = record(), id = note.noteID
        store.records[id] = note
        store.syncable.insert(id)
        coordinator.handleSendFailures([.other(noteID: id)])
        coordinator.isHoldingRetries = true
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves.isEmpty, "held during the delete")
        engine.pendingCount = 2  // the uploads the undone delete put back
        coordinator.stopHoldingRetries()
        precondition(engine.saves == [id], "the skipped sync runs once the delete is undone")
        if case .upToDate = coordinator.status { preconditionFailure("uploads put back are still waiting") }
    }

    /// The undone delete put its uploads back: the replayed sync counts
    /// them, so sync doesn't read as up to date.
    @MainActor
    static func testSkippedSyncCountsUploadsPutBack() {
        let (coordinator, _, engine) = make()
        coordinator.isHoldingRetries = true
        coordinator.handleFetchFinished(pending: 0)
        engine.pendingCount = 2
        coordinator.stopHoldingRetries()
        if case .upToDate = coordinator.status { preconditionFailure("uploads put back are still waiting") }
        engine.pendingCount = 0
        coordinator.handleFetchFinished(pending: 0)
        precondition(coordinator.status == .upToDate(clock))
    }

    /// An undone delete puts back the deletes it dropped or held, except for
    /// a note that came back meanwhile, or a part its note uses; a note that
    /// can't be read keeps nothing.
    @MainActor
    static func testUndoneDeletePutsBackOnlyDeletesStillWanted() {
        let (coordinator, store, engine) = make()
        let back = record(), gone = UUID()
        store.records[back.noteID] = back
        precondition(coordinator.isDeleteStillWanted(noteID: gone))
        precondition(!coordinator.isDeleteStillWanted(noteID: back.noteID), "the note came back")
        store.manifests[back.noteID] = manifest("a.wav")
        precondition(!coordinator.isDeleteStillWanted(parts(back.noteID, 1, "a.wav")[0]), "its note uses it")
        precondition(coordinator.isDeleteStillWanted(parts(back.noteID, 1, "old.wav")[0]), "an earlier file's part")
        precondition(coordinator.isDeleteStillWanted(parts(gone, 1)[0]), "its note is gone")
        store.readFails = true
        precondition(!coordinator.isDeleteStillWanted(noteID: gone) && !coordinator.isDeleteStillWanted(parts(gone, 1)[0]))
        // Those are left to the retries, which delete once the note reads
        // as gone.
        store.readFails = false
        passTime(3600)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.deletes == [gone] && engine.audioDeletes == [parts(gone, 1)[0]])
    }

    /// Turning on and launching read every note's audio state in one go,
    /// not note by note (thousands of notes would stall the app).
    @MainActor
    static func testTurnOnReadsEveryNoteInOneGo() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10, "b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = noteWithAudio(store, "a.wav"), b = noteWithAudio(store, "b.wav")
        store.manifests[b] = manifest("b.wav")
        engine.iCloud = Set(parts(b, 1, "b.wav"))
        // Notes without audio: nothing about them is read one by one.
        for _ in 0..<50 {
            let note = record()
            store.records[note.noteID] = note
            store.syncable.insert(note.noteID)
        }
        coordinator.startInitialUpload()
        await coordinator.lastAudioCheck?.value
        precondition(store.snapshotReads == 1 && store.manifestReads < 10, "\(store.snapshotReads) \(store.manifestReads)")
        precondition(Set(engine.saves).isSuperset(of: [a, b]) && engine.audioSaves == parts(a, 1, "a.wav"), "the check works as before")
        store.snapshotReads = 0
        store.manifestReads = 0
        coordinator.resumeAudioUploads()
        await coordinator.lastAudioCheck?.value
        precondition(store.snapshotReads == 1 && store.manifestReads < 10, "\(store.manifestReads)")
    }

    /// The daily scan removes only week-old parts of an earlier file of a
    /// note whose marker in iCloud is backed by every part. It keeps parts
    /// of notes without a marker (an upload may still be running, however
    /// long), with a marker whose parts are missing (one may be uploading
    /// again), that iCloud doesn't hold (a Mac may not have sent the note
    /// yet), that iCloud can't give, that are behind iCloud's marker here,
    /// recent parts, parts being sent, and notes being checked.
    @MainActor
    static func testLeftoverScanRemovesOnlyPartsNothingUses() async {
        let (coordinator, store, engine) = make()
        let marked = record(), unmarked = record(), broken = record(), behind = record(), checking = record()
        let notInICloud = record(), unreadable = record(), busy = record()
        for note in [marked, unmarked, broken, behind, checking, notInICloud, unreadable, busy] {
            store.records[note.noteID] = note
            store.syncable.insert(note.noteID)
        }
        store.manifests[marked.noteID] = manifest("a.wav")
        store.manifests[broken.noteID] = manifest("y.wav")
        store.manifests[busy.noteID] = manifest("q.wav")
        let used = parts(marked.noteID, 1, "a.wav")[0]
        let earlier = parts(marked.noteID, 2, "old.wav")
        let recent = parts(marked.noteID, 1, "new.wav")[0]
        // Sending a part (another file's, say) holds back the whole note.
        let inFlight = parts(busy.noteID, 1, "x.wav")[0]
        let busyEarlier = parts(busy.noteID, 1, "old.wav")[0]
        let stalled = parts(unmarked.noteID, 1, "s.wav")[0]
        let reuploading = parts(broken.noteID, 1, "x.wav")[0]
        let newer = parts(behind.noteID, 1, "b.wav")[0]
        let beingChecked = parts(checking.noteID, 1, "c.wav")[0]
        let unsent = parts(notInICloud.noteID, 1, "n.wav")[0]
        let unknown = parts(unreadable.noteID, 1, "u.wav")[0]
        let other = [used, recent, inFlight, busyEarlier, stalled, reuploading, newer, beingChecked, unsent, unknown]
        engine.iCloud = Set(other + earlier + parts(behind.noteID, 1, "b.wav") + parts(checking.noteID, 1, "z.wav")
            + parts(busy.noteID, 1, "q.wav"))
        engine.savedAt[recent] = clock.addingTimeInterval(-6 * 24 * 3600)
        engine.pendingAudio = [inFlight]
        engine.notesInCloud = [
            marked.noteID: .marker(manifest("a.wav")),
            unmarked.noteID: .noMarker,
            broken.noteID: .marker(manifest("y.wav")),  // its y.wav parts are gone
            behind.noteID: .marker(manifest("b.wav")),
            checking.noteID: .marker(manifest("z.wav")),
            unreadable.noteID: .unreadable,
            busy.noteID: .marker(manifest("q.wav")),
        ]
        // A check of this note failed, so it waits to be checked again.
        store.manifests[checking.noteID] = manifest("z.wav")
        engine.lookupError = URLError(.notConnectedToInternet)
        coordinator.handleAudioMissing(noteID: checking.noteID)
        await coordinator.lastAudioCheck?.value
        engine.lookupError = nil
        // A marker naming no parts backs nothing.
        let empty = record()
        store.records[empty.noteID] = empty
        store.syncable.insert(empty.noteID)
        engine.notesInCloud[empty.noteID] = .marker(NoteAudioManifest(sha256: sha("e.wav"), bytes: 0, partSize: 50_000_000, parts: 0))
        let emptyNotesPart = parts(empty.noteID, 1, "f.wav")[0]
        engine.iCloud.insert(emptyNotesPart)
        let searched = await coordinator.removeLeftoverAudio()
        precondition(searched && Set(engine.audioDeletes) == Set(earlier), "\(engine.audioDeletes)")
    }

    /// iCloud's copy of a note, as read from a fetched payload.
    @MainActor
    static func testAudioInICloudIsReadFromThePayload() throws {
        var note = record()
        let plain = try NoteSyncPayload.encode(note)
        precondition(NoteAudioInICloud.read(payload: plain) == .noMarker)
        note.fields[NoteSyncField.audioManifest.rawValue] = .data(manifest().encoded())
        let marked = try NoteSyncPayload.encode(note)
        precondition(NoteAudioInICloud.read(payload: marked) == .marker(manifest()))
        note.fields[NoteSyncField.audioManifest.rawValue] = .data(Data([1, 2]))
        let broken = try NoteSyncPayload.encode(note)
        precondition(NoteAudioInICloud.read(payload: broken) == .unreadable)
        // A newer build's record decides nothing here.
        note.fields[NoteSyncField.audioManifest.rawValue] = .data(manifest().encoded())
        note.fields[NoteSyncRecord.schemaVersionKey] = .int(NoteSyncRecord.schemaVersion + 1)
        let newer = try NoteSyncPayload.encode(note)
        precondition(NoteAudioInICloud.read(payload: newer) == .unreadable)
        precondition(NoteAudioInICloud.read(payload: nil) == .unreadable && NoteAudioInICloud.read(payload: Data([0])) == .unreadable)
    }

    /// A stopped coordinator says so at once, so the controller doesn't
    /// wait on a search that never runs.
    @MainActor
    static func testStoppedSearchReportsBack() {
        let (coordinator, _, _) = make()
        coordinator.stop()
        var result: Bool?
        coordinator.removeLeftoverAudioSoon { result = $0 }
        precondition(result == false)
    }

    @MainActor
    static func testLeftoverScanLeavesNotesItCantRead() async {
        let (coordinator, store, engine) = make()
        engine.iCloud = Set(parts(UUID(), 1))
        store.readFails = true
        await coordinator.removeLeftoverAudio()
        precondition(engine.audioDeletes.isEmpty)
    }

    /// One of the marked parts is waiting to be deleted here: the note may
    /// soon have none of its marked parts, so its other parts stay.
    @MainActor
    static func testLeftoverScanKeepsNotesWhoseMarkedPartsAreBeingDeleted() async {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        store.manifests[note.noteID] = manifest("a.wav")
        let marked = parts(note.noteID, 1, "a.wav")[0]
        let earlier = parts(note.noteID, 1, "old.wav")[0]
        engine.iCloud = [marked, earlier]
        engine.notesInCloud = [note.noteID: .marker(manifest("a.wav"))]
        engine.audioDeletes = [marked]
        await coordinator.removeLeftoverAudio()
        precondition(engine.audioDeletes == [marked], "\(engine.audioDeletes)")
    }

    /// Sync paused while iCloud answered (the account to look at, say): the
    /// parts wait for the next search.
    @MainActor
    static func testPausedSearchRemovesNothing() async {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        store.manifests[note.noteID] = manifest("a.wav")
        engine.iCloud = [parts(note.noteID, 1, "a.wav")[0], parts(note.noteID, 1, "old.wav")[0]]
        engine.notesInCloud = [note.noteID: .marker(manifest("a.wav"))]
        engine.onListAllParts = { coordinator.handleSendFailures([.accountNeedsAttention]) }
        let searched = await coordinator.removeLeftoverAudio()
        precondition(!searched && engine.audioDeletes.isEmpty)
    }

    /// Failed note saves and deletes are kept until iCloud confirms them,
    /// so they outlive a relaunch: reported when a send fails, and again
    /// once a finished sync shows which went through.
    @MainActor
    static func testFailedNoteChangesAreReported() {
        let (coordinator, store, engine) = make()
        var reported: [NoteSyncFailedChanges] = []
        coordinator.onFailedChangesChange = { reported.append($0); return true }
        let note = record(), other = record(), gone = UUID()
        for item in [note, other] {
            store.records[item.noteID] = item
            store.syncable.insert(item.noteID)
        }
        coordinator.handleSendFailures([.other(noteID: note.noteID), .other(noteID: other.noteID), .deleteFailed(noteID: gone)])
        precondition(reported == [NoteSyncFailedChanges(saves: [note.noteID, other.noteID], deletes: [gone])], "once per event: \(reported)")
        // Sent again: still kept until confirmed.
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(reported.count == 1 && engine.saves.count == 2 && engine.deletes == [gone])
        coordinator.handleSaved(id: note.noteID, systemFields: Data([1]))
        coordinator.handleDeleted(id: gone)
        precondition(reported.count == 1, "written once the sync finishes, not per record")
        coordinator.handleFetchFinished(pending: 0)
        precondition(reported.last == NoteSyncFailedChanges(saves: [other.noteID]), "confirmed ones drop out")
        coordinator.handleLocalChanges([.deleted(other.noteID, wasSynced: true)])
        precondition(reported.last == NoteSyncFailedChanges(), "a note deleted here needs no save")
        // A delete iCloud says is already gone is done.
        let alreadyGone = UUID()
        coordinator.handleSendFailures([.deleteFailed(noteID: alreadyGone)])
        coordinator.handleSendFailures([.unknownItemOnDelete(noteID: alreadyGone)])
        precondition(reported.last == NoteSyncFailedChanges())
        coordinator.stop()
        coordinator.handleSendFailures([.other(noteID: note.noteID)])
        precondition(reported.last == NoteSyncFailedChanges(), "a retired coordinator reports nothing")
    }

    /// After a relaunch, remembered changes are sent again and kept until
    /// iCloud confirms them: saves of notes still here, deletes of notes
    /// gone. A save of a note gone or not settled, or a delete of a note
    /// back, is forgotten; ones whose note can't be read wait.
    @MainActor
    static func testFailedNoteChangesAreSentAgainAfterARelaunch() {
        let (coordinator, store, engine) = make()
        var reported: [NoteSyncFailedChanges] = []
        coordinator.onFailedChangesChange = { reported.append($0); return true }
        let kept = record(), back = record(), unsettled = record(), gone = UUID(), goneSave = UUID()
        for note in [kept, back, unsettled] { store.records[note.noteID] = note }
        store.syncable = [kept.noteID]
        coordinator.restoreFailedChanges(NoteSyncFailedChanges(
            saves: [kept.noteID, goneSave, unsettled.noteID],
            deletes: [gone, back.noteID]
        ))
        precondition(engine.saves == [kept.noteID] && engine.deletes == [gone], "\(engine.saves) \(engine.deletes)")
        precondition(reported.last == NoteSyncFailedChanges(saves: [kept.noteID, unsettled.noteID], deletes: [gone]), "kept until confirmed: \(reported)")
        coordinator.handleSaved(id: kept.noteID, systemFields: Data([1]))
        coordinator.handleDeleted(id: gone)
        coordinator.handleFetchFinished(pending: 0)
        precondition(reported.last == NoteSyncFailedChanges(saves: [unsettled.noteID]), "the unsettled note's save waits for it")
        let unreadable = UUID()
        store.readFails = true
        coordinator.restoreFailedChanges(NoteSyncFailedChanges(saves: [unreadable], deletes: [unreadable]))
        precondition(engine.saves == [kept.noteID], "nothing sent for a note that can't be read")
        coordinator.handleFetchFinished(pending: 0)
        precondition(reported.last == NoteSyncFailedChanges(saves: [unsettled.noteID, unreadable], deletes: [unreadable]), "kept for later: \(reported)")
    }

    /// A save waiting for its retry whose note is no longer settled isn't
    /// sent (the engine would drop it without a word) but stays kept until
    /// the note settles and saves again; one whose note is gone ends.
    @MainActor
    static func testRetryOfANoteNotSettledIsDropped() {
        let (coordinator, store, engine) = make()
        var reported: [NoteSyncFailedChanges] = []
        coordinator.onFailedChangesChange = { reported.append($0); return true }
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        coordinator.handleSendFailures([.other(noteID: note.noteID)])
        store.syncable.remove(note.noteID)
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves.isEmpty && reported.last == NoteSyncFailedChanges(saves: [note.noteID]))
        coordinator.handleLocalChanges([.saved(note.noteID)])
        precondition(engine.saves.isEmpty && reported.last == NoteSyncFailedChanges(saves: [note.noteID]), "still not settled")
        store.syncable.insert(note.noteID)
        coordinator.handleLocalChanges([.saved(note.noteID)])
        precondition(engine.saves == [note.noteID] && reported.last == NoteSyncFailedChanges(), "settled: its save goes")
        coordinator.handleSendFailures([.other(noteID: note.noteID)])
        store.records[note.noteID] = nil
        passTime()
        coordinator.handleFetchFinished(pending: 0)
        precondition(reported.last == NoteSyncFailedChanges(), "a note gone ends its save")
    }

    /// Sync Now starts the tries over but keeps every failed change until
    /// it goes through (offline, the sync may not even run).
    @MainActor
    static func testSyncNowKeepsFailedChanges() {
        let (coordinator, store, _) = make()
        var reported: [NoteSyncFailedChanges] = []
        coordinator.onFailedChangesChange = { reported.append($0); return true }
        let gone = UUID(), other = record()
        store.records[other.noteID] = other
        store.syncable.insert(other.noteID)
        coordinator.handleSendFailures([.deleteFailed(noteID: gone)])
        coordinator.retryFailedNow()
        coordinator.handleLocalChanges([.saved(other.noteID)])
        precondition(reported.last == NoteSyncFailedChanges(deletes: [gone]), "\(reported)")
    }

    /// A save kept without a wait (from the last run, for a note not
    /// settled then) goes with Sync Now once the note can go up, not only
    /// at the next launch.
    @MainActor
    static func testSyncNowSendsChangesKeptFromTheLastRun() {
        let (coordinator, store, engine) = make()
        let note = record()
        store.records[note.noteID] = note
        coordinator.restoreFailedChanges(NoteSyncFailedChanges(saves: [note.noteID]))
        store.syncable.insert(note.noteID)
        passTime(60 * 60)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves.isEmpty)
        coordinator.retryFailedNow()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.saves == [note.noteID], "\(engine.saves)")
    }

    /// A note whose save was given up that starts retranscribing isn't shown
    /// as failing meanwhile, but its save stays owed until it settles.
    @MainActor
    static func testNoteNotSettledIsNotShownAsFailing() {
        let (coordinator, store, engine) = make()
        var reported: [NoteSyncFailedChanges] = []
        coordinator.onFailedChangesChange = { reported.append($0); return true }
        let note = record()
        store.records[note.noteID] = note
        store.syncable.insert(note.noteID)
        for _ in 0..<4 {
            coordinator.handleSendFailures([.other(noteID: note.noteID)])
            passTime(60 * 60)
            coordinator.handleFetchFinished(pending: 0)
        }
        precondition(coordinator.status == .paused(.notesFailed(count: 1, willRetry: false)), "\(coordinator.status)")
        store.syncable.remove(note.noteID)
        coordinator.handleLocalChanges([.saved(note.noteID)])
        coordinator.handleFetchFinished(pending: 0)
        guard case .upToDate = coordinator.status else { preconditionFailure("\(coordinator.status)") }
        precondition(reported.last == NoteSyncFailedChanges(saves: [note.noteID]), "still owed")
        store.syncable.insert(note.noteID)
        let sent = engine.saves.count
        coordinator.handleLocalChanges([.saved(note.noteID)])
        precondition(engine.saves.count == sent + 1, "settled: it goes up")
    }

    /// An audio part delete that went through isn't kept: Sync Now doesn't
    /// send it again.
    @MainActor
    static func testAudioPartDeleteThatWentThroughIsNotSentAgain() {
        let (coordinator, _, engine) = make()
        let part = NoteAudioPartID(noteID: UUID(), key: "abc", index: 0)
        coordinator.handleAudioSendFailures([.deleteFailed(part)])
        passTime(60 * 60)
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.audioDeletes == [part])
        coordinator.handleAudioPartDeleted(part)
        coordinator.retryFailedNow()
        coordinator.handleFetchFinished(pending: 0)
        precondition(engine.audioDeletes == [part], "\(engine.audioDeletes)")
    }

    /// Kept changes at the edges: a save that went through but whose change
    /// tag couldn't be recorded stays (the next launch sends and records
    /// it), a save the engine drops because the note isn't settled stays,
    /// and a conflict on a note deleted here ends its save and keeps the
    /// delete; so does a save confirmed for a note deleted meanwhile.
    @MainActor
    static func testConfirmationsEndKeptChanges() {
        let (coordinator, store, _) = make()
        var reported: [NoteSyncFailedChanges] = []
        coordinator.onFailedChangesChange = { reported.append($0); return true }
        let a = record(), b = record(), c = record()
        for note in [a, b, c] {
            store.records[note.noteID] = note
            store.syncable.insert(note.noteID)
        }
        coordinator.handleSendFailures([.other(noteID: a.noteID), .other(noteID: b.noteID), .other(noteID: c.noteID)])
        store.systemFieldsSaveError = CocoaError(.fileWriteUnknown)
        coordinator.handleSaved(id: a.noteID, systemFields: Data([1]))
        store.systemFieldsSaveError = nil
        store.syncable.remove(b.noteID)
        precondition(coordinator.outgoing(for: b.noteID) == nil)
        store.records[c.noteID] = nil
        coordinator.handleSendFailures([.serverChanged(noteID: c.noteID, serverPayload: nil, serverSystemFields: Data())])
        precondition(reported.last == NoteSyncFailedChanges(saves: [a.noteID, b.noteID], deletes: [c.noteID]), "\(reported)")
        let d = record()
        store.records[d.noteID] = d
        store.syncable.insert(d.noteID)
        coordinator.handleSendFailures([.other(noteID: d.noteID)])
        store.records[d.noteID] = nil
        coordinator.handleSaved(id: d.noteID, systemFields: Data([1]))
        coordinator.handleSendApplied()
        precondition(reported.last == NoteSyncFailedChanges(saves: [a.noteID, b.noteID], deletes: [c.noteID, d.noteID]))
    }

    /// Starting over drops the engine's saved state: deletes waiting in it
    /// (failed offline, say) are kept here instead.
    @MainActor
    static func testDeletesWaitingInADroppedStateAreKept() {
        let (coordinator, _, engine) = make()
        var reported: [NoteSyncFailedChanges] = []
        coordinator.onFailedChangesChange = { reported.append($0); return true }
        let gone = UUID()
        engine.deletes = [gone]
        coordinator.keepPendingDeletes()
        precondition(reported.last == NoteSyncFailedChanges(deletes: [gone]))
    }

    /// A write that failed is tried again at the next change.
    @MainActor
    static func testFailedWriteIsTriedAgain() {
        let (coordinator, _, _) = make()
        var writes = 0
        var works = false
        coordinator.onFailedChangesChange = { _ in
            writes += 1
            return works
        }
        coordinator.handleSendFailures([.deleteFailed(noteID: UUID())])
        works = true
        coordinator.handleFetchFinished(pending: 0)
        precondition(writes == 2, "\(writes)")
    }

    /// A marked note whose every part iCloud holds is confirmed, and
    /// nothing is written; a note without a marker, or with an empty one,
    /// isn't asked about.
    @MainActor
    static func testConfirmedAudioHasEveryPartInICloud() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let backed = noteWithAudio(store, "b.wav"), unmarked = noteWithAudio(store, "c.wav")
        let empty = noteWithAudio(store, "d.wav")
        store.manifests[backed] = manifest("b.wav", bytes: 60_000_000, parts: 2)
        store.manifests[empty] = manifest("d.wav", bytes: 0, parts: 0)
        engine.iCloud = Set(parts(backed, 2, "b.wav") + parts(unmarked, 1, "c.wav"))
        engine.notesInCloud[backed] = .marker(manifest("b.wav", bytes: 60_000_000, parts: 2))
        let manifestsBefore = store.manifests
        let confirmed = await coordinator.confirmAudioInICloud([backed, unmarked, empty])
        await coordinator.lastAudioCheck?.value
        precondition(confirmed == [backed], String(describing: confirmed))
        precondition(engine.askedParts == parts(backed, 2, "b.wav"), "only the marked note's parts are asked about")
        precondition(store.manifests == manifestsBefore && store.uploadKeys.isEmpty, "nothing is written")
        precondition(engine.saves.isEmpty && engine.audioSaves.isEmpty && engine.audioDeletes.isEmpty)
    }

    /// A part iCloud doesn't hold: the note isn't confirmed, and the marker
    /// is checked as a download finding it missing would check it.
    @MainActor
    static func testConfirmingAMissingPartStartsTheRepair() async throws {
        let (coordinator, store, engine, dir, id) = try lostMarkedNote()
        defer { try? FileManager.default.removeItem(at: dir) }
        store.manifests[id] = manifest("b.wav", bytes: 60_000_000, parts: 2)
        engine.iCloud = [parts(id, 2, "b.wav")[0]]
        let confirmed = await coordinator.confirmAudioInICloud([id])
        precondition(confirmed == [])
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil, "a marker iCloud can't back is cleared")
        precondition(engine.saves.contains(id), "the cleared marker goes up")
    }

    /// The recording is on this Mac and iCloud lacks a part: the note isn't
    /// confirmed, the repair sends the missing part again from the file
    /// here, and the file stays.
    @MainActor
    static func testConfirmingAMissingPartResendsTheFileHere() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 60_000_000])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store)
        store.manifests[id] = manifest(bytes: 60_000_000, parts: 2)
        engine.iCloud = [parts(id, 2)[0]]
        let file = dir.appendingPathComponent("a.wav")
        let before = try FileManager.default.attributesOfItem(atPath: file.path)
        let confirmed = await coordinator.confirmAudioInICloud([id])
        precondition(confirmed == [], "a missing part isn't confirmed")
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil, "a marker iCloud can't back is cleared")
        precondition(engine.audioSaves == [parts(id, 2)[1]], "the missing part goes up again from the file here: \(engine.audioSaves)")
        precondition(store.uploadKeys[id] == sha("a.wav"))
        precondition(engine.saves.contains(id), "the cleared marker goes up")
        let after = try FileManager.default.attributesOfItem(atPath: file.path)
        precondition(after[.size] as? NSNumber == before[.size] as? NSNumber
            && after[.systemFileNumber] as? NSNumber == before[.systemFileNumber] as? NSNumber
            && after[.modificationDate] as? Date == before[.modificationDate] as? Date, "the file here is untouched")
    }

    /// #846: a part iCloud wouldn't read leaves only its note out: it isn't
    /// confirmed or repaired, and the other notes asked are confirmed.
    @MainActor
    static func testAnUnreadPartLeavesOnlyItsNoteOut() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let backed = noteWithAudio(store, "b.wav"), unread = noteWithAudio(store, "c.wav")
        store.manifests[backed] = manifest("b.wav", bytes: 60_000_000, parts: 2)
        store.manifests[unread] = manifest("c.wav", bytes: 60_000_000, parts: 2)
        engine.iCloud = Set(parts(backed, 2, "b.wav") + parts(unread, 2, "c.wav"))
        engine.unreadParts = [parts(unread, 2, "c.wav")[1]]
        engine.notesInCloud[backed] = .marker(manifest("b.wav", bytes: 60_000_000, parts: 2))
        engine.notesInCloud[unread] = .marker(manifest("c.wav", bytes: 60_000_000, parts: 2))
        let manifestsBefore = store.manifests
        let confirmed = await coordinator.confirmAudioInICloud([backed, unread])
        await coordinator.lastAudioCheck?.value
        precondition(confirmed == [backed], String(describing: confirmed))
        precondition(store.manifests == manifestsBefore, "an unread part isn't treated as missing")
        precondition(engine.saves.isEmpty && engine.audioSaves.isEmpty, "nothing is repaired")
    }

    /// #853: in the audio check after sync, a part iCloud wouldn't read
    /// leaves only its note to be checked again; the other note settles.
    @MainActor
    static func testAnUnreadPartLeavesOnlyItsNoteUnsettled() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10, "b.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settles = noteWithAudio(store, "a.wav"), unread = noteWithAudio(store, "b.wav")
        engine.iCloud = Set(parts(settles, 1, "a.wav") + parts(unread, 1, "b.wav"))
        engine.unreadParts = Set(parts(unread, 1, "b.wav"))
        coordinator.handleLocalChanges([.saved(settles), .saved(unread)])
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[settles] == manifest("a.wav"), "the readable note is marked")
        precondition(store.manifests[unread] == nil, "an unread part is neither there nor missing")
        precondition(engine.audioSaves.isEmpty, "nothing is sent again")

        // Once iCloud reads it, the check after the next sync settles it.
        engine.unreadParts = []
        coordinator.handleFetchFinished(pending: 0)
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[unread] == manifest("b.wav"))
    }

    /// #853: turning sync on holds a marked note's text until its audio is
    /// checked; an unread part doesn't keep holding it.
    @MainActor
    static func testAnUnreadPartDoesNotHoldItsNotesText() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio(["a.wav": 10])
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = noteWithAudio(store, "a.wav")
        store.manifests[id] = manifest("a.wav")
        engine.iCloud = Set(parts(id, 1, "a.wav"))
        engine.unreadParts = engine.iCloud
        coordinator.startInitialUpload()
        precondition(!engine.saves.contains(id), "held until its audio is checked")
        await coordinator.lastAudioCheck?.value
        precondition(engine.saves.contains(id), "its text goes up")
        precondition(store.manifests[id] == manifest("a.wav"), "an unread part clears no marker")
    }

    /// #853: in the leftover search, a note whose marked part iCloud
    /// wouldn't read keeps every part; another note's leftovers still go.
    @MainActor
    static func testAnUnreadPartKeepsOnlyItsNotesLeftovers() async {
        let (coordinator, store, engine) = make()
        let readable = record(), unread = record()
        for note in [readable, unread] {
            store.records[note.noteID] = note
            store.syncable.insert(note.noteID)
            store.manifests[note.noteID] = manifest("a.wav")
            engine.notesInCloud[note.noteID] = .marker(manifest("a.wav"))
        }
        let readableOld = parts(readable.noteID, 1, "old.wav"), unreadOld = parts(unread.noteID, 1, "old.wav")
        engine.iCloud = Set(parts(readable.noteID, 1, "a.wav") + parts(unread.noteID, 1, "a.wav") + readableOld + unreadOld)
        engine.unreadParts = Set(parts(unread.noteID, 1, "a.wav"))
        let searched = await coordinator.removeLeftoverAudio()
        precondition(Set(engine.audioDeletes) == Set(readableOld), "\(engine.audioDeletes)")
        precondition(!searched, "the unread note waits for the next search, an hour later")
    }

    /// #846: a note with one part iCloud lacks and another it wouldn't read
    /// is still repaired: the missing part already says it isn't backed.
    @MainActor
    static func testAMissingPartBesideAnUnreadOneStillStartsTheRepair() async throws {
        let (coordinator, store, engine, dir, id) = try lostMarkedNote()
        defer { try? FileManager.default.removeItem(at: dir) }
        store.manifests[id] = manifest("b.wav", bytes: 60_000_000, parts: 2)
        engine.iCloud = [parts(id, 2, "b.wav")[1]]
        engine.unreadParts = [parts(id, 2, "b.wav")[1]]
        let confirmed = await coordinator.confirmAudioInICloud([id])
        precondition(confirmed == [])
        await coordinator.lastAudioCheck?.value
        precondition(store.manifests[id] == nil, "a marker iCloud can't back is cleared")
    }

    /// A lookup that fails, or a sync stopped while iCloud answered,
    /// confirms nothing and changes nothing.
    @MainActor
    static func testConfirmingWithoutICloudConfirmsNothing() async throws {
        let (coordinator, store, engine, dir, id) = try lostMarkedNote()
        defer { try? FileManager.default.removeItem(at: dir) }
        engine.iCloud = Set(parts(id, 1, "b.wav"))
        engine.lookupError = URLError(.notConnectedToInternet)
        let failed = await coordinator.confirmAudioInICloud([id])
        await coordinator.lastAudioCheck?.value
        precondition(failed == nil && engine.lookups == 1, "iCloud wasn't asked")
        precondition(store.manifests[id] == manifest("b.wav") && engine.saves.isEmpty, "nothing is written")

        engine.lookupError = nil
        engine.onLookup = { coordinator.stop() }
        let stopped = await coordinator.confirmAudioInICloud([id])
        await coordinator.lastAudioCheck?.value
        precondition(stopped == nil, "a sync stopped while waiting confirms nothing")
        precondition(store.manifests[id] == manifest("b.wav") && engine.saves.isEmpty)
    }

    /// Audio still going up, waiting to be deleted, or being checked isn't
    /// settled: it is left out and iCloud isn't asked about it.
    @MainActor
    static func testConfirmingLeavesOutNotesWithAudioInFlight() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let sending = noteWithAudio(store, "b.wav"), deleting = noteWithAudio(store, "c.wav")
        let checking = noteWithAudio(store, "d.wav")
        for (id, file) in [(sending, "b.wav"), (deleting, "c.wav"), (checking, "d.wav")] {
            store.manifests[id] = manifest(file)
            engine.iCloud.formUnion(parts(id, 1, file))
        }
        engine.pendingAudio = parts(sending, 1, "b.wav")
        engine.audioDeletes = parts(deleting, 1, "c.wav")
        var confirmed: Set<UUID>? = [checking]
        engine.whileLookingUp = {
            engine.whileLookingUp = nil
            confirmed = await coordinator.confirmAudioInICloud([checking])
        }
        coordinator.handleAudioMissing(noteID: checking)
        await coordinator.lastAudioCheck?.value
        precondition(confirmed == [] && engine.lookups == 1, "a note being checked is left out")
        engine.askedParts = []
        let others = await coordinator.confirmAudioInICloud([sending, deleting])
        precondition(others == [] && engine.askedParts.isEmpty)
    }

    /// A note whose marker changed, or whose audio started going up, while
    /// iCloud answered isn't confirmed on the old answer.
    @MainActor
    static func testConfirmingLeavesOutWhatChangedWhileWaiting() async throws {
        let (coordinator, store, engine, dir) = try makeWithAudio([:])
        defer { try? FileManager.default.removeItem(at: dir) }
        let remarked = noteWithAudio(store, "b.wav"), sending = noteWithAudio(store, "c.wav")
        let steady = noteWithAudio(store, "d.wav")
        for (id, file) in [(remarked, "b.wav"), (sending, "c.wav"), (steady, "d.wav")] {
            store.manifests[id] = manifest(file)
            engine.iCloud.formUnion(parts(id, 1, file))
            engine.notesInCloud[id] = .marker(manifest(file))
        }
        engine.onLookup = {
            store.manifests[remarked] = manifest("e.wav")
            engine.pendingAudio = parts(sending, 1, "c.wav")
        }
        let confirmed = await coordinator.confirmAudioInICloud([remarked, sending, steady])
        await coordinator.lastAudioCheck?.value
        precondition(confirmed == [steady], String(describing: confirmed))
        precondition(store.manifests[remarked] == manifest("e.wav"), "a changed marker isn't repaired on the old answer")
    }

    /// Every part in iCloud isn't enough: iCloud's note must name the
    /// recording, with the marker here. Anything else, or a read that
    /// fails, confirms nothing, repairs nothing, and writes nothing.
    @MainActor
    static func testConfirmingNeedsICloudsNoteToNameTheRecording() async throws {
        let answers: [(String, NoteAudioInICloud?)] = [
            ("no marker", .noMarker),
            ("no note", .noNote),
            ("unreadable", .unreadable),
            ("another marker", .marker(manifest("e.wav"))),
            ("same hash, other parts", .marker(manifest("b.wav", bytes: 60_000_000, parts: 2))),
            ("the read failed", nil),
        ]
        for (name, answer) in answers {
            let (coordinator, store, engine, dir, id) = try lostMarkedNote()
            defer { try? FileManager.default.removeItem(at: dir) }
            engine.iCloud = Set(parts(id, 1, "b.wav"))
            if let answer {
                engine.notesInCloud[id] = answer
            } else {
                engine.notesInCloudError = URLError(.timedOut)
            }
            let confirmed = await coordinator.confirmAudioInICloud([id])
            await coordinator.lastAudioCheck?.value
            // A failed read is no answer at all; the rest answered no.
            precondition(confirmed == (answer == nil ? nil : []), name)
            precondition(store.manifests[id] == manifest("b.wav"), "\(name): no marker cleared")
            precondition(store.uploadKeys.isEmpty, name)
            precondition(engine.saves.isEmpty && engine.audioSaves.isEmpty && engine.audioDeletes.isEmpty, "\(name): nothing queued")
        }
    }

    /// The hourly pass reads iCloud's note with a time limit, so a stalled
    /// read can't hold up later passes; one that times out confirms
    /// nothing.
    @MainActor
    static func testConfirmingReadsICloudsNoteWithATimeLimit() async throws {
        let (coordinator, store, engine, dir, id) = try lostMarkedNote()
        defer { try? FileManager.default.removeItem(at: dir) }
        engine.iCloud = Set(parts(id, 1, "b.wav"))
        engine.notesInCloud[id] = .marker(manifest("b.wav"))
        let confirmed = await coordinator.confirmAudioInICloud([id])
        precondition(confirmed == [id], String(describing: confirmed))
        precondition(engine.noteReadTimeLimits == [true], "\(engine.noteReadTimeLimits)")

        engine.notesInCloudError = URLError(.timedOut)
        let timedOut = await coordinator.confirmAudioInICloud([id])
        await coordinator.lastAudioCheck?.value
        precondition(timedOut == nil, "a read that timed out confirms nothing")
        precondition(store.manifests[id] == manifest("b.wav") && engine.saves.isEmpty, "nothing is written")
    }
}
