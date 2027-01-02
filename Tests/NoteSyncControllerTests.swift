import Foundation
import QuillNoteSyncCore

@main
struct NoteSyncControllerTests {
    /// What the controller reads as now; each `make` sets it back.
    @MainActor static var clock = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    static func main() throws {
        testAvailabilityDecision()
        testStartsOffAndStaysOffWhenUnavailable()
        testTurnOnUploadsEverySyncableNote()
        testTrafficCountsNotesAndRecordingsComing()
        testAStuckFirstSyncShowsSyncNow()
        testRelaunchResumesWithoutUploadingAgain()
        testTurnOffKeepsNotesAndForgetsEngineState()
        testTurnOffAndDeleteFromICloud()
        testAudioLeftInICloudIsDeletedAtLaunch()
        testLeftoverAudioWaitsWhileSyncIsOn()
        testTurnOnWaitsForTheLeftoverAudioDelete()
        testLeftoverAudioInUseAgainIsForgotten()
        testLeftoverAudioIsKeptPerAccount()
        testTurnOnInAnotherAccountKeepsLeftoverAudio()
        testTurnOffInAnotherAccountKeepsTheFirstOnesAudio()
        testUnreadableAccountAtTurnOffIsRecordedAsUnknown()
        testAccountChangeTurnsSyncOff()
        testSyncTurningOffIsReportedEveryWay()
        testLocalChangesReachTheEngineOnlyWhileOn()
        testReplacedStoreStartsOverWithFullUpload()
        testUnreadyStoreDoesNotStartSync()
        testDeleteFromICloudWhileHistoryCantBeOpened()
        testDeleteFromICloudWhilePausedForSaving()
        testFailedDeleteWhilePausedKeepsSyncOn()
        testDeleteWhilePausedOnlyInTheAccountSyncRunsIn()
        testFailedDeleteLetsAHeldBackStartGoAhead()
        testAudioOnlyInICloudCantBeCountedWithoutHistory()
        testSecondTurnOffWaitsForTheFirst()
        testEngineDeletingIsNotStartedOver()
        testStartOverAskedDuringAFailedDeleteHappensAfter()
        testOfflineDeleteWithoutEngineSaysSo()
        testPlainTurnOffAfterAFailedDeleteStillTurnsOff()
        testAccountChangeDuringADeleteSaysSyncStopped()
        testHeldBackStartOverKeepsItsLoopGuard()
        testTurnOnClearsTagsLeftFromADelete()
        testEngineDeleteHoldsRetries()
        testUndoneDeleteLetsRetriesGoAndSyncs()
        testTurnOnCreatesTheZoneBeforeSyncing()
        testTurnOnStaysOffWhenICloudIsUnreachable()
        testTurnOnWaitsForAReadyStore()
        testTurnOnFailureKeepsWhySyncStopped()
        try testConfirmationsCountAudio()
        testSyncNowRunsOnceAtATime()
        testTurningOffStopsAudioDownloads()
        testStoreFailingAgainAfterStartingOverPauses()
        testStartingOverIsAllowedAgainAfterHalfAnHour()
        testRelaunchAfterAPauseUploadsEverything()
        testHistoryLostMidSessionPausesUntilReplaced()
        testSyncNowTriesFailedChangesAgain()
        testLeftoverAudioIsLookedForOnceADay()
        testFailedLeftoverSearchIsTriedAtTheNextSync()
        testNoLeftoverSearchWhileNotesFailToSync()
        testLeftoverSearchDateAheadOfTheClockDoesNotHoldItOff()
        testFailedChangesOutliveARelaunch()
        testTurningOnDropsChangesLeftFromAnEarlierSync()
        testFullUploadStillSendsKeptDeletes()
        testStartingOverKeepsDeletesWaitingInTheEngine()
        testConfirmingAudioAsksICloudWhileSyncRuns()
        testAStalledFetchGivesUpAfterItsTimeLimit()
        testConfirmingAudioAsksNothingWhileSyncIsOff()
        testConfirmingAudioAsksNothingWhilePaused()
        testConfirmingAudioAsksNothingWhileDeletingFromICloud()
        testConfirmingAudioConfirmsNothingWhenSyncChangesWhileWaiting()
        try testEveryRecordingHereIsSafeWithoutReadingNotes()
        try testTheCheckWritesNoMarkerItself()
        try testAMarkerThisMacNeverFetchedIsMergedAndListed()
        try testANoteThatDoesNotSyncIsListedForDownload()
        try testANoteThisMacNeverSawIsImported()
        try testARecentlyDeletedNoteElsewhereIsImportedAsDeleted()
        try testAPurgedNoteWaitingToBeDeletedIsNotBroughtBack()
        try testLeftoverAndUploadingPartsDontBlock()
        try testAFailedListingCantBeSure()
        try testAFailedNoteReadCantBeSure()
        try testARecordThatCantBeReadCantBeSure()
        try testNoNoteInAnotherAccountCantBeSure()
        try testCheckingWithoutAnEngineOrWhileTurningOffCantBeSure()
        try testANewerRecordWithAMarkerCantBeSure()
        try testANoteDeletedHereDuringTheReadIsNotBroughtBack()
        try testAnotherAccountCantBeSureAndMergesNothing()
        try testCheckingWhilePausedCantBeSure()
        try testCheckingWhileStorageIsFullOrNotesFailedAnswers()
        try testCheckingWhilePausedForTheAccountOrAStopCantBeSure()
        try testANoteGoneHereDuringTheReadIsNotBroughtBack()
        try testANoteDeletedHereAndRestoredElsewhereIsLiveAfterTheCheck()
        print("NoteSyncControllerTests passed")
    }

    @MainActor
    static func testConfirmationsCountAudio() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("quill-controller-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(count: 300).write(to: dir.appendingPathComponent("here.wav"))
        try Data(count: 200).write(to: dir.appendingPathComponent("uploaded.wav"))
        try Data().write(to: dir.appendingPathComponent("empty.wav"))
        let store = FakeStore()
        let here = UUID(), uploaded = UUID(), elsewhere = UUID(), empty = UUID()
        for (id, name) in [(here, "here.wav"), (uploaded, "uploaded.wav"), (elsewhere, "elsewhere.wav"), (empty, "empty.wav")] {
            store.ids.append(id)
            store.records[id] = NoteSyncRecord(
                noteID: id,
                fields: [NoteSyncField.audioFileName.rawValue: .string(name)],
                clock: NoteFieldClock(stamps: [:]),
                deletedAt: nil
            )
        }
        let manifest = NoteAudioManifest(sha256: String(repeating: "ab", count: 32), bytes: 1, partSize: 50_000_000, parts: 1)
        store.manifests[uploaded] = manifest
        store.manifests[elsewhere] = NoteAudioManifest(sha256: String(repeating: "ab", count: 32), bytes: 700, partSize: 50_000_000, parts: 1)
        store.manifests[empty] = NoteAudioManifest(sha256: String(repeating: "ab", count: 32), bytes: 900, partSize: 50_000_000, parts: 1)
        let controller = NoteSyncController(
            defaults: UserDefaults(suiteName: "quill-controller-audio-\(UUID().uuidString)")!,
            unavailableReason: nil,
            createZone: {},
            localAudioURL: { name in
                let url = dir.appendingPathComponent(name)
                return FileManager.default.fileExists(atPath: url.path) ? url : nil
            },
            makeEngine: { _ in nil }
        )
        controller.attach(store: store)
        precondition(controller.uploadAudioByteCount == 300, "only audio that will upload")
        precondition(controller.notesWithAudioOnlyInICloud == 2, "an empty file here is no copy")
        precondition(
            Set(controller.recordingsOnlyInICloud ?? []) == [NoteAudioOnlyInICloud(id: elsewhere, bytes: 700), NoteAudioOnlyInICloud(id: empty, bytes: 900)],
            "each recording that is only in iCloud, with its marker's size"
        )
        precondition(controller.recordingsOnlyInICloud?.count == 2, "uploaded and here are absent")
    }

    final class FakeStore: NoteSyncLocalStore {
        var ids: [UUID] = []
        var cleared = false
        var isReadyForSync = true
        var records: [UUID: NoteSyncRecord] = [:]
        func syncRecord(id: UUID) -> NoteSyncRecord? {
            if let record = records[id] { return record }
            return ids.contains(id) ? NoteSyncRecord(noteID: id, fields: [:], clock: NoteFieldClock(stamps: [:]), deletedAt: nil) : nil
        }
        func noteExists(id: UUID) -> Bool? { syncRecord(id: id) != nil }
        func syncSystemFields(id: UUID) -> Data? { nil }
        func setSyncSystemFields(_ data: Data?, id: UUID) {}
        func clearAllSyncSystemFields(forgettingAudio: Bool) { cleared = true }
        func syncableNoteIDs() -> [UUID] { ids }
        func isSyncable(id: UUID) -> Bool { ids.contains(id) }
        /// Every note: the syncable ones, then those with only a record here
        /// (a note that doesn't sync now).
        func audioSnapshotsOfEveryNote() -> [NoteAudioSyncSnapshot]? {
            let unsynced = records.keys.filter { !ids.contains($0) }.sorted { $0.uuidString < $1.uuidString }
            return (ids + unsynced).map { id in
                var name: String?
                if case .string(let value)? = records[id]?.fields[NoteSyncField.audioFileName.rawValue] { name = value }
                return NoteAudioSyncSnapshot(id: id, audioFileName: name, manifest: manifests[id], uploadKey: uploadKeys[id])
            }
        }
        /// Takes iCloud's copy as it is: a new note joins `ids`, and the
        /// record's marker becomes the note's.
        func applySynced(_ record: NoteSyncRecord, systemFields: Data?) throws -> NoteSyncApplyResult {
            let isNew = syncRecord(id: record.noteID) == nil
            records[record.noteID] = record
            if isNew { ids.append(record.noteID) }
            if case .data(let data)? = record.fields[NoteSyncField.audioManifest.rawValue] {
                manifests[record.noteID] = NoteAudioManifest.decode(data)
            } else {
                manifests[record.noteID] = nil
            }
            return isNew ? .inserted : .updated(needsUpload: false)
        }
        func removeSynced(id: UUID) throws -> DeletedPipelineHistoryAssets? { nil }
        var manifests: [UUID: NoteAudioManifest] = [:]
        func audioManifest(id: UUID) -> NoteAudioManifest? { manifests[id] }
        func setAudioManifest(_ manifest: NoteAudioManifest?, id: UUID) throws { audioWrites.append(id); manifests[id] = manifest }
        var uploadKeys: [UUID: String] = [:]
        /// Every note `setAudioManifest` or `setAudioUploadKey` was called for.
        var audioWrites: [UUID] = []
        func audioUploadKey(id: UUID) -> String? { uploadKeys[id] }
        func setAudioUploadKey(_ key: String?, id: UUID) throws { audioWrites.append(id); uploadKeys[id] = key }
        func takeClearedAudioUploadKeys() -> [UUID: String] { [:] }
    }

    final class FakeEngine: NoteSyncEngineHandle {
        var saves: [UUID] = []
        var deletes: [UUID] = []
        var started = 0
        var fetches = 0
        var stopped: [Bool] = []
        var deletedFromICloud = false
        var log: CallLog?
        weak var coordinator: NoteSyncCoordinator?
        func enqueueSaves(_ ids: [UUID]) { saves += ids }
        func cancelSaves(_ ids: [UUID]) {}
        func enqueueDeletes(_ ids: [UUID]) { deletes += ids }
        func cancelDeletes(_ ids: [UUID]) {}
        func enqueueAudioSaves(_ parts: [NoteAudioPartID]) {}
        func enqueueAudioDeletes(_ parts: [NoteAudioPartID]) {}
        func pendingAudioSaves() -> [NoteAudioPartID] { [] }
        func pendingAudioDeletes() -> [NoteAudioPartID] { [] }
        func notesWaitingToGoUp() -> (text: Set<UUID>, audio: Set<UUID>) { (Set(saves), []) }
        func pendingNoteDeletes() -> [UUID] { deletes }
        var pendingCount = 0
        func pendingChangeCount() -> Int { pendingCount }
        /// Audio parts iCloud holds, and how often it was asked.
        var audioInICloud: Set<NoteAudioPartID> = []
        var audioLookups = 0
        /// Runs while iCloud is being asked about audio, before it answers.
        var whileLookingUpAudio: (@MainActor () async -> Void)?
        func lookUpAudioParts(_ parts: [NoteAudioPartID]) async throws -> NoteAudioPartsLookup {
            audioLookups += 1
            await whileLookingUpAudio?()
            return NoteAudioPartsLookup(found: audioInICloud.intersection(parts))
        }
        func audioParts(ofNotes ids: Set<UUID>) async throws -> [NoteAudioPartID] { [] }
        var partListings = 0
        var partListingError: Error?
        var allParts: [NoteAudioPartInICloud] = []
        func allAudioParts() async throws -> [NoteAudioPartInICloud] {
            partListings += 1
            await whileLookingUpAudio?()
            if let partListingError { throw partListingError }
            return allParts
        }
        /// The marker iCloud's copy of each note names; unlisted notes
        /// aren't in iCloud.
        var markersInICloud: [UUID: NoteAudioManifest] = [:]
        func audioOfNotesInICloud(_ ids: Set<UUID>, timeLimited: Bool) async throws -> [UUID: NoteAudioInICloud] {
            Dictionary(uniqueKeysWithValues: ids.map { ($0, markersInICloud[$0].map(NoteAudioInICloud.marker) ?? .noNote) })
        }
        func cancelAudioSaves(noteID: UUID) {}
        func cancelAudioDeletes(noteID: UUID) {}
        func cancelAudioDeletes(_ parts: [NoteAudioPartID]) {}
        func attach(_ coordinator: NoteSyncCoordinator) { self.coordinator = coordinator }
        func start() { started += 1; log?.calls.append("start") }
        func fetchNow() { fetches += 1 }
        /// While set, a fetch doesn't return.
        var fetchStalls = false
        func fetchChangesAndWait() async -> Bool {
            while fetchStalls { try? await Task.sleep(for: .milliseconds(5)) }
            return true
        }
        var syncsNow = 0
        /// Runs while the sync is still in progress, before it returns.
        var whileSyncing: (@MainActor () async -> Void)?
        func syncNow() async {
            syncsNow += 1
            await whileSyncing?()
        }
        /// Whether the audio zone goes too.
        var audioDeleteWorks = true
        /// Runs while the delete is in progress.
        var whileDeleting: (@MainActor () async -> Void)?
        var deleteError: Error?
        /// iCloud's copy of each note, and every set of notes asked for.
        var copies: [UUID: NoteCloudCopy] = [:]
        var copiesError: Error?
        var copyRequests: [Set<UUID>] = []
        /// Runs while iCloud is being asked for notes, before it answers.
        var whileReadingNotes: (@MainActor () async -> Void)?
        func noteCopiesInICloud(_ ids: Set<UUID>) async throws -> [UUID: NoteCloudCopy] {
            copyRequests.append(ids)
            await whileReadingNotes?()
            if let copiesError { throw copiesError }
            return copies.filter { ids.contains($0.key) }
        }
        func deleteAllFromICloud() async throws -> Bool {
            await whileDeleting?()
            if let deleteError { throw deleteError }
            deletedFromICloud = true
            return audioDeleteWorks
        }
        func stop(forgetState: Bool) { stopped.append(forgetState) }
    }

    final class CallLog {
        var calls: [String] = []
        var zoneError: Error?
        var leftoverResult = NoteSyncLeftoverAudio.deleted
        var enginesMade = 0
        /// Whether a delete without an engine takes the audio too.
        var directAudioDeleted = true
        /// The signed-in account, nil when it can't be read.
        var account: String? = "account-a"
        /// Holds an audio zone delete until set back to false.
        var holdAudioDelete = false
    }


    @MainActor
    static func make(
        enabled: Bool = false,
        unavailable: NoteSyncUnavailableReason? = nil,
        log: CallLog = CallLog()
    ) -> (NoteSyncController, FakeStore, () -> FakeEngine?, UserDefaults) {
        let defaults = UserDefaults(suiteName: "quill-sync-controller-tests-\(UUID().uuidString)")!
        defaults.set(enabled, forKey: NoteSyncController.enabledKey)
        clock = Date(timeIntervalSince1970: 1_800_000_000)
        var engines: [FakeEngine] = []
        let controller = NoteSyncController(
            defaults: defaults,
            unavailableReason: unavailable,
            createZone: {
                log.calls.append("createZone")
                if let error = log.zoneError { throw error }
            },
            now: { clock },
            makeEngine: { _ in
                let engine = FakeEngine()
                engine.log = log
                engines.append(engine)
                return engine
            }
        )
        let store = FakeStore()
        store.ids = [UUID(), UUID()]
        return (controller, store, { engines.last }, defaults)
    }

    @MainActor
    static func testAvailabilityDecision() {
        precondition(NoteSyncAvailability.evaluate(isMacOS14OrLater: false, hasCloudKitEntitlement: true) == .requiresMacOS14)
        precondition(NoteSyncAvailability.evaluate(isMacOS14OrLater: true, hasCloudKitEntitlement: false) == .buildWithoutICloud)
        precondition(NoteSyncAvailability.evaluate(isMacOS14OrLater: true, hasCloudKitEntitlement: true) == nil)
        precondition(NoteSyncAvailability.current() == .buildWithoutICloud || NoteSyncAvailability.current() == nil,
                     "an unsigned test runner has no iCloud entitlement")
    }

    @MainActor
    static func testStartsOffAndStaysOffWhenUnavailable() {
        let (controller, store, engine, _) = make(unavailable: .buildWithoutICloud)
        controller.attach(store: store)
        precondition(!controller.isEnabled && controller.status == .off)
        precondition(expectation { await controller.turnOn() })
        precondition(!controller.isEnabled && engine() == nil, "sync can't turn on without iCloud")
    }

    @MainActor
    static func testTurnOnUploadsEverySyncableNote() {
        let (controller, store, engine, defaults) = make()
        controller.attach(store: store)
        precondition(controller.syncableNoteCount == 2)
        precondition(expectation { await controller.turnOn() })
        precondition(controller.isEnabled && defaults.bool(forKey: NoteSyncController.enabledKey))
        precondition(engine()?.started == 1 && Set(engine()?.saves ?? []) == Set(store.ids))
        precondition(controller.status == .uploading)
        // Counted once this turn of the main loop ends.
        precondition(expectation { await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } } })
        precondition(controller.traffic(downloading: []) == NoteSyncTraffic(up: 2, down: 0))
    }

    /// A first sync whose passes keep failing stays at `starting`: the
    /// spinner shows during each pass, and Sync Now between them (#1032).
    @MainActor
    static func testAStuckFirstSyncShowsSyncNow() {
        let (controller, store, engine, _) = make(enabled: true)
        store.ids = []
        controller.attach(store: store)
        let spinner = NoteSyncLine.syncing(NoteSyncTraffic(up: 0, down: 0))
        for _ in 0..<2 {
            engine()?.coordinator?.handleEngineBusy(true)
            precondition(controller.status == .starting && controller.line(downloading: []) == spinner)
            engine()?.coordinator?.handleEngineBusy(false)
            precondition(controller.status == .starting && controller.line(downloading: []) == .upToDate(nil))
        }
        // A recording downloading by itself: its count, and Sync Now stays.
        precondition(controller.line(downloading: [UUID()]) == .syncing(NoteSyncTraffic(up: 0, down: 1)) && !controller.isPassRunning)
        engine()?.coordinator?.handleEngineBusy(true)
        precondition(controller.isPassRunning)
        engine()?.coordinator?.handleEngineBusy(false)
        var whileSyncing: NoteSyncLine?
        engine()?.whileSyncing = { whileSyncing = controller.line(downloading: []) }
        precondition(expectation { await controller.syncNow() })
        precondition(whileSyncing == spinner && controller.line(downloading: []) == .upToDate(nil))
    }

    /// Down is the notes coming and the recordings downloading, each note
    /// once (#1032); it goes when sync turns off.
    @MainActor
    static func testTrafficCountsNotesAndRecordingsComing() {
        let (controller, store, engine, _) = make(enabled: true)
        store.ids = []
        controller.attach(store: store)
        precondition(controller.traffic(downloading: []).isEmpty)
        let a = UUID(), b = UUID()
        engine()?.coordinator?.handleNotesComing([a, b])
        precondition(controller.traffic(downloading: [b, UUID()]) == NoteSyncTraffic(up: 0, down: 3))
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: false) })
        precondition(controller.traffic(downloading: []).isEmpty)
    }

    @MainActor
    static func testRelaunchResumesWithoutUploadingAgain() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        precondition(controller.isEnabled && engine()?.started == 1)
        precondition(engine()?.saves.isEmpty == true, "a relaunch sends only what changed")
    }

    @MainActor
    static func testTurnOffKeepsNotesAndForgetsEngineState() {
        let (controller, store, engine, defaults) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        let done = expectation { await controller.turnOff(deleteFromICloud: false) }
        precondition(done)
        precondition(!controller.isEnabled && !defaults.bool(forKey: NoteSyncController.enabledKey))
        precondition(running?.stopped == [true] && running?.deletedFromICloud == false)
        precondition(controller.status == .off && !store.cleared, "plain off keeps change tags for next time")
    }

    @MainActor
    static func testTurnOffAndDeleteFromICloud() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        precondition(expectation { await controller.turnOff(deleteFromICloud: true) })
        precondition(running?.deletedFromICloud == true && running?.stopped == [true])
        precondition(store.cleared, "nothing in iCloud is left to point at")
    }

    @MainActor
    static func testAccountChangeTurnsSyncOff() {
        let (controller, store, engine, defaults) = make(enabled: true)
        controller.attach(store: store)
        engine()?.coordinator?.handleAccountChange(signedOut: false)
        precondition(!controller.isEnabled && !defaults.bool(forKey: NoteSyncController.enabledKey))
        precondition(engine()?.stopped == [true])
        precondition(controller.status == .paused(.accountChanged), "the reason stays visible after sync turns off")
    }

    /// Every way sync turns off tells the app first (which turns Optimize
    /// Storage off with it): Turn Off, Turn Off and Delete, and an account
    /// change. Each report comes while `isEnabled` is still true.
    @MainActor
    static func testSyncTurningOffIsReportedEveryWay() {
        for way in ["turn off", "turn off and delete", "account change"] {
            let (controller, store, engine, _) = make(enabled: true)
            var reports: [Bool] = []
            controller.onSyncDisabled = { reports.append(controller.isEnabled) }
            controller.attach(store: store)
            switch way {
            case "turn off":
                precondition(expectation { _ = await controller.turnOff(deleteFromICloud: false) })
            case "turn off and delete":
                precondition(expectation { _ = await controller.turnOff(deleteFromICloud: true) })
            default:
                engine()?.coordinator?.handleAccountChange(signedOut: false)
            }
            precondition(!controller.isEnabled, way)
            precondition(reports == [true], "\(way): \(reports)")
        }
    }

    @MainActor
    static func testLocalChangesReachTheEngineOnlyWhileOn() {
        let (controller, store, engine, _) = make()
        controller.attach(store: store)
        controller.handleLocalChanges([.saved(store.ids[0])])
        precondition(engine() == nil)
        precondition(expectation { await controller.turnOn() })
        let before = engine()?.saves.count ?? 0
        controller.handleLocalChanges([.saved(store.ids[0])])
        precondition(engine()?.saves.count == before + 1)
        controller.fetchSoon()
        precondition(engine()?.fetches == 1)
    }

    /// Sync Now fetches and sends right away; a second press while it runs
    /// does nothing.
    @MainActor
    static func testSyncNowRunsOnceAtATime() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        var busyWhileSyncing = false
        engine()?.whileSyncing = {
            busyWhileSyncing = controller.isSyncingNow
            // A second press while the first is still running.
            await controller.syncNow()
        }
        precondition(expectation { await controller.syncNow() })
        precondition(busyWhileSyncing && !controller.isSyncingNow)
        precondition(engine()?.syncsNow == 1, "a press while syncing is ignored")
    }

    /// Sync off means no talking to iCloud: audio downloads stop too.
    @MainActor
    static func testTurningOffStopsAudioDownloads() {
        let (controller, store, _, _) = make(enabled: true)
        var stops = 0
        controller.onEngineStop = { stops += 1 }
        controller.attach(store: store)
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: false) })
        precondition(stops == 1)
    }

    /// Runs an async call to completion on the main run loop.
    @MainActor
    static func expectation(_ body: @escaping @MainActor () async -> Void) -> Bool {
        var finished = false
        Task { @MainActor in
            await body()
            finished = true
        }
        let deadline = Date().addingTimeInterval(5)
        while !finished, Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return finished
    }

    @MainActor
    static func testReplacedStoreStartsOverWithFullUpload() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let first = engine()
        let replacement = FakeStore()
        replacement.ids = [UUID()]
        controller.attach(store: replacement)
        precondition(first?.stopped == [true], "the old store's sync position is forgotten")
        precondition(engine() !== first && engine()?.saves == replacement.ids, "the new store uploads everything")
    }

    @MainActor
    static func testUnreadyStoreDoesNotStartSync() {
        let (controller, store, engine, _) = make(enabled: true)
        store.isReadyForSync = false
        controller.attach(store: store)
        precondition(engine() == nil, "nothing is fetched into a store that can't save it")
        precondition(controller.isEnabled)
        precondition(controller.status == .paused(.historyUnavailable), "Settings says why sync isn't running")
    }

    /// Turning on makes the iCloud zone before sync starts, so the engine
    /// never meets a zone this Mac deleted earlier and mistakes it for
    /// another Mac's deletion.
    @MainActor
    static func testTurnOnCreatesTheZoneBeforeSyncing() {
        let log = CallLog()
        let (controller, store, engine, _) = make(log: log)
        controller.attach(store: store)
        var failure: NoteSyncTurnOnFailure? = .unreachable
        precondition(expectation { failure = await controller.turnOn() })
        precondition(failure == nil && controller.isEnabled)
        precondition(log.calls == ["createZone", "start"], "the zone exists before the first fetch")
        precondition(Set(engine()?.saves ?? []) == Set(store.ids))

        // A relaunch or a replaced store doesn't make the zone again.
        let relaunchLog = CallLog()
        let (relaunched, relaunchStore, _, _) = make(enabled: true, log: relaunchLog)
        relaunched.attach(store: relaunchStore)
        precondition(relaunchLog.calls == ["start"])
    }

    @MainActor
    static func testTurnOnStaysOffWhenICloudIsUnreachable() {
        let log = CallLog()
        log.zoneError = NoteSyncTurnOnFailure.unreachable
        let (controller, store, engine, defaults) = make(log: log)
        controller.attach(store: store)
        var failure: NoteSyncTurnOnFailure?
        precondition(expectation { failure = await controller.turnOn() })
        precondition(failure == .unreachable && !controller.isEnabled && !defaults.bool(forKey: NoteSyncController.enabledKey))
        precondition(engine() == nil && controller.status == .off, "nothing starts without the zone")

        // Signed out of iCloud says so instead of blaming the network, and
        // an unexpected error reads as unreachable.
        log.zoneError = NoteSyncTurnOnFailure.signedOut
        precondition(expectation { failure = await controller.turnOn() })
        precondition(failure == .signedOut)
        struct Unexpected: Error {}
        log.zoneError = Unexpected()
        precondition(expectation { failure = await controller.turnOn() })
        precondition(failure == .unreachable)
    }

    /// A store that can't save yet is checked before iCloud is contacted,
    /// so the status never sticks at "Checking iCloud…".
    @MainActor
    static func testTurnOnWaitsForAReadyStore() {
        let log = CallLog()
        let (controller, store, engine, _) = make(log: log)
        store.isReadyForSync = false
        controller.attach(store: store)
        var failure: NoteSyncTurnOnFailure?
        precondition(expectation { failure = await controller.turnOn() })
        precondition(failure == .notReady && !controller.isEnabled)
        precondition(log.calls.isEmpty && engine() == nil && controller.status == .off)
    }

    /// Why sync stopped stays on screen when turning it on again fails.
    @MainActor
    static func testTurnOnFailureKeepsWhySyncStopped() {
        let log = CallLog()
        let (controller, store, engine, _) = make(enabled: true, log: log)
        controller.attach(store: store)
        engine()?.coordinator?.handleZoneDeleted()
        precondition(controller.status == .paused(.deletedElsewhere) && !controller.isEnabled)
        log.zoneError = NoteSyncTurnOnFailure.unreachable
        precondition(expectation { _ = await controller.turnOn() })
        precondition(controller.status == .paused(.deletedElsewhere))
    }

    /// Lets work the controller put on the main queue run.
    @MainActor
    static func drainMainQueue() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    /// A fetched note the store couldn't save starts sync over once; if it
    /// fails again before sync was up to date, sync pauses instead of
    /// fetching everything over and over. Sync Now starts it again.
    @MainActor
    static func testStoreFailingAgainAfterStartingOverPauses() {
        let (controller, store, engine, defaults) = make(enabled: true)
        controller.attach(store: store)
        let first = engine()
        first?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        let second = engine()
        precondition(second !== first && first?.stopped == [true], "started over once")
        precondition(second?.saves == store.ids, "everything goes up again")
        second?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        precondition(engine() === second && second?.stopped == [true], "no third start")
        precondition(controller.status == .paused(.couldNotSaveHere) && controller.isEnabled)
        precondition(defaults.bool(forKey: NoteSyncController.needsFullStartKey), "a relaunch sends everything")
        // The earlier start over is long past; Sync Now counts as a new one.
        clock = clock.addingTimeInterval(NoteSyncController.startOverWindow * 2)
        precondition(expectation { await controller.syncNow() })
        let third = engine()
        precondition(third !== second && third?.saves == store.ids, "Sync Now starts over")
        precondition(defaults.bool(forKey: NoteSyncController.needsFullStartKey), "kept until a sync gets through")
        third?.coordinator?.handleFetchFinished(pending: 0)
        precondition(!defaults.bool(forKey: NoteSyncController.needsFullStartKey))
        third?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        precondition(controller.status == .paused(.couldNotSaveHere), "Sync Now counts as starting over")
    }

    /// Getting up to date doesn't allow another start over (the upload can
    /// finish before the fetch reaches the note that can't be saved); half
    /// an hour later, one is allowed again.
    @MainActor
    static func testStartingOverIsAllowedAgainAfterHalfAnHour() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        engine()?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        let second = engine()
        second?.coordinator?.handleFetchFinished(pending: 0)
        clock = clock.addingTimeInterval(NoteSyncController.startOverWindow - 1)
        second?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        precondition(engine() === second && controller.status == .paused(.couldNotSaveHere), "up to date isn't enough")
        precondition(expectation { await controller.syncNow() })
        let third = engine()
        clock = clock.addingTimeInterval(NoteSyncController.startOverWindow)
        third?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        precondition(engine() !== third, "half an hour later it starts over again")
    }

    /// Sync paused with its engine state dropped: changes made meanwhile
    /// weren't queued, so the next launch sends every note.
    @MainActor
    static func testRelaunchAfterAPauseUploadsEverything() {
        let (controller, store, engine, defaults) = make(enabled: true)
        defaults.set(true, forKey: NoteSyncController.needsFullStartKey)
        controller.attach(store: store)
        precondition(engine()?.saves == store.ids)
        precondition(defaults.bool(forKey: NoteSyncController.needsFullStartKey), "kept in case the app quits before the engine saves")
        engine()?.coordinator?.handleFetchFinished(pending: 0)
        precondition(!defaults.bool(forKey: NoteSyncController.needsFullStartKey))
    }

    /// History that can't be read mid-session pauses sync with a reason
    /// rather than leaving it stopped and saying "Up to date"; recovered
    /// history, attached as a new store, starts it again.
    @MainActor
    static func testHistoryLostMidSessionPausesUntilReplaced() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        engine()?.coordinator?.handleFetchFinished(pending: 0)
        let first = engine()
        store.isReadyForSync = false
        _ = first?.coordinator?.handleFetched([], deletions: [])
        drainMainQueue()
        precondition(first?.stopped == [true] && engine() === first, "no engine runs on it")
        precondition(controller.status == .paused(.historyUnavailable) && controller.isEnabled)
        let recovered = FakeStore()
        recovered.ids = [UUID()]
        controller.attach(store: recovered)
        precondition(engine() !== first && engine()?.saves == recovered.ids, "sync goes on with the recovered history")
    }

    @MainActor
    static func testSyncNowTriesFailedChangesAgain() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let id = store.ids[0]
        for _ in 0..<4 { engine()?.coordinator?.handleSendFailures([.other(noteID: id)]) }
        precondition(expectation { await controller.syncNow() })
        engine()?.coordinator?.handleFetchFinished(pending: 0)
        precondition(engine()?.saves == [id], "the given-up note goes up with Sync Now")
    }

    @MainActor static let leftKey = NoteSyncController.audioLeftInICloudKey

    @MainActor
    static func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "quill-sync-controller-tests-\(UUID().uuidString)")!
    }

    /// A controller as at launch, on `defaults`, whose leftover audio
    /// delete and account are `log`'s.
    @MainActor
    static func launch(_ defaults: UserDefaults, log: CallLog, engine: FakeEngine = FakeEngine()) -> NoteSyncController {
        NoteSyncController(
            defaults: defaults,
            unavailableReason: nil,
            createZone: { log.calls.append("createZone") },
            deleteLeftoverAudio: { @MainActor in
                log.calls.append("deleteAudioZone")
                while log.holdAudioDelete { await Task.yield() }
                log.calls.append("deleteAudioZone done")
                return log.leftoverResult
            },
            deleteAllWithoutEngine: { @MainActor in
                log.calls.append("deleteAllWithoutEngine")
                while log.holdAudioDelete { await Task.yield() }
                if let error = log.zoneError { throw error }
                return log.directAudioDeleted
            },
            removeEngineFiles: { log.calls.append("removeEngineFiles") },
            accountID: { @MainActor in log.account },
            makeEngine: { _ in
                log.enginesMade += 1
                return engine
            }
        )
    }

    /// Turn Off and Delete from iCloud deleted the notes but not their
    /// audio: Settings says so, and each launch deletes it again until it
    /// goes.
    @MainActor
    static func testAudioLeftInICloudIsDeletedAtLaunch() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        let engine = FakeEngine()
        engine.audioDeleteWorks = false
        let log = CallLog()
        let controller = launch(defaults, log: log, engine: engine)
        let store = FakeStore()
        controller.attach(store: store)
        var turnedOff = false
        precondition(expectation { turnedOff = await controller.turnOff(deleteFromICloud: true) })
        precondition(turnedOff && !controller.isEnabled, "sync turns off: the notes are gone")
        precondition(controller.audioLeftInICloud && defaults.stringArray(forKey: leftKey) == ["account-a"])

        log.leftoverResult = .failed
        let relaunched = launch(defaults, log: log)
        precondition(relaunched.audioLeftInICloud, "remembered across launches")
        precondition(expectation { await relaunched.deleteLeftoverAudio() })
        precondition(log.calls == ["deleteAudioZone", "deleteAudioZone done"] && relaunched.audioLeftInICloud)
        log.leftoverResult = .deleted
        let again = launch(defaults, log: log)
        precondition(expectation { await again.deleteLeftoverAudio() })
        precondition(!again.audioLeftInICloud && defaults.object(forKey: leftKey) == nil)
    }

    @MainActor
    static func testLeftoverAudioWaitsWhileSyncIsOn() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        defaults.set(["account-a"], forKey: leftKey)
        let log = CallLog()
        let controller = launch(defaults, log: log)
        precondition(expectation { await controller.deleteLeftoverAudio() })
        precondition(log.calls.isEmpty, "the zone sync is using isn't deleted")
    }

    /// Turning on while leftover audio is being deleted waits for that
    /// delete, so it can't remove the zone turning on makes; the audio
    /// still there is used again.
    @MainActor
    static func testTurnOnWaitsForTheLeftoverAudioDelete() {
        let defaults = freshDefaults()
        defaults.set(["account-a"], forKey: leftKey)
        let log = CallLog()
        log.leftoverResult = .failed
        log.holdAudioDelete = true
        let controller = launch(defaults, log: log)
        let store = FakeStore()
        controller.attach(store: store)
        Task { @MainActor in await controller.deleteLeftoverAudio() }
        drainMainQueue()
        var turnedOn = false
        Task { @MainActor in turnedOn = await controller.turnOn() == nil }
        drainMainQueue()
        precondition(log.calls == ["deleteAudioZone"], "turning on waits: \(log.calls)")
        log.holdAudioDelete = false
        precondition(expectation { while !turnedOn { await Task.yield() } })
        precondition(log.calls == ["deleteAudioZone", "deleteAudioZone done", "createZone"])
        precondition(controller.isEnabled && !controller.audioLeftInICloud, "the audio left is used again")
    }

    /// Another Mac turned sync on and uses the audio zone: it isn't
    /// deleted, and nothing is left to do.
    @MainActor
    static func testLeftoverAudioInUseAgainIsForgotten() {
        let defaults = freshDefaults()
        defaults.set(["account-a"], forKey: leftKey)
        let log = CallLog()
        log.leftoverResult = .inUse
        let controller = launch(defaults, log: log)
        precondition(expectation { await controller.deleteLeftoverAudio() })
        precondition(!controller.audioLeftInICloud && defaults.object(forKey: leftKey) == nil)
    }

    /// Only audio left in the signed-in account is deleted; audio left in
    /// another one waits. An entry whose account couldn't be read is left
    /// to the notes zone check, in whichever account is signed in.
    @MainActor
    static func testLeftoverAudioIsKeptPerAccount() {
        let defaults = freshDefaults()
        defaults.set(["account-a", "account-b"], forKey: leftKey)
        let log = CallLog()
        log.account = "account-b"
        precondition(expectation { await launch(defaults, log: log).deleteLeftoverAudio() })
        precondition(defaults.stringArray(forKey: leftKey) == ["account-a"], "only account-b's audio went")
        log.calls = []
        log.account = "account-c"
        precondition(expectation { await launch(defaults, log: log).deleteLeftoverAudio() })
        let elsewhere = launch(defaults, log: log)
        precondition(expectation { await elsewhere.deleteLeftoverAudio() })
        precondition(log.calls.isEmpty && defaults.stringArray(forKey: leftKey) == ["account-a"], "account-a's audio waits for it")
        precondition(elsewhere.audioLeftInICloud && elsewhere.audioLeftOnlyInOtherAccounts, "Settings says it waits for that account")
        log.account = nil
        let offline = launch(defaults, log: log)
        precondition(expectation { await offline.deleteLeftoverAudio() })
        precondition(log.calls.isEmpty, "nothing is deleted while the account can't be read")
        precondition(!offline.audioLeftOnlyInOtherAccounts, "an unreadable account isn't taken for another one")
        defaults.set(["", "account-a"], forKey: leftKey)
        log.account = "account-c"
        precondition(expectation { await launch(defaults, log: log).deleteLeftoverAudio() })
        precondition(defaults.stringArray(forKey: leftKey) == ["account-a"], "the unknown entry goes by the notes zone check")
    }

    /// Turning on in another account doesn't forget audio left in the
    /// first; turning on in that account reuses it. With the account
    /// unreadable, nothing is forgotten.
    @MainActor
    static func testTurnOnInAnotherAccountKeepsLeftoverAudio() {
        for (current, left) in [("account-b", ["account-a"]), ("account-a", []), (nil, ["account-a"])] as [(String?, [String])] {
            let defaults = freshDefaults()
            defaults.set(["account-a"], forKey: leftKey)
            let log = CallLog()
            log.account = current
            let controller = launch(defaults, log: log)
            let store = FakeStore()
            controller.attach(store: store)
            precondition(expectation { _ = await controller.turnOn() })
            precondition(controller.isEnabled && (defaults.stringArray(forKey: leftKey) ?? []) == left, "\(String(describing: current))")
        }
    }

    /// Audio left in account A, then Turn Off and Delete in account B also
    /// leaves audio: both are remembered, each for its own account.
    @MainActor
    static func testTurnOffInAnotherAccountKeepsTheFirstOnesAudio() {
        let defaults = freshDefaults()
        defaults.set(["account-a"], forKey: leftKey)
        let engine = FakeEngine()
        engine.audioDeleteWorks = false
        let log = CallLog()
        log.account = "account-b"
        let controller = launch(defaults, log: log, engine: engine)
        let store = FakeStore()
        controller.attach(store: store)
        precondition(expectation { await controller.deleteLeftoverAudio() })
        precondition(controller.audioLeftOnlyInOtherAccounts)
        precondition(expectation { _ = await controller.turnOn() })
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: true) })
        precondition(defaults.stringArray(forKey: leftKey) == ["account-a", "account-b"])
        precondition(!controller.audioLeftOnlyInOtherAccounts, "Settings says this account's audio couldn't be deleted")
    }

    @MainActor
    static func testUnreadableAccountAtTurnOffIsRecordedAsUnknown() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        let engine = FakeEngine()
        engine.audioDeleteWorks = false
        let log = CallLog()
        log.account = nil
        let controller = launch(defaults, log: log, engine: engine)
        let store = FakeStore()
        controller.attach(store: store)
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: true) })
        precondition(defaults.stringArray(forKey: leftKey) == [""] && controller.audioLeftInICloud)
    }

    /// Paused because note history can't be opened, so no engine runs:
    /// Turn Off and Delete from iCloud deletes the zones directly. The
    /// history can't be written, so its change tags are left.
    @MainActor
    static func testDeleteFromICloudWhileHistoryCantBeOpened() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        defaults.set("account-a", forKey: NoteSyncController.syncAccountKey)
        let log = CallLog()
        log.directAudioDeleted = false
        let controller = launch(defaults, log: log)
        let store = FakeStore()
        store.isReadyForSync = false
        controller.attach(store: store)
        precondition(controller.status == .paused(.historyUnavailable))
        var succeeded = false
        precondition(expectation { succeeded = await controller.turnOff(deleteFromICloud: true) })
        precondition(succeeded && !controller.isEnabled && controller.status == .off)
        precondition(log.calls == ["deleteAllWithoutEngine", "removeEngineFiles"], "the saved engine state goes too: \(log.calls)")
        precondition(!store.cleared && defaults.bool(forKey: NoteSyncController.clearTagsOnAttachKey))
        precondition(defaults.string(forKey: NoteSyncController.syncAccountKey) == nil, "forgotten once sync is off")
        precondition(defaults.stringArray(forKey: leftKey) == ["account-a"], "audio left is remembered as usual")
        // History that opens again forgets what pointed into iCloud.
        let recovered = FakeStore()
        controller.attach(store: recovered)
        precondition(recovered.cleared && !defaults.bool(forKey: NoteSyncController.clearTagsOnAttachKey))
    }

    /// Paused because notes couldn't be saved here: the zones go directly,
    /// and the store, which can be written, forgets its change tags.
    @MainActor
    static func testDeleteFromICloudWhilePausedForSaving() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        let log = CallLog()
        let engine = FakeEngine()
        let controller = launch(defaults, log: log, engine: engine)
        let store = FakeStore()
        controller.attach(store: store)
        drainMainQueue()
        precondition(defaults.string(forKey: NoteSyncController.syncAccountKey) == nil, "not while the engine may still report an account change")
        engine.coordinator?.handleFetchFinished(pending: 0)
        drainMainQueue()
        precondition(defaults.string(forKey: NoteSyncController.syncAccountKey) == "account-a", "learned once a sync got through")
        engine.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        engine.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        precondition(controller.status == .paused(.couldNotSaveHere))
        // Sync Now while the delete runs doesn't start an engine.
        let made = log.enginesMade
        log.holdAudioDelete = true
        var turnedOff = false
        Task { @MainActor in turnedOff = await controller.turnOff(deleteFromICloud: true) }
        drainMainQueue()
        precondition(expectation { await controller.syncNow() })
        precondition(log.enginesMade == made, "no engine starts during the delete")
        log.holdAudioDelete = false
        precondition(expectation { while !turnedOff { await Task.yield() } })
        precondition(log.calls == ["deleteAllWithoutEngine", "removeEngineFiles"] && !engine.deletedFromICloud && store.cleared)
        precondition(!controller.isEnabled)
    }

    @MainActor
    static func testFailedDeleteWhilePausedKeepsSyncOn() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        defaults.set("account-a", forKey: NoteSyncController.syncAccountKey)
        let log = CallLog()
        log.zoneError = URLError(.notConnectedToInternet)
        let controller = launch(defaults, log: log)
        let store = FakeStore()
        store.isReadyForSync = false
        controller.attach(store: store)
        var succeeded = true
        precondition(expectation { succeeded = await controller.turnOff(deleteFromICloud: true) })
        precondition(!succeeded && controller.isEnabled, "nothing was deleted, so sync stays on and says so")
    }

    /// With no engine, nothing hears an account change: Turn Off and Delete
    /// deletes only in the account sync runs in. In another account it
    /// deletes nothing and stops sync as for an account change; with the
    /// account unknown it deletes nothing and keeps sync on.
    @MainActor
    static func testDeleteWhilePausedOnlyInTheAccountSyncRunsIn() {
        for (synced, signedIn) in [("account-a", "account-b"), (nil, "account-a"), ("account-a", nil)] as [(String?, String?)] {
            let defaults = freshDefaults()
            defaults.set(true, forKey: NoteSyncController.enabledKey)
            defaults.set(synced, forKey: NoteSyncController.syncAccountKey)
            let log = CallLog()
            log.account = signedIn
            let controller = launch(defaults, log: log)
            let store = FakeStore()
            store.isReadyForSync = false
            controller.attach(store: store)
            var succeeded = false
            precondition(expectation { succeeded = await controller.turnOff(deleteFromICloud: true) })
            precondition(!log.calls.contains("deleteAllWithoutEngine"), "nothing is deleted: \(String(describing: synced)) \(String(describing: signedIn))")
            if synced != nil, signedIn != nil {
                precondition(!succeeded && !controller.isEnabled && controller.status == .paused(.accountChanged))
                precondition(controller.turnOffFailure == .anotherAccount, "the alert says nothing was deleted")
                precondition(log.calls == ["removeEngineFiles"], "the old account's engine state goes")
                precondition(defaults.bool(forKey: NoteSyncController.clearTagsOnAttachKey), "tags go once history opens")
            } else {
                precondition(!succeeded && controller.isEnabled)
                if synced == nil { precondition(controller.turnOffFailure == .accountUnknown, "the alert says why") }
            }
        }
    }

    /// Recovered history attached during a delete without an engine doesn't
    /// start sync then; if the delete fails, sync stays on and starts.
    @MainActor
    static func testFailedDeleteLetsAHeldBackStartGoAhead() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        defaults.set("account-a", forKey: NoteSyncController.syncAccountKey)
        let log = CallLog()
        log.zoneError = URLError(.notConnectedToInternet)
        log.holdAudioDelete = true
        let controller = launch(defaults, log: log)
        let unreadable = FakeStore()
        unreadable.isReadyForSync = false
        controller.attach(store: unreadable)
        var result: Bool?
        Task { @MainActor in result = await controller.turnOff(deleteFromICloud: true) }
        drainMainQueue()
        let recovered = FakeStore()
        controller.attach(store: recovered)
        precondition(log.enginesMade == 0, "held back while the delete runs")
        log.holdAudioDelete = false
        precondition(expectation { while result == nil { await Task.yield() } })
        precondition(result == false && controller.isEnabled && log.enginesMade == 1, "the delete failed, so sync goes on")
        precondition(controller.status != .paused(.historyUnavailable))
    }

    @MainActor
    static func testAudioOnlyInICloudCantBeCountedWithoutHistory() {
        let (controller, store, _, _) = make()
        store.isReadyForSync = false
        controller.attach(store: store)
        precondition(controller.notesWithAudioOnlyInICloud == nil, "the turn-off dialog says it can't check")
        precondition(controller.recordingsOnlyInICloud == nil)
        let (unattached, _, _, _) = make()
        precondition(unattached.notesWithAudioOnlyInICloud == 0, "not attached yet: nothing to warn about")
        precondition(unattached.recordingsOnlyInICloud == [], "not attached yet: nothing listed")
    }

    /// Settings reopened during a Turn Off and Delete: another press waits
    /// for the first one and gets its result, rather than stopping the
    /// engine mid-delete or reporting a failure.
    @MainActor
    static func testSecondTurnOffWaitsForTheFirst() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        var second: Bool?
        running?.whileDeleting = {
            Task { @MainActor in second = await controller.turnOff(deleteFromICloud: false) }
            try? await Task.sleep(nanoseconds: 50_000_000)
            precondition(running?.stopped.isEmpty == true && second == nil, "the second press waits for the delete")
        }
        var first: Bool?
        Task { @MainActor in first = await controller.turnOff(deleteFromICloud: true) }
        precondition(expectation { while first == nil || second == nil { await Task.yield() } })
        precondition(first == true && second == true && running?.stopped == [true] && !controller.isEnabled)
    }

    /// A start over asked for while the engine deletes from iCloud doesn't
    /// stop that engine mid-delete.
    @MainActor
    static func testEngineDeletingIsNotStartedOver() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        running?.whileDeleting = {
            running?.coordinator?.onNeedsFullRefetch?()
            try? await Task.sleep(nanoseconds: 50_000_000)
            precondition(running?.stopped.isEmpty == true, "the deleting engine keeps running")
        }
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: true) })
        precondition(running?.deletedFromICloud == true && running?.stopped == [true] && !controller.isEnabled)
    }

    /// A start over the coordinator asked for while the engine deleted from
    /// iCloud happens once the delete fails and sync stays on.
    @MainActor
    static func testStartOverAskedDuringAFailedDeleteHappensAfter() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        running?.deleteError = URLError(.notConnectedToInternet)
        running?.whileDeleting = {
            running?.coordinator?.onNeedsFullRefetch?()
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        var succeeded = true
        precondition(expectation { succeeded = await controller.turnOff(deleteFromICloud: true) })
        precondition(!succeeded && controller.isEnabled)
        precondition(engine() !== running && engine()?.saves == store.ids, "started over after the failed delete")
    }

    /// A plain Turn Off pressed during a Turn Off and Delete that then
    /// fails still turns sync off, as asked.
    @MainActor
    static func testPlainTurnOffAfterAFailedDeleteStillTurnsOff() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        running?.deleteError = URLError(.notConnectedToInternet)
        var second: Bool?
        running?.whileDeleting = {
            Task { @MainActor in second = await controller.turnOff(deleteFromICloud: false) }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        var first: Bool?
        Task { @MainActor in first = await controller.turnOff(deleteFromICloud: true) }
        precondition(expectation { while first == nil || second == nil { await Task.yield() } })
        precondition(first == false && second == true && !controller.isEnabled && controller.status == .off)
    }

    /// The account changes while the engine deletes: sync is off, and the
    /// alert says sync stopped rather than pointing at the network.
    @MainActor
    static func testAccountChangeDuringADeleteSaysSyncStopped() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        running?.deleteError = CancellationError()
        running?.whileDeleting = {
            running?.coordinator?.onStatusChange?(.paused(.accountChanged))
            running?.coordinator?.onNeedsFullRefetch?()
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        var succeeded = true
        precondition(expectation { succeeded = await controller.turnOff(deleteFromICloud: true) })
        precondition(!succeeded && controller.turnOffFailure == .syncStopped)
        drainMainQueue()
        precondition(!controller.isEnabled && engine() === running, "no held-back start runs once sync is off")
    }

    /// A start over held back during a failed delete goes through the same
    /// guard as any start over: a second one within half an hour pauses.
    @MainActor
    static func testHeldBackStartOverKeepsItsLoopGuard() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        engine()?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        let running = engine()
        running?.deleteError = URLError(.notConnectedToInternet)
        running?.whileDeleting = {
            running?.coordinator?.onNeedsFullRefetch?()
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: true) })
        precondition(controller.isEnabled && controller.status == .paused(.couldNotSaveHere))
    }

    @MainActor
    static func testOfflineDeleteWithoutEngineSaysSo() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        defaults.set("account-a", forKey: NoteSyncController.syncAccountKey)
        let log = CallLog()
        log.account = nil
        let controller = launch(defaults, log: log)
        let store = FakeStore()
        store.isReadyForSync = false
        controller.attach(store: store)
        var succeeded = true
        precondition(expectation { succeeded = await controller.turnOff(deleteFromICloud: true) })
        precondition(!succeeded && controller.turnOffFailure == .unreachable, "the account can't be read: offline")
    }

    @MainActor
    static func testTurnOnClearsTagsLeftFromADelete() {
        let (controller, store, _, defaults) = make()
        controller.attach(store: store)
        defaults.set(true, forKey: NoteSyncController.clearTagsOnAttachKey)
        precondition(expectation { _ = await controller.turnOn() })
        precondition(store.cleared && !defaults.bool(forKey: NoteSyncController.clearTagsOnAttachKey))
    }

    @MainActor
    static func testEngineDeleteHoldsRetries() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        var held = false
        running?.whileDeleting = { held = running?.coordinator?.isHoldingRetries == true }
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: true) })
        precondition(held, "the coordinator held its retries during the delete")
    }

    @MainActor
    static func testUndoneDeleteLetsRetriesGoAndSyncs() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        running?.deleteError = URLError(.notConnectedToInternet)
        running?.whileDeleting = {
            // The delete's own send finishes while retries are held.
            running?.coordinator?.handleFetchFinished(pending: 0)
        }
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: true) })
        precondition(running?.coordinator?.isHoldingRetries == false, "retries go again")
        if case .upToDate = controller.status {} else {
            preconditionFailure("the sync skipped during the delete settles the status: \(controller.status)")
        }
    }


    /// Once sync is up to date, iCloud is searched for audio nothing uses,
    /// at most once a day.
    @MainActor
    static func testLeftoverAudioIsLookedForOnceADay() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let coordinator = engine()?.coordinator
        coordinator?.handleFetchFinished(pending: 0)
        precondition(expectation { await coordinator?.lastAudioCheck?.value })
        precondition(engine()?.partListings == 1)
        coordinator?.handleSendFailures([.network(noteID: UUID())])
        coordinator?.handleNetworkChange(isOnline: true)
        coordinator?.handleFetchFinished(pending: 0)
        precondition(expectation { await coordinator?.lastAudioCheck?.value })
        precondition(engine()?.partListings == 1, "not again the same day")
        clock = clock.addingTimeInterval(NoteSyncController.leftoverScanInterval)
        coordinator?.handleSendFailures([.network(noteID: UUID())])
        coordinator?.handleNetworkChange(isOnline: true)
        coordinator?.handleFetchFinished(pending: 0)
        precondition(expectation { await coordinator?.lastAudioCheck?.value })
        precondition(engine()?.partListings == 2, "the next day")
    }

    @MainActor
    static func testFailedLeftoverSearchIsTriedAtTheNextSync() {
        let (controller, store, engine, defaults) = make(enabled: true)
        controller.attach(store: store)
        let running = engine()
        let coordinator = running?.coordinator
        func syncUpToDate() {
            coordinator?.handleSendFailures([.network(noteID: UUID())])
            coordinator?.handleNetworkChange(isOnline: true)
            coordinator?.handleFetchFinished(pending: 0)
            precondition(expectation { await coordinator?.lastAudioCheck?.value })
        }
        running?.partListingError = URLError(.notConnectedToInternet)
        coordinator?.handleFetchFinished(pending: 0)
        precondition(expectation { await coordinator?.lastAudioCheck?.value })
        running?.partListingError = nil
        syncUpToDate()
        precondition(running?.partListings == 1, "not at every sync after a failure")
        clock = clock.addingTimeInterval(60 * 60)
        syncUpToDate()
        precondition(running?.partListings == 2, "an hour later")
        clock = clock.addingTimeInterval(60 * 60)
        syncUpToDate()
        precondition(running?.partListings == 2, "then a day after it got through")
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: false) })
        precondition(defaults.object(forKey: NoteSyncController.lastLeftoverScanKey) == nil, "forgotten when sync turns off")
    }

    /// Notes that couldn't sync may include one whose iCloud copy didn't
    /// merge here: only a sync that is fully up to date searches.
    @MainActor
    static func testNoLeftoverSearchWhileNotesFailToSync() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        let coordinator = engine()?.coordinator
        for _ in 0..<4 { coordinator?.handleSendFailures([.other(noteID: store.ids[0])]) }
        coordinator?.handleFetchFinished(pending: 0)
        precondition(controller.status == .paused(.notesFailed(count: 1, willRetry: false)))
        precondition(expectation { await coordinator?.lastAudioCheck?.value })
        precondition(engine()?.partListings == 0)
    }

    @MainActor
    static func testLeftoverSearchDateAheadOfTheClockDoesNotHoldItOff() {
        let (controller, store, engine, defaults) = make(enabled: true)
        defaults.set(clock.addingTimeInterval(90 * 24 * 3600), forKey: NoteSyncController.lastLeftoverScanKey)
        controller.attach(store: store)
        let coordinator = engine()?.coordinator
        coordinator?.handleFetchFinished(pending: 0)
        precondition(expectation { await coordinator?.lastAudioCheck?.value })
        precondition(engine()?.partListings == 1, "the clock was set back")
    }

    /// Note changes that failed are kept across a relaunch and sent again;
    /// a full upload or turning sync off forgets them.
    @MainActor
    static func testFailedChangesOutliveARelaunch() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        let store = FakeStore()
        store.ids = [UUID()]
        var saved: NoteSyncFailedChanges? = NoteSyncFailedChanges(saves: [store.ids[0]])
        var engines: [FakeEngine] = []
        let controller = NoteSyncController(
            defaults: defaults,
            unavailableReason: nil,
            createZone: {},
            loadFailedChanges: { saved },
            saveFailedChanges: { saved = $0; return true },
            makeEngine: { _ in
                let engine = FakeEngine()
                engines.append(engine)
                return engine
            }
        )
        controller.attach(store: store)
        precondition(engines.last?.saves == store.ids, "sent again at launch")
        precondition(saved == NoteSyncFailedChanges(saves: Set(store.ids)), "kept until iCloud confirms it")
        engines.last?.coordinator?.handleSaved(id: store.ids[0], systemFields: Data([1]))
        engines.last?.coordinator?.handleFetchFinished(pending: 0)
        precondition(saved == nil, "confirmed")
        engines.last?.coordinator?.handleSendFailures([.other(noteID: store.ids[0])])
        precondition(saved == NoteSyncFailedChanges(saves: Set(store.ids)), "a new failure is remembered")
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: false) })
        precondition(saved == nil, "forgotten when sync turns off")
    }

    /// Turning on starts a new sync, maybe in another account: changes an
    /// earlier one left on disk (a removal that failed) aren't sent.
    @MainActor
    static func testTurningOnDropsChangesLeftFromAnEarlierSync() {
        let store = FakeStore()
        store.ids = [UUID()]
        let gone = UUID()
        var saved: NoteSyncFailedChanges? = NoteSyncFailedChanges(deletes: [gone])
        var engines: [FakeEngine] = []
        let controller = NoteSyncController(
            defaults: freshDefaults(),
            unavailableReason: nil,
            createZone: {},
            loadFailedChanges: { saved },
            saveFailedChanges: { saved = $0; return true },
            makeEngine: { _ in
                let engine = FakeEngine()
                engines.append(engine)
                return engine
            }
        )
        controller.attach(store: store)
        precondition(expectation { _ = await controller.turnOn() })
        precondition(engines.last?.deletes.isEmpty == true && saved == nil, "\(String(describing: engines.last?.deletes))")
    }

    /// A full upload sends every note again, but a kept delete is still owed.
    @MainActor
    static func testFullUploadStillSendsKeptDeletes() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        defaults.set(true, forKey: NoteSyncController.needsFullStartKey)
        let store = FakeStore()
        store.ids = [UUID()]
        let gone = UUID()
        var saved: NoteSyncFailedChanges? = NoteSyncFailedChanges(saves: [store.ids[0]], deletes: [gone])
        var engines: [FakeEngine] = []
        let controller = NoteSyncController(
            defaults: defaults,
            unavailableReason: nil,
            createZone: {},
            loadFailedChanges: { saved },
            saveFailedChanges: { saved = $0; return true },
            makeEngine: { _ in
                let engine = FakeEngine()
                engines.append(engine)
                return engine
            }
        )
        controller.attach(store: store)
        precondition(engines.last?.deletes == [gone], "the delete is still owed")
        precondition(saved == NoteSyncFailedChanges(deletes: [gone]), "the saves go with the full upload: \(String(describing: saved))")
    }

    /// Starting over drops the engine's saved state; deletes waiting in it
    /// (failed offline, say) are kept and sent by the new engine.
    @MainActor
    static func testStartingOverKeepsDeletesWaitingInTheEngine() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        let store = FakeStore()
        store.ids = [UUID()]
        var saved: NoteSyncFailedChanges?
        var engines: [FakeEngine] = []
        let controller = NoteSyncController(
            defaults: defaults,
            unavailableReason: nil,
            createZone: {},
            loadFailedChanges: { saved },
            saveFailedChanges: { saved = $0; return true },
            makeEngine: { _ in
                let engine = FakeEngine()
                engines.append(engine)
                return engine
            }
        )
        controller.attach(store: store)
        let gone = UUID()
        engines.last?.deletes = [gone]
        engines.last?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        precondition(engines.count == 2 && engines.last?.deletes == [gone], "sent by the new engine")
        precondition(saved == NoteSyncFailedChanges(deletes: [gone]), "kept until confirmed: \(String(describing: saved))")
    }

    /// A synced note with a marker, for confirming its audio.
    @MainActor
    static func markedNote(_ store: FakeStore) -> (UUID, [NoteAudioPartID]) {
        let id = store.ids[0]
        let sha = String(repeating: "cd", count: 32)
        store.manifests[id] = NoteAudioManifest(sha256: sha, bytes: 10, partSize: 50_000_000, parts: 1)
        return (id, NoteAudioPartID.parts(of: id, sha256: sha, count: 1))
    }

    /// The fetch that starts Download, Then Delete gives up after its time
    /// limit, so a stalled fetch can't hold the run and the switches.
    @MainActor
    static func testAStalledFetchGivesUpAfterItsTimeLimit() {
        let (controller, store, engine, _) = make(enabled: true)
        controller.attach(store: store)
        var fetched: Bool?
        precondition(expectation { fetched = await controller.fetchChangesAndWait(timeLimit: 5) })
        precondition(fetched == true, "a fetch that finishes in time is its own answer")

        engine()?.fetchStalls = true
        precondition(expectation { fetched = await controller.fetchChangesAndWait(timeLimit: 0.05) })
        precondition(fetched == false, "out of time counts as failed")
        engine()?.fetchStalls = false
    }

    @MainActor
    static func testConfirmingAudioAsksICloudWhileSyncRuns() {
        let (controller, store, engine, _) = make(enabled: true)
        let (id, parts) = markedNote(store)
        controller.attach(store: store)
        engine()?.audioInICloud = Set(parts)
        engine()?.markersInICloud[id] = store.manifests[id]
        precondition(controller.canConfirmAudioInICloud)
        var confirmed: Set<UUID>? = []
        precondition(expectation { confirmed = await controller.confirmAudioInICloud([id]) })
        precondition(confirmed == [id] && engine()?.audioLookups == 1)
    }

    @MainActor
    static func testConfirmingAudioAsksNothingWhileSyncIsOff() {
        let (controller, store, engine, _) = make()
        let (id, _) = markedNote(store)
        controller.attach(store: store)
        precondition(!controller.canConfirmAudioInICloud)
        var confirmed: Set<UUID>? = [id]
        precondition(expectation { confirmed = await controller.confirmAudioInICloud([id]) })
        precondition(confirmed == nil && engine() == nil)
    }

    /// Every pause, including ones where iCloud could still answer, asks
    /// nothing.
    @MainActor
    static func testConfirmingAudioAsksNothingWhilePaused() {
        let pauses: [(String, @MainActor (NoteSyncCoordinator?, FakeStore) -> Void)] = [
            ("offline", { coordinator, _ in coordinator?.handleAudioSendFailures([.network]) }),
            ("storage full", { coordinator, store in
                let part = NoteAudioPartID.parts(of: store.ids[1], sha256: String(repeating: "ef", count: 32), count: 1)[0]
                coordinator?.handleAudioSendFailures([.quotaExceeded(part)])
            }),
            ("account", { coordinator, _ in coordinator?.handleAudioSendFailures([.accountNeedsAttention]) }),
            ("notes failed", { coordinator, store in
                for _ in 0..<4 { coordinator?.handleSendFailures([.other(noteID: store.ids[1])]) }
                coordinator?.handleFetchFinished(pending: 0)
            }),
            ("deleted elsewhere", { coordinator, _ in coordinator?.handleZoneDeleted() }),
            ("account changed", { coordinator, _ in coordinator?.handleAccountChange(signedOut: false) }),
            ("signed out", { coordinator, _ in coordinator?.handleAccountChange(signedOut: true) }),
        ]
        for (name, pause) in pauses {
            let (controller, store, engine, _) = make(enabled: true)
            let (id, parts) = markedNote(store)
            controller.attach(store: store)
            let running = engine()
            running?.audioInICloud = Set(parts)
            running?.markersInICloud[id] = store.manifests[id]
            pause(running?.coordinator, store)
            guard case .paused = controller.status else { preconditionFailure("\(name): \(controller.status)") }
            precondition(!controller.canConfirmAudioInICloud, name)
            var confirmed: Set<UUID>? = [id]
            precondition(expectation { confirmed = await controller.confirmAudioInICloud([id]) })
            precondition(confirmed == nil && running?.audioLookups == 0, name)
        }

        // Paused with no engine: history that can't be opened, and notes
        // that couldn't be saved here.
        let (unready, unreadyStore, _, _) = make(enabled: true)
        unreadyStore.isReadyForSync = false
        unready.attach(store: unreadyStore)
        precondition(unready.status == .paused(.historyUnavailable) && !unready.canConfirmAudioInICloud)
        let (failing, failingStore, failingEngine, _) = make(enabled: true)
        failing.attach(store: failingStore)
        failingEngine()?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        failingEngine()?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        precondition(failing.status == .paused(.couldNotSaveHere) && !failing.canConfirmAudioInICloud)
        var confirmed: Set<UUID>? = [failingStore.ids[0]]
        precondition(expectation { confirmed = await failing.confirmAudioInICloud([failingStore.ids[0]]) })
        precondition(confirmed == nil)
    }

    @MainActor
    static func testConfirmingAudioAsksNothingWhileDeletingFromICloud() {
        let (controller, store, engine, _) = make(enabled: true)
        let (id, parts) = markedNote(store)
        controller.attach(store: store)
        let running = engine()
        running?.audioInICloud = Set(parts)
        running?.markersInICloud[id] = store.manifests[id]
        var canConfirm = true
        var confirmed: Set<UUID>? = [id]
        running?.whileDeleting = {
            canConfirm = controller.canConfirmAudioInICloud
            confirmed = await controller.confirmAudioInICloud([id])
        }
        precondition(expectation { _ = await controller.turnOff(deleteFromICloud: true) })
        precondition(!canConfirm && confirmed == nil && running?.audioLookups == 0)
    }

    /// Sync pausing, turning off, or its engine being replaced while iCloud
    /// answers: nothing is confirmed on that answer.
    @MainActor
    static func testConfirmingAudioConfirmsNothingWhenSyncChangesWhileWaiting() {
        let changes: [(String, @MainActor (NoteSyncController, FakeEngine?) async -> Void)] = [
            ("paused", { _, running in running?.coordinator?.handleAudioSendFailures([.network]) }),
            ("turned off", { controller, _ in _ = await controller.turnOff(deleteFromICloud: false) }),
            ("replaced", { controller, _ in
                let replacement = FakeStore()
                replacement.ids = [UUID()]
                controller.attach(store: replacement)
            }),
        ]
        for (name, change) in changes {
            let (controller, store, engine, _) = make(enabled: true)
            let (id, parts) = markedNote(store)
            controller.attach(store: store)
            let running = engine()
            running?.audioInICloud = Set(parts)
            running?.markersInICloud[id] = store.manifests[id]
            running?.whileLookingUpAudio = { await change(controller, running) }
            var confirmed: Set<UUID>? = [id]
            precondition(expectation { confirmed = await controller.confirmAudioInICloud([id]) })
            precondition(running?.audioLookups == 1 && confirmed == nil, name)
        }
    }

    // MARK: - Asking iCloud before Download, Then Delete deletes (#839)

    /// Sync on in "account-a", with recordings in `dir` and the test's own
    /// engine; the store starts with no notes.
    @MainActor
    static func makeDeleteCheck(_ dir: URL, log: CallLog = CallLog()) -> (NoteSyncController, FakeStore, FakeEngine) {
        let defaults = UserDefaults(suiteName: "quill-sync-delete-check-\(UUID().uuidString)")!
        defaults.set(true, forKey: NoteSyncController.enabledKey)
        defaults.set("account-a", forKey: NoteSyncController.syncAccountKey)
        clock = Date(timeIntervalSince1970: 1_800_000_000)
        let engine = FakeEngine()
        let controller = NoteSyncController(
            defaults: defaults,
            unavailableReason: nil,
            createZone: {},
            accountID: { @MainActor in log.account },
            localAudioURL: { name in
                let url = dir.appendingPathComponent(name)
                return FileManager.default.fileExists(atPath: url.path) ? url : nil
            },
            now: { clock },
            makeEngine: { _ in engine }
        )
        let store = FakeStore()
        controller.attach(store: store)
        return (controller, store, engine)
    }

    static func checkDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("quill-delete-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func checkMarker(_ fill: String, bytes: Int64 = 4_000) -> NoteAudioManifest {
        NoteAudioManifest(sha256: String(repeating: fill, count: 32), bytes: bytes, partSize: 50_000_000, parts: 1)
    }

    static func checkRecord(
        _ id: UUID,
        file: String?,
        marker: NoteAudioManifest? = nil,
        deletedAt: Date? = nil,
        schemaVersion: Int? = nil
    ) -> NoteSyncRecord {
        var fields: [String: NoteSyncValue] = [NoteSyncField.rawTranscript.rawValue: .string("Invented note")]
        if let file { fields[NoteSyncField.audioFileName.rawValue] = .string(file) }
        if let marker { fields[NoteSyncField.audioManifest.rawValue] = .data(marker.encoded()) }
        if let schemaVersion { fields[NoteSyncRecord.schemaVersionKey] = .int(schemaVersion) }
        return NoteSyncRecord(noteID: id, fields: fields, clock: NoteFieldClock(stamps: [:]), deletedAt: deletedAt)
    }

    static func found(_ record: NoteSyncRecord) throws -> NoteCloudCopy {
        .found(NoteSyncFetched(noteID: record.noteID, payload: try NoteSyncPayload.encode(record), systemFields: Data()))
    }

    @MainActor
    static func partsInICloud(_ id: UUID, _ marker: NoteAudioManifest) -> [NoteAudioPartInICloud] {
        NoteAudioPartID.parts(of: id, sha256: marker.sha256, count: marker.parts).map {
            NoteAudioPartInICloud(part: $0, saved: clock)
        }
    }

    /// Puts a note on this Mac, with its recording file when `bytes` is set.
    @MainActor
    static func addNote(_ store: FakeStore, dir: URL, file: String, marker: NoteAudioManifest?, bytes: Int?) throws -> UUID {
        let id = UUID()
        store.ids.append(id)
        store.records[id] = checkRecord(id, file: file)
        store.manifests[id] = marker
        if let bytes { try Data(count: bytes).write(to: dir.appendingPathComponent(file)) }
        return id
    }

    @MainActor
    static func runDeleteCheck(_ controller: NoteSyncController) -> NoteAudioICloudDeleteCheck.Verdict? {
        var verdict: NoteAudioICloudDeleteCheck.Verdict?
        precondition(expectation { verdict = await controller.checkRecordingsInICloudBeforeDelete() })
        return verdict
    }

    /// Every listed recording is on this Mac: no note is read.
    @MainActor
    static func testEveryRecordingHereIsSafeWithoutReadingNotes() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let first = checkMarker("a1"), second = checkMarker("b2")
        let a = try addNote(store, dir: dir, file: "a.wav", marker: first, bytes: 10)
        let b = try addNote(store, dir: dir, file: "b.wav", marker: second, bytes: 10)
        engine.allParts = partsInICloud(a, first) + partsInICloud(b, second)
        engine.partListings = 0
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .safeToDelete, "\(String(describing: verdict))")
        precondition(engine.copyRequests.isEmpty && engine.partListings == 1)
    }

    /// The check changes no marker or upload key itself.
    @MainActor
    static func testTheCheckWritesNoMarkerItself() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let first = checkMarker("a1"), second = checkMarker("b2")
        let a = try addNote(store, dir: dir, file: "a.wav", marker: first, bytes: 10)
        let b = try addNote(store, dir: dir, file: "b.wav", marker: second, bytes: 10)
        engine.allParts = partsInICloud(a, first) + partsInICloud(b, second)
        let manifests = store.manifests
        let keys = store.ids.map { store.audioUploadKey(id: $0) }
        let records = store.records
        precondition(runDeleteCheck(controller) == .safeToDelete)
        precondition(store.manifests == manifests && store.ids.map { store.audioUploadKey(id: $0) } == keys)
        precondition(store.records == records)
        precondition(store.audioWrites.isEmpty)

        // A run that merges a record: only the merged note's marker changes,
        // as the merge sets it, and no upload key is written.
        let third = checkMarker("c3")
        let c = try addNote(store, dir: dir, file: "c.wav", marker: nil, bytes: nil)
        engine.allParts += partsInICloud(c, third)
        engine.copies[c] = try found(checkRecord(c, file: "c.wav", marker: third))
        let before = store.manifests
        let keysBefore = store.uploadKeys
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .download([c]), "\(String(describing: verdict))")
        var expected = before
        expected[c] = third
        precondition(store.manifests == expected, "only the merged note's marker changed")
        precondition(store.uploadKeys == keysBefore && store.audioWrites.isEmpty, "no marker or upload key written")
    }

    /// A marker this Mac never fetched is merged, and its recording is then
    /// listed as only in iCloud, with the file name it had.
    @MainActor
    static func testAMarkerThisMacNeverFetchedIsMergedAndListed() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let marker = checkMarker("c3")
        let id = try addNote(store, dir: dir, file: "x.wav", marker: nil, bytes: nil)
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "x.wav", marker: marker))
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .download([id]), "\(String(describing: verdict))")
        precondition(engine.copyRequests == [[id]])
        precondition(store.audioManifest(id: id) == marker)
        precondition(controller.recordingsOnlyInICloud?.contains(NoteAudioOnlyInICloud(id: id, bytes: Int64(marker.bytes))) == true)
        precondition(store.syncRecord(id: id)?.fields[NoteSyncField.audioFileName.rawValue] == .string("x.wav"))
    }

    /// A note that doesn't sync now (still transcribing, or with unrecovered
    /// pieces) whose recording is only in iCloud: the check names it, so it
    /// must be listed for Download, Then Delete to download it (#843).
    @MainActor
    static func testANoteThatDoesNotSyncIsListedForDownload() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let marker = checkMarker("e5")
        let id = UUID()
        store.records[id] = checkRecord(id, file: "u.wav")
        store.manifests[id] = marker
        precondition(!store.isSyncable(id: id) && store.noteExists(id: id) == true)
        engine.allParts = partsInICloud(id, marker)
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .download([id]), "\(String(describing: verdict))")
        precondition(
            controller.recordingsOnlyInICloud == [NoteAudioOnlyInICloud(id: id, bytes: Int64(marker.bytes))],
            "listed, so the download loop can fetch it"
        )
        precondition(controller.notesWithAudioOnlyInICloud == 1, "the turn-off confirmation counts it")
        precondition(controller.uploadAudioByteCount == 0)
    }

    @MainActor
    static func testANoteThisMacNeverSawIsImported() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        var changed: [UUID] = []
        controller.onRemoteChange = { changed += $0.changed }
        let marker = checkMarker("d4")
        let id = UUID()
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "new.wav", marker: marker))
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .download([id]), "\(String(describing: verdict))")
        precondition(store.ids.contains(id) && store.audioManifest(id: id) == marker)
        precondition(changed.contains(id))
    }

    /// A note in Recently Deleted on another device comes in deleted, and
    /// its recording is still downloaded.
    @MainActor
    static func testARecentlyDeletedNoteElsewhereIsImportedAsDeleted() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let marker = checkMarker("e5")
        let id = UUID()
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "gone.wav", marker: marker, deletedAt: clock))
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .download([id]), "\(String(describing: verdict))")
        precondition(store.syncRecord(id: id)?.deletedAt != nil, "still deleted")
    }

    /// A note this Mac deleted for good, whose delete hasn't gone up, isn't
    /// read, so iCloud's copy can't bring it back.
    @MainActor
    static func testAPurgedNoteWaitingToBeDeletedIsNotBroughtBack() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let marker = checkMarker("f6")
        let id = UUID()
        engine.deletes = [id]
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "purged.wav", marker: marker))
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .safeToDelete, "\(String(describing: verdict))")
        precondition(!engine.copyRequests.contains { $0.contains(id) })
        precondition(store.syncRecord(id: id) == nil)
    }

    /// Parts with no note in iCloud (left over) and parts of a note whose
    /// marker isn't saved yet (still uploading) hold nothing to keep.
    @MainActor
    static func testLeftoverAndUploadingPartsDontBlock() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let leftover = UUID()
        let uploading = try addNote(store, dir: dir, file: "up.wav", marker: nil, bytes: nil)
        engine.allParts = partsInICloud(leftover, checkMarker("a7")) + partsInICloud(uploading, checkMarker("b8"))
        engine.copies[leftover] = .noNote
        engine.copies[uploading] = try found(checkRecord(uploading, file: "up.wav"))
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .safeToDelete, "\(String(describing: verdict))")
        precondition(engine.copyRequests == [[leftover, uploading]])
    }

    @MainActor
    static func testAFailedListingCantBeSure() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        var changes = 0
        controller.onRemoteChange = { _ in changes += 1 }
        let marker = checkMarker("c9")
        let id = UUID()
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "n.wav", marker: marker))
        engine.partListingError = URLError(.notConnectedToInternet)
        precondition(runDeleteCheck(controller) == .cannotBeSure)
        precondition(engine.copyRequests.isEmpty && store.ids.isEmpty && changes == 0)
    }

    @MainActor
    static func testAFailedNoteReadCantBeSure() throws {
        let cases: [(String, @MainActor (FakeEngine, UUID) -> Void)] = [
            ("the read failed", { engine, _ in engine.copiesError = URLError(.timedOut) }),
            ("this note failed", { engine, id in engine.copies[id] = .failed }),
            ("no answer", { _, _ in }),
        ]
        for (name, setUp) in cases {
            let dir = try checkDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (controller, _, engine) = makeDeleteCheck(dir)
            let id = UUID()
            engine.allParts = partsInICloud(id, checkMarker("da"))
            setUp(engine, id)
            precondition(runDeleteCheck(controller) == .cannotBeSure, name)
            precondition(engine.copyRequests == [[id]], name)
        }
    }

    /// A record from a newer build decides nothing; the note here keeps
    /// its file name and stays without a marker.
    @MainActor
    static func testARecordThatCantBeReadCantBeSure() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let id = try addNote(store, dir: dir, file: "x.wav", marker: nil, bytes: nil)
        engine.allParts = partsInICloud(id, checkMarker("eb"))
        engine.copies[id] = try found(checkRecord(id, file: "x.wav", schemaVersion: NoteSyncRecord.schemaVersion + 1))
        precondition(runDeleteCheck(controller) == .cannotBeSure)
        precondition(store.audioManifest(id: id) == nil)
        precondition(store.syncRecord(id: id)?.fields[NoteSyncField.audioFileName.rawValue] == .string("x.wav"))
    }

    /// iCloud holding no such note counts only in the account sync runs in.
    @MainActor
    static func testNoNoteInAnotherAccountCantBeSure() throws {
        for account in ["account-b", nil] as [String?] {
            let dir = try checkDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let log = CallLog()
            let (controller, _, engine) = makeDeleteCheck(dir, log: log)
            log.account = account
            let id = UUID()
            engine.allParts = partsInICloud(id, checkMarker("fc"))
            engine.copies[id] = .noNote
            precondition(runDeleteCheck(controller) == .cannotBeSure, "\(String(describing: account))")
        }
    }

    @MainActor
    static func testCheckingWithoutAnEngineOrWhileTurningOffCantBeSure() throws {
        // Sync off.
        let (off, offStore, offEngine, _) = make()
        off.attach(store: offStore)
        precondition(runDeleteCheck(off) == .cannotBeSure && offEngine() == nil)

        // Note history can't be read.
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (unready, unreadyStore, unreadyEngine) = makeDeleteCheck(dir)
        unreadyStore.isReadyForSync = false
        unreadyEngine.partListings = 0
        precondition(runDeleteCheck(unready) == .cannotBeSure && unreadyEngine.partListings == 0)

        // Turned off while iCloud is asked.
        let (controller, _, engine) = makeDeleteCheck(dir)
        let id = UUID()
        let marker = checkMarker("0d")
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "n.wav", marker: marker))
        engine.whileLookingUpAudio = { _ = await controller.turnOff(deleteFromICloud: false) }
        precondition(runDeleteCheck(controller) == .cannotBeSure)
        precondition(engine.copyRequests.isEmpty && !controller.isEnabled)
    }

    /// A record from a newer build carrying a marker decides nothing, even
    /// once merged: the check can't be sure.
    @MainActor
    static func testANewerRecordWithAMarkerCantBeSure() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let marker = checkMarker("1e")
        let id = try addNote(store, dir: dir, file: "x.wav", marker: nil, bytes: nil)
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "x.wav", marker: marker, schemaVersion: NoteSyncRecord.schemaVersion + 1))
        let verdict = runDeleteCheck(controller)
        precondition(verdict == .cannotBeSure, "\(String(describing: verdict))")
    }

    /// A note purged here while iCloud was being read doesn't come back,
    /// and its recording counts as being deleted here.
    @MainActor
    static func testANoteDeletedHereDuringTheReadIsNotBroughtBack() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        var changed: [UUID] = []
        controller.onRemoteChange = { changed += $0.changed }
        let marker = checkMarker("2f")
        let id = UUID()
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "purged.wav", marker: marker))
        engine.whileReadingNotes = { engine.deletes = [id] }
        let verdict = runDeleteCheck(controller)
        precondition(engine.copyRequests == [[id]])
        precondition(store.syncRecord(id: id) == nil && !changed.contains(id), "not brought back")
        precondition(verdict == .safeToDelete, "\(String(describing: verdict))")
    }

    /// Signed in to another account than sync runs in (or one that can't be
    /// read): nothing is merged and nothing is safe, even with nothing listed.
    @MainActor
    static func testAnotherAccountCantBeSureAndMergesNothing() throws {
        for account in ["account-b", nil] as [String?] {
            let name = String(describing: account)
            let dir = try checkDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }

            let emptyLog = CallLog()
            let (empty, _, emptyEngine) = makeDeleteCheck(dir, log: emptyLog)
            emptyLog.account = account
            emptyEngine.allParts = []
            precondition(runDeleteCheck(empty) == .cannotBeSure, name)

            let log = CallLog()
            let (controller, store, engine) = makeDeleteCheck(dir, log: log)
            log.account = account
            var changes = 0
            controller.onRemoteChange = { _ in changes += 1 }
            let marker = checkMarker("3a")
            let id = UUID()
            engine.allParts = partsInICloud(id, marker)
            engine.copies[id] = try found(checkRecord(id, file: "n.wav", marker: marker))
            precondition(runDeleteCheck(controller) == .cannotBeSure, name)
            precondition(store.syncRecord(id: id) == nil && store.ids.isEmpty && changes == 0, name)
        }
    }

    /// Sync paused because the account needs attention, before or during
    /// the check: it can't be sure.
    @MainActor
    static func testCheckingWhilePausedCantBeSure() throws {
        for during in [false, true] {
            let dir = try checkDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (controller, store, engine) = makeDeleteCheck(dir)
            let marker = checkMarker("4b")
            let id = try addNote(store, dir: dir, file: "a.wav", marker: marker, bytes: 10)
            engine.allParts = partsInICloud(id, marker)
            let pause: @MainActor () -> Void = { engine.coordinator?.handleAudioSendFailures([.accountNeedsAttention]) }
            if during { engine.whileLookingUpAudio = { pause() } } else { pause() }
            if !during {
                guard case .paused = controller.status else { preconditionFailure("\(controller.status)") }
            }
            precondition(runDeleteCheck(controller) == .cannotBeSure, "during: \(during)")
        }
    }

    /// Paused while the engine runs and iCloud still answers (offline, iCloud
    /// storage full, notes that failed to go up): the check gives a real
    /// verdict, before or during the listing.
    @MainActor
    static func testCheckingWhileStorageIsFullOrNotesFailedAnswers() throws {
        let pauses: [(String, @MainActor (NoteSyncCoordinator?, UUID) -> Void)] = [
            ("storage full", { coordinator, failing in
                let part = NoteAudioPartID.parts(of: failing, sha256: String(repeating: "ef", count: 32), count: 1)[0]
                coordinator?.handleAudioSendFailures([.quotaExceeded(part)])
            }),
            ("notes failed", { coordinator, failing in
                for _ in 0..<4 { coordinator?.handleSendFailures([.other(noteID: failing)]) }
                coordinator?.handleFetchFinished(pending: 0)
            }),
            ("offline", { coordinator, _ in coordinator?.handleAudioSendFailures([.network]) }),
        ]
        for (name, pause) in pauses {
            for during in [false, true] {
                let label = "\(name), during: \(during)"
                let dir = try checkDirectory()
                defer { try? FileManager.default.removeItem(at: dir) }
                let (controller, store, engine) = makeDeleteCheck(dir)
                let here = checkMarker("5c"), elsewhere = checkMarker("6d")
                let a = try addNote(store, dir: dir, file: "a.wav", marker: here, bytes: 10)
                let b = try addNote(store, dir: dir, file: "b.wav", marker: elsewhere, bytes: nil)
                let failing = try addNote(store, dir: dir, file: "c.wav", marker: nil, bytes: nil)
                engine.allParts = partsInICloud(a, here) + partsInICloud(b, elsewhere)
                if during {
                    engine.whileLookingUpAudio = { pause(engine.coordinator, failing) }
                } else {
                    pause(engine.coordinator, failing)
                    guard case .paused = controller.status else { preconditionFailure("\(label): \(controller.status)") }
                }
                let verdict = runDeleteCheck(controller)
                guard case .paused = controller.status else { preconditionFailure("\(label): \(controller.status)") }
                precondition(verdict == .download([b]), "\(label): \(String(describing: verdict))")
            }
        }
    }

    /// Every pause that means sync stopped, or the account is in doubt:
    /// iCloud isn't listed, and the check can't be sure.
    @MainActor
    static func testCheckingWhilePausedForTheAccountOrAStopCantBeSure() throws {
        let pauses: [(String, NoteSyncPauseReason, @MainActor (NoteSyncCoordinator?) -> Void)] = [
            ("account needs attention", .accountNeedsAttention, { $0?.handleAudioSendFailures([.accountNeedsAttention]) }),
            ("deleted elsewhere", .deletedElsewhere, { $0?.handleZoneDeleted() }),
            ("account changed", .accountChanged, { $0?.handleAccountChange(signedOut: false) }),
            ("signed out", .signedOut, { $0?.handleAccountChange(signedOut: true) }),
        ]
        for (name, reason, pause) in pauses {
            let dir = try checkDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (controller, store, engine) = makeDeleteCheck(dir)
            let marker = checkMarker("7e")
            let id = try addNote(store, dir: dir, file: "a.wav", marker: marker, bytes: 10)
            engine.allParts = partsInICloud(id, marker)
            pause(engine.coordinator)
            precondition(controller.status == .paused(reason), "\(name): \(controller.status)")
            engine.partListings = 0
            precondition(runDeleteCheck(controller) == .cannotBeSure, name)
            precondition(engine.partListings == 0, "\(name): iCloud isn't listed")
        }

        // Paused with no engine: history that can't be opened, and notes
        // that couldn't be saved here.
        let (unready, unreadyStore, _, _) = make(enabled: true)
        unreadyStore.isReadyForSync = false
        unready.attach(store: unreadyStore)
        precondition(unready.status == .paused(.historyUnavailable))
        precondition(runDeleteCheck(unready) == .cannotBeSure, "history unavailable")
        let (failing, failingStore, failingEngine, _) = make(enabled: true)
        failing.attach(store: failingStore)
        failingEngine()?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        failingEngine()?.coordinator?.onNeedsFullRefetch?()
        drainMainQueue()
        precondition(failing.status == .paused(.couldNotSaveHere))
        precondition(runDeleteCheck(failing) == .cannotBeSure, "couldn't save here")
    }

    /// A note here when iCloud was listed, deleted here (or by a fetch)
    /// while its note was read: iCloud's copy doesn't bring it back.
    @MainActor
    static func testANoteGoneHereDuringTheReadIsNotBroughtBack() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        var changed: [UUID] = []
        controller.onRemoteChange = { changed += $0.changed }
        let marker = checkMarker("8f")
        let id = try addNote(store, dir: dir, file: "gone.wav", marker: nil, bytes: nil)
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "gone.wav", marker: marker))
        engine.whileReadingNotes = {
            store.ids.removeAll { $0 == id }
            store.records[id] = nil
            store.manifests[id] = nil
        }
        let verdict = runDeleteCheck(controller)
        precondition(engine.copyRequests == [[id]])
        precondition(store.syncRecord(id: id) == nil && !store.ids.contains(id), "not brought back")
        precondition(!changed.contains(id))
        precondition(verdict == .cannotBeSure, "\(String(describing: verdict))")
    }

    /// A note in Recently Deleted here, with its recording here, that
    /// another device restored: the check reads it, and the note is live
    /// here before anything is deleted.
    @MainActor
    static func testANoteDeletedHereAndRestoredElsewhereIsLiveAfterTheCheck() throws {
        let dir = try checkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (controller, store, engine) = makeDeleteCheck(dir)
        let marker = checkMarker("9a")
        let id = try addNote(store, dir: dir, file: "kept.wav", marker: marker, bytes: 10)
        store.records[id] = checkRecord(id, file: "kept.wav", marker: marker, deletedAt: clock)
        engine.allParts = partsInICloud(id, marker)
        engine.copies[id] = try found(checkRecord(id, file: "kept.wav", marker: marker))
        let verdict = runDeleteCheck(controller)
        precondition(engine.copyRequests == [[id]], "read, though its recording is here")
        precondition(store.syncRecord(id: id)?.deletedAt == nil, "restored here")
        precondition(verdict == .safeToDelete, "\(String(describing: verdict))")

        // Its read failing: the restore may not have come here.
        let (other, otherStore, otherEngine) = makeDeleteCheck(dir)
        let second = try addNote(otherStore, dir: dir, file: "kept2.wav", marker: marker, bytes: 10)
        otherStore.records[second] = checkRecord(second, file: "kept2.wav", marker: marker, deletedAt: clock)
        otherEngine.allParts = partsInICloud(second, marker)
        otherEngine.copies[second] = .failed
        precondition(runDeleteCheck(other) == .cannotBeSure)
        precondition(otherStore.syncRecord(id: second)?.deletedAt != nil)
    }
}
