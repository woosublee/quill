import Foundation
import QuillNoteSyncCore

/// The engine the controller drives. `NoteSyncCloudKitEngine` is the real
/// one; tests use a fake.
protocol NoteSyncEngineHandle: NoteSyncEngineClient {
    func attach(_ coordinator: NoteSyncCoordinator)
    /// Starts syncing: removes payload files left from an earlier run,
    /// schedules regular fetches, and fetches once.
    func start()
    func fetchNow()
    /// Fetches now and returns once what it fetched is applied here: false
    /// when the engine isn't running or the fetch failed. True doesn't
    /// mean iCloud was asked (#562).
    func fetchChangesAndWait() async -> Bool
    /// Fetches, then sends what is waiting, and returns when both finished.
    func syncNow() async
    /// Deletes the notes from iCloud, then their audio. Returns false when
    /// the notes are gone but the audio couldn't be deleted.
    func deleteAllFromICloud() async throws -> Bool
    func stop(forgetState: Bool)
    /// Each of these notes' records in iCloud, read right now. A stalled
    /// request gives up rather than wait for CloudKit's long default.
    func noteCopiesInICloud(_ ids: Set<UUID>) async throws -> [UUID: NoteCloudCopy]
}

/// What a check of iCloud found for an expired Recently Deleted note
/// (#562).
enum RecentlyDeletedICloudCheck: Equatable {
    /// iCloud holds no such note.
    case gone
    /// iCloud's copy was merged into this note, as a fetch would merge it.
    case merged
    /// Not known: the record couldn't be fetched, read or merged here.
    case unknown
}

enum NoteSyncEngineError: Error {
    case notRunning
    case zoneDeleteFailed
}

/// Why turning sync on didn't happen. `createZone` throws one of these;
/// any other error reads as `.unreachable`.
enum NoteSyncTurnOnFailure: Error, Equatable {
    case unreachable
    /// Signed out of iCloud, or iCloud wants the password again.
    case signedOut
    /// The note store can't save right now (history recovery, for example).
    case notReady
}

/// Why Turn Off and Delete from iCloud deleted nothing, leaving sync on.
enum NoteSyncTurnOffFailure: Error, Equatable {
    case unreachable
    /// Paused with no engine, and the account sync runs in isn't known, so
    /// it can't be told apart from another signed-in account.
    case accountUnknown
    /// Paused with no engine, and another iCloud account is signed in:
    /// nothing was deleted, and sync stopped as for an account change.
    case anotherAccount
    /// Sync stopped while the delete ran (the account changed, for example).
    case syncStopped
    /// A plain Turn Off was already running: sync is off, nothing deleted.
    case alreadyTurnedOff
}

struct NoteSyncEngineEvents {
    let remoteChange: @MainActor (NoteSyncRemoteChange) -> Void
}

/// How `NoteSyncController.turnOn(prepare:undo:)` ended.
enum NoteSyncTurnOnOutcome: Equatable {
    case turnedOn
    /// Sync was already on, or another window was turning it on or off:
    /// nothing was prepared.
    case superseded
    /// `prepare` failed, so nothing started.
    case notPrepared
    case failed(NoteSyncTurnOnFailure)
}

/// iCloud sync on and off, its status for Settings, and the engine's life.
/// Sync is off until the user turns it on; an account change or a deletion
/// from another Mac turns it off again, keeping every local note.
/// Turning on makes the iCloud zone first, so once sync runs, a missing
/// zone always means another Mac deleted it.
@MainActor
final class NoteSyncController: ObservableObject {
    static let enabledKey = "iCloudNoteSyncEnabled"
    /// Set while sync is on but its engine state was dropped: the next start
    /// sends every note, since changes made meanwhile weren't queued.
    static let needsFullStartKey = "iCloudNoteSyncNeedsFullStart"
    /// The accounts where Turn Off and Delete from iCloud deleted the notes
    /// but not their audio ("" for an account that couldn't be read): the
    /// audio zone is deleted again, in the account signed in, at launch and
    /// when Settings opens.
    static let audioLeftInICloudKey = "iCloudNoteSyncAudioLeftInICloud"
    /// The account sync runs in (a hash, see `accountID`), read when it is
    /// turned on or once its engine starts. Turn Off and Delete without an
    /// engine, which hears no account change, deletes only in this one.
    static let syncAccountKey = "iCloudNoteSyncAccount"
    /// Set when Turn Off and Delete couldn't write note history (it can't be
    /// opened): its change tags and audio markers go once it is attached.
    static let clearTagsOnAttachKey = "iCloudNoteSyncClearTagsOnAttach"
    /// When iCloud was last searched for audio parts nothing uses; it is
    /// done about once a day, once sync is up to date.
    static let lastLeftoverScanKey = "iCloudNoteSyncLastLeftoverScan"
    static let leftoverScanInterval: TimeInterval = 24 * 60 * 60

    @Published private(set) var status: NoteSyncStatus = .off
    /// Notes this Mac still sends, and notes the engine is about to read.
    @Published private var sendingCount = 0
    @Published private var comingNotes: Set<UUID> = []
    /// The engine reads or sends right now.
    @Published private var isEngineBusy = false
    @Published private(set) var isEnabled: Bool
    @Published private(set) var isTurningOn = false
    @Published private(set) var isSyncingNow = false
    /// Why the last Turn Off and Delete from iCloud failed.
    @Published private(set) var turnOffFailure: NoteSyncTurnOffFailure?
    /// Audio from a Turn Off and Delete from iCloud is still in iCloud.
    @Published private(set) var audioLeftInICloud: Bool
    /// What's left is only in other iCloud accounts: it waits until one of
    /// them is signed in again.
    @Published private(set) var audioLeftOnlyInOtherAccounts = false
    let unavailableReason: NoteSyncUnavailableReason?
    var onRemoteChange: ((NoteSyncRemoteChange) -> Void)?

    /// Notes going up and coming down (#1032). `downloading`: the notes whose
    /// recordings download now; one whose text also comes counts once.
    func traffic(downloading: Set<UUID>) -> NoteSyncTraffic {
        NoteSyncTraffic(up: sendingCount, down: comingNotes.union(downloading).count)
    }

    /// A pass runs, so the row shows the spinner in place of Sync Now.
    var isPassRunning: Bool { isEngineBusy || isTurningOn || isSyncingNow }

    /// The right side of the sync row: see `NoteSyncStatus.line`.
    func line(downloading: Set<UUID>) -> NoteSyncLine? {
        status.line(
            traffic: traffic(downloading: downloading),
            isRunning: isPassRunning,
            isSyncingNow: isSyncingNow
        )
    }

    /// With sync on, a purge here can send a delete to iCloud, so each
    /// note's iCloud copy is checked first (#562); while no engine runs,
    /// the purge waits.
    var purgeChecksICloud: Bool { isEnabled }

    /// Reads these notes from iCloud right before a Recently Deleted purge
    /// and merges what it finds, as a fetch would (#562). A fetch can't be
    /// trusted for this: it reaches the server only when the engine knows
    /// of a change, so a missed push leaves this Mac unaware of a restore.
    /// After the merge, a note restored later elsewhere is live again here,
    /// and one deleted later elsewhere carries that date. Notes left out of
    /// the result, and every note while no engine runs, are unknown.
    func checkRecentlyDeletedInICloud(_ ids: Set<UUID>) async -> [UUID: RecentlyDeletedICloudCheck] {
        guard isEnabled, let engine, !isDeletingFromICloud, turnOffInProgress == nil else { return [:] }
        let copies: [UUID: NoteCloudCopy]
        do {
            copies = try await engine.noteCopiesInICloud(ids)
        } catch {
            print("[NoteSync] Couldn't check iCloud before purging Recently Deleted")
            return [:]
        }
        // The engine may have stopped, or a turn-off or delete from iCloud
        // begun, meanwhile.
        guard self.engine === engine, !isDeletingFromICloud, turnOffInProgress == nil, let coordinator else { return [:] }
        let found = copies.values.compactMap { copy -> NoteSyncFetched? in
            if case .found(let fetched) = copy { return fetched }
            return nil
        }
        var merged: Set<UUID> = []
        if !found.isEmpty {
            let change = coordinator.handleFetched(found, deletions: [])
            merged = Set(change.changed)
            if change != NoteSyncRemoteChange() { onRemoteChange?(change) }
        }
        var checks = copies.mapValues { copy -> RecentlyDeletedICloudCheck in
            switch copy {
            case .noNote: return .gone
            case .found(let fetched): return merged.contains(fetched.noteID) ? .merged : .unknown
            case .failed: return .unknown
            }
        }
        // A note missing from iCloud counts only in the account sync uses:
        // an account switched before the engine reported it holds none of
        // these notes.
        if checks.values.contains(.gone) {
            let synced = defaults.string(forKey: Self.syncAccountKey)
            let current = await accountID()
            if synced == nil || current == nil || synced != current {
                for (id, check) in checks where check == .gone { checks[id] = .unknown }
            }
            // Reading the account let other work run: sync may have stopped
            // (an account change), or begun turning off or deleting, since.
            guard isEnabled, self.engine === engine, !isDeletingFromICloud, turnOffInProgress == nil else { return [:] }
        }
        return checks
    }

    /// Asks iCloud which recordings it holds, right before Download, Then
    /// Delete deletes, and merges the note records this Mac lacked, as a fetch
    /// would (#839). `.cannotBeSure` whenever sync isn't running or is paused
    /// in a way that stops it or puts the account in doubt
    /// (`canCheckRecordingsInICloud`), a read failed or gave a record this Mac
    /// can't read, another account is signed in, or sync stopped or began
    /// turning off meanwhile.
    func checkRecordingsInICloudBeforeDelete() async -> NoteAudioICloudDeleteCheck.Verdict {
        guard canCheckRecordingsInICloud, let engine, let coordinator, let store, store.isReadyForSync else {
            return .cannotBeSure
        }
        // The engine may have stopped, sync paused, or a turn-off or delete
        // from iCloud begun, at any await below.
        func stillRunning() -> Bool {
            canCheckRecordingsInICloud && self.engine === engine && self.coordinator === coordinator
                && self.store === store && store.isReadyForSync
        }
        // What iCloud answered counts only in the account sync uses: an
        // account switched before the engine reported it holds none of these
        // notes, or other ones. Asked after the last read, before any merge.
        func inSyncAccount() async -> Bool {
            let synced = defaults.string(forKey: Self.syncAccountKey)
            let current = await accountID()
            return synced != nil && current != nil && synced == current && stillRunning()
        }
        let parts: [NoteAudioPartID]
        do {
            parts = try await engine.allAudioParts().map(\.part)
        } catch {
            print("[NoteSync] Couldn't check iCloud before deleting")
            return .cannotBeSure
        }
        guard stillRunning() else { return .cannotBeSure }
        let listed = Set(parts.map(\.noteID))
        guard let device = notesOnThisMac(listed, in: store) else { return .cannotBeSure }
        let deletingHere = coordinator.noteDeletesOwed
        let toRead = NoteAudioICloudDeleteCheck.notesToRead(parts: parts, device: device, deletingHere: deletingHere)
        if toRead.isEmpty {
            guard await inSyncAccount() else { return .cannotBeSure }
            return NoteAudioICloudDeleteCheck.verdict(
                parts: parts, serverNotes: [:], device: device, deletingHere: coordinator.noteDeletesOwed
            )
        }
        let copies: [UUID: NoteCloudCopy]
        do {
            copies = try await engine.noteCopiesInICloud(toRead)
        } catch {
            print("[NoteSync] Couldn't check iCloud before deleting")
            return .cannotBeSure
        }
        guard stillRunning() else { return .cannotBeSure }
        let serverNotes = copies.mapValues { copy -> NoteAudioICloudDeleteCheck.ServerNote in
            switch copy {
            case .noNote: return .noNote
            case .failed: return .unreadable
            case .found(let fetched):
                switch NoteAudioInICloud.read(payload: fetched.payload) {
                case .noNote: return .noNote
                case .unreadable: return .unreadable
                case .noMarker: return .noMarker
                case .marker(let marker): return .marker(marker)
                }
            }
        }
        // A record this Mac can't read decides nothing, even once merged.
        guard !serverNotes.values.contains(.unreadable) else { return .cannotBeSure }
        guard await inSyncAccount() else { return .cannotBeSure }
        // A note purged here while iCloud answered must not come back, nor
        // one that was here at the listing and is gone now (deleted here, or
        // by a fetch, meanwhile).
        let deletingNow = coordinator.noteDeletesOwed
        let found = copies.values.compactMap { copy -> NoteSyncFetched? in
            guard case .found(let fetched) = copy, !deletingNow.contains(fetched.noteID) else { return nil }
            if device[fetched.noteID] != nil, store.noteExists(id: fetched.noteID) != true { return nil }
            return fetched
        }
        if !found.isEmpty {
            let change = coordinator.handleFetched(found, deletions: [])
            if change != NoteSyncRemoteChange() { onRemoteChange?(change) }
            // A record the store couldn't save may have stopped sync.
            guard stillRunning() else { return .cannotBeSure }
        }
        // Read again: the merge may have brought notes and markers here.
        guard let merged = notesOnThisMac(listed, in: store) else { return .cannotBeSure }
        return NoteAudioICloudDeleteCheck.verdict(
            parts: parts, serverNotes: serverNotes, device: merged, deletingHere: coordinator.noteDeletesOwed
        )
    }

    /// What this Mac holds of each of these notes: nil when the store can't
    /// say whether one is here.
    private func notesOnThisMac(_ ids: Set<UUID>, in store: NoteSyncLocalStore) -> [UUID: NoteAudioICloudDeleteCheck.DeviceNote]? {
        // An empty file here is no copy of the audio, as in `recordingsOnlyInICloud`.
        func hasAudio(_ audio: NoteSyncLocalAudio?) -> Bool { (audio?.bytes ?? 0) > 0 }
        // Read only for a note whose recording is here, where the rule uses
        // it. A record that can't be read counts as deleted: iCloud's copy
        // is read then, and a failed read can't be sure.
        func isRecentlyDeleted(_ id: UUID) -> Bool {
            guard let record = store.syncRecord(id: id) else { return true }
            return record.deletedAt != nil
        }
        func deviceNote(_ id: UUID, audio: NoteSyncLocalAudio?, marker: NoteAudioManifest?) -> NoteAudioICloudDeleteCheck.DeviceNote {
            let hasLocalAudio = hasAudio(audio)
            return NoteAudioICloudDeleteCheck.DeviceNote(
                hasLocalAudio: hasLocalAudio,
                marker: marker,
                isRecentlyDeleted: hasLocalAudio && isRecentlyDeleted(id)
            )
        }
        var device: [UUID: NoteAudioICloudDeleteCheck.DeviceNote] = [:]
        for note in store.audioSyncSnapshots() where ids.contains(note.id) {
            device[note.id] = deviceNote(
                note.id,
                audio: NoteSyncLocalAudio.find(named: note.audioFileName, resolve: localAudioURL),
                marker: note.manifest
            )
        }
        for id in ids where device[id] == nil {
            switch store.noteExists(id: id) {
            case nil:
                return nil
            case false?:
                continue
            case true?:
                device[id] = deviceNote(
                    id,
                    audio: store.localAudioFile(id: id, resolve: localAudioURL),
                    marker: store.audioManifest(id: id)
                )
            }
        }
        return device
    }

    /// Sync on with its engine running, not turning on or off, and not
    /// deleting from iCloud: what any question to iCloud needs first.
    private var canAskICloud: Bool {
        isEnabled && !isTurningOn && !isDeletingFromICloud && turnOffInProgress == nil && engine != nil
    }

    /// False while sync is off, turning on or off, deleting from iCloud, or paused.
    var canConfirmAudioInICloud: Bool {
        guard canAskICloud else { return false }
        switch status {
        case .off, .paused: return false
        case .starting, .uploading, .upToDate: return true
        }
    }

    /// Whether Download, Then Delete may ask iCloud before deleting: sync on
    /// with its engine running, not turning on or off, and not deleting from
    /// iCloud. Unlike `canConfirmAudioInICloud`, some pauses still let it ask,
    /// since the engine runs and iCloud can be read.
    var canCheckRecordingsInICloud: Bool {
        guard canAskICloud else { return false }
        switch status {
        case .off: return false
        case .starting, .uploading, .upToDate: return true
        case .paused(let reason):
            switch reason {
            // Reads fail on their own while offline, and the check can't be sure then.
            case .offline: return true
            // A full iCloud stops uploads only; reads still answer.
            case .quotaExceeded: return true
            // Some notes failed to go up; the rest of sync goes on.
            case .notesFailed: return true
            // iCloud wants the account looked at: what it answers is in doubt.
            case .accountNeedsAttention: return false
            // Another account: iCloud's answer isn't about these notes.
            case .accountChanged: return false
            // No account to ask.
            case .signedOut: return false
            // Sync stopped: the zone was deleted on another device.
            case .deletedElsewhere: return false
            // Sync stopped: notes from iCloud couldn't be saved here.
            case .couldNotSaveHere: return false
            // Note history can't be read, so nothing can be merged here.
            case .historyUnavailable: return false
            }
        }
    }

    /// The notes among `ids` whose marked recording iCloud holds every part
    /// of, asked now (see `NoteSyncCoordinator.confirmAudioInICloud`).
    /// Nil when iCloud couldn't be asked: `canConfirmAudioInICloud` is
    /// false or became false while waiting, or the request failed.
    func confirmAudioInICloud(_ ids: [UUID]) async -> Set<UUID>? {
        guard canConfirmAudioInICloud, let engine, let coordinator else { return nil }
        let confirmed = await coordinator.confirmAudioInICloud(ids)
        // The engine may have stopped, or sync paused or begun turning off
        // or deleting, meanwhile.
        guard canConfirmAudioInICloud, self.engine === engine, self.coordinator === coordinator else { return nil }
        return confirmed
    }

    /// The engine stopped (sync turned off, or stopped by itself): audio
    /// downloads stop with it, since sync off means no talking to iCloud.
    var onEngineStop: (() -> Void)?
    /// Sync is turning off, by the user (with or without deleting from
    /// iCloud) or by itself (an account change). Called before `isEnabled`
    /// changes, so nothing sees sync off with this not yet done.
    var onSyncDisabled: (() -> Void)?

    private let defaults: UserDefaults
    private let createZone: () async throws -> Void
    private let deleteLeftoverAudioZone: () async -> NoteSyncLeftoverAudio
    /// Turn Off and Delete from iCloud while sync is paused with no engine.
    private let deleteAllWithoutEngine: () async throws -> Bool
    /// Removes the engine's saved state and outbox, which stopping a running
    /// engine does itself.
    private let removeEngineFiles: () -> Void
    /// Note changes that failed and haven't gone through, kept across
    /// launches; nil removes them.
    private let loadFailedChanges: () -> NoteSyncFailedChanges?
    /// Returns false when the changes couldn't be written.
    private let saveFailedChanges: (NoteSyncFailedChanges?) -> Bool
    /// While Turn Off and Delete runs without an engine, none may start; a
    /// start held back meanwhile (with its initial upload) goes ahead if the
    /// delete fails.
    private var isDeletingFromICloud = false
    private var heldBackStart: Bool?
    /// The held-back start is a start over, which goes through its own
    /// guard against starting over in a loop.
    private var heldBackStartOver = false
    private var isLearningAccount = false
    /// The coordinator whose leftover search is running.
    private weak var searchingCoordinator: NoteSyncCoordinator?
    /// A Turn Off in progress, and whether it deletes from iCloud; another
    /// press waits for it.
    private var turnOffInProgress: (task: Task<Bool, Never>, deletes: Bool)?
    /// A hash telling iCloud accounts apart, or nil when it can't be read.
    private let accountID: () async -> String?
    /// A delete of leftover audio in progress; turning on waits for it, so
    /// it can't delete the zone turning on just made.
    private var audioZoneDelete: Task<Void, Never>?
    private let localAudioURL: (String) -> URL?
    private let makeEngine: (NoteSyncEngineEvents) -> NoteSyncEngineHandle?
    private weak var store: NoteSyncLocalStore?
    private var engine: NoteSyncEngineHandle?
    private var coordinator: NoteSyncCoordinator?
    /// When sync last started over because a fetched note couldn't be
    /// saved here (or Sync Now restarted it): another failure within
    /// `startOverWindow` pauses sync instead.
    private var lastStartOver: Date?
    static let startOverWindow: TimeInterval = 30 * 60
    private let now: () -> Date

    init(
        defaults: UserDefaults = .standard,
        unavailableReason: NoteSyncUnavailableReason? = NoteSyncAvailability.current(),
        createZone: @escaping () async throws -> Void,
        deleteLeftoverAudio: @escaping () async -> NoteSyncLeftoverAudio = { .deleted },
        deleteAllWithoutEngine: @escaping () async throws -> Bool = { throw NoteSyncEngineError.notRunning },
        removeEngineFiles: @escaping () -> Void = {},
        loadFailedChanges: @escaping () -> NoteSyncFailedChanges? = { nil },
        saveFailedChanges: @escaping (NoteSyncFailedChanges?) -> Bool = { _ in true },
        accountID: @escaping () async -> String? = { nil },
        localAudioURL: @escaping (String) -> URL? = { _ in nil },
        now: @escaping () -> Date = Date.init,
        makeEngine: @escaping (NoteSyncEngineEvents) -> NoteSyncEngineHandle?
    ) {
        self.now = now
        self.defaults = defaults
        self.unavailableReason = unavailableReason
        self.createZone = createZone
        self.deleteLeftoverAudioZone = deleteLeftoverAudio
        self.deleteAllWithoutEngine = deleteAllWithoutEngine
        self.removeEngineFiles = removeEngineFiles
        self.loadFailedChanges = loadFailedChanges
        self.saveFailedChanges = saveFailedChanges
        self.accountID = accountID
        audioLeftInICloud = !(defaults.stringArray(forKey: Self.audioLeftInICloudKey) ?? []).isEmpty
        self.localAudioURL = localAudioURL
        self.makeEngine = makeEngine
        isEnabled = unavailableReason == nil && defaults.bool(forKey: Self.enabledKey)
    }

    /// Points sync at the note store. Called again when the store is
    /// replaced (history recovery); the engine restarts on the new one.
    func attach(store: NoteSyncLocalStore) {
        guard self.store !== store else { return }
        let isReplacement = self.store != nil
        // A replaced store (history recovery) doesn't hold what the old one
        // synced, so its sync starts over: everything up, everything down.
        // An engine deleting from iCloud is left to finish; the start waits.
        if !isDeletingFromICloud { stopEngine(forgetState: isReplacement) }
        self.store = store
        clearTagsLeftFromADelete()
        if isReplacement { lastStartOver = nil }
        if isEnabled { startEngine(initialUpload: isReplacement || defaults.bool(forKey: Self.needsFullStartKey)) }
    }

    var syncableNoteCount: Int {
        store?.syncableNoteIDs().count ?? 0
    }

    /// Audio the first upload sends, for the turn-on confirmation: audio on
    /// this Mac that isn't in iCloud yet.
    var uploadAudioByteCount: Int64 {
        guard let store else { return 0 }
        return store.audioSyncSnapshots().reduce(Int64(0)) { total, note in
            guard note.manifest == nil else { return total }
            return total + (NoteSyncLocalAudio.find(named: note.audioFileName, resolve: localAudioURL)?.bytes ?? 0)
        }
    }

    /// Notes whose audio is in iCloud but not on this Mac (a missing or empty
    /// file), newest first, with each marker's size. Nil when note history
    /// can't be opened; empty before a store is attached. A note that doesn't
    /// sync now (still transcribing, or with unrecovered pieces) is listed
    /// too: the check before deleting reads it, and its parts and marker are
    /// enough to download it (#843).
    var recordingsOnlyInICloud: [NoteAudioOnlyInICloud]? {
        guard let store else { return [] }
        guard store.isReadyForSync else { return nil }
        guard let notes = store.audioSnapshotsOfEveryNote() else { return nil }
        return notes.compactMap { note in
            // An empty file here is no copy of the audio.
            guard let manifest = note.manifest,
                  (NoteSyncLocalAudio.find(named: note.audioFileName, resolve: localAudioURL)?.bytes ?? 0) == 0 else { return nil }
            return NoteAudioOnlyInICloud(id: note.id, bytes: Int64(manifest.bytes))
        }
    }

    /// How many recordings are only in iCloud, for the turn-off confirmation:
    /// deleting from iCloud loses that audio. Nil when note history can't be
    /// opened, so they can't be counted.
    var notesWithAudioOnlyInICloud: Int? {
        recordingsOnlyInICloud?.count
    }

    /// Returns why sync stayed off, or nil once it is on. The status from
    /// before (such as why sync stopped) stays when turning on fails.
    @discardableResult
    func turnOn() async -> NoteSyncTurnOnFailure? {
        if case .failed(let failure) = await turnOn(prepare: {}, undo: {}) { return failure }
        return nil
    }

    /// Sync is off, and nothing turns it on or off right now.
    var canStartTurningOn: Bool {
        unavailableReason == nil && !isEnabled && !isTurningOn && turnOffInProgress == nil && !isDeletingFromICloud
    }

    /// Turns on with what it needs (the place, the Google account) set by
    /// `prepare`, in one step with taking the turn: two windows can choose
    /// at once, and the one that comes second changes nothing. `undo` runs
    /// before anyone else can start, when turning on failed.
    func turnOn(prepare: () throws -> Void, undo: () -> Void) async -> NoteSyncTurnOnOutcome {
        guard canStartTurningOn else { return .superseded }
        guard store?.isReadyForSync == true else { return .failed(.notReady) }
        do {
            try prepare()
        } catch {
            return .notPrepared
        }
        isTurningOn = true
        defer { isTurningOn = false }
        guard let failure = await performTurnOn() else { return .turnedOn }
        undo()
        return .failed(failure)
    }

    private func performTurnOn() async -> NoteSyncTurnOnFailure? {
        let previousStatus = status
        status = .starting
        clearTagsLeftFromADelete()
        _ = await audioZoneDelete?.value
        let account = Task { await accountID() }
        do {
            try await createZone()
        } catch {
            print("[NoteSync] Couldn't create the iCloud zone")
            status = previousStatus
            return error as? NoteSyncTurnOnFailure ?? .unreachable
        }
        guard store?.isReadyForSync == true else {
            status = previousStatus
            return .notReady
        }
        // Audio left in this account is used again: its parts aren't sent
        // twice. Audio left in another account still waits for it.
        let current = await account.value
        if let current {
            accountsWithAudioLeft = accountsWithAudioLeft.filter { $0 != current && !$0.isEmpty }
        }
        setEnabled(true)
        defaults.set(current, forKey: Self.syncAccountKey)
        startEngine(initialUpload: true, turningOn: true)
        return nil
    }

    /// Returns false, leaving sync on, when deleting from iCloud failed.
    @discardableResult
    func turnOff(deleteFromICloud: Bool) async -> Bool {
        if let running = turnOffInProgress {
            let result = await running.task.value
            if deleteFromICloud, !running.deletes {
                // A delete asked for during a plain Turn Off deleted nothing.
                turnOffFailure = .alreadyTurnedOff
                return false
            }
            // A plain Turn Off that waited on a failed delete still turns off.
            if !deleteFromICloud, !result, isEnabled { return await turnOff(deleteFromICloud: false) }
            return result
        }
        let turningOff = Task {
            // Cleared before anyone waiting resumes, so a press after it
            // starts a Turn Off of its own.
            defer { turnOffInProgress = nil }
            return await performTurnOff(deleteFromICloud: deleteFromICloud)
        }
        turnOffInProgress = (turningOff, deleteFromICloud)
        return await turningOff.value
    }

    private func performTurnOff(deleteFromICloud: Bool) async -> Bool {
        if deleteFromICloud {
            // No engine starts (or restarts) until this is done.
            isDeletingFromICloud = true
            turnOffFailure = nil
            // With an engine, read alongside the delete, which reaches
            // iCloud just before; without one, it decides where to delete.
            let signedIn = Task { await accountID() }
            let audioDeleted: Bool
            do {
                if let engine {
                    coordinator?.isHoldingRetries = true
                    audioDeleted = try await engine.deleteAllFromICloud()
                } else if let deleted = try await deleteWithoutEngine(signedIn: await signedIn.value) {
                    audioDeleted = deleted
                } else {
                    // Another account is signed in: nothing of it is
                    // deleted, and sync stops as for an account change.
                    print("[NoteSync] Paused: iCloud account changed")
                    clearChangeTags(forgettingAudio: false)
                    finishTurningOff(status: .paused(.accountChanged))
                    turnOffFailure = .anotherAccount
                    return false
                }
            } catch {
                print("[NoteSync] Deleting from iCloud failed")
                isDeletingFromICloud = false
                guard isEnabled else {
                    // Stopped meanwhile (an account change): it stays off.
                    turnOffFailure = .syncStopped
                    heldBackStart = nil
                    heldBackStartOver = false
                    return false
                }
                turnOffFailure = error as? NoteSyncTurnOffFailure ?? .unreachable
                // Sync stays on: a start held back meanwhile goes ahead, or
                // else what a finished sync skipped meanwhile runs now.
                if heldBackStart == nil {
                    coordinator?.stopHoldingRetries()
                } else {
                    coordinator?.isHoldingRetries = false
                }
                if let initialUpload = heldBackStart {
                    let isStartOver = heldBackStartOver
                    heldBackStart = nil
                    heldBackStartOver = false
                    if isStartOver {
                        startOver()
                    } else {
                        stopEngine(forgetState: initialUpload)
                        startEngine(initialUpload: initialUpload)
                    }
                }
                return false
            }
            // iCloud no longer holds these notes.
            clearChangeTags(forgettingAudio: true)
            if !audioDeleted {
                let account = await signedIn.value ?? ""
                accountsWithAudioLeft = Array(Set(accountsWithAudioLeft + [account])).sorted()
                // Some is left in the signed-in account now.
                audioLeftOnlyInOtherAccounts = false
            }
        }
        finishTurningOff(status: .off)
        return true
    }

    /// Paused with no engine (notes couldn't be saved here, or history can't
    /// be opened): the zones go directly, and the saved engine state with
    /// them. No engine hears an account change then, so only the account
    /// sync runs in is deleted: nil when another one is signed in.
    private func deleteWithoutEngine(signedIn: String?) async throws -> Bool? {
        guard let synced = defaults.string(forKey: Self.syncAccountKey) else {
            print("[NoteSync] Couldn't tell which iCloud account to delete from")
            throw NoteSyncTurnOffFailure.accountUnknown
        }
        // The signed-in account can't be read: offline, most likely.
        guard let signedIn else { throw NoteSyncTurnOffFailure.unreachable }
        guard signedIn == synced else { return nil }
        return try await deleteAllWithoutEngine()
    }

    /// Its iCloud data was deleted while history couldn't be written: the
    /// change tags and audio markers go once it can be.
    private func clearTagsLeftFromADelete() {
        guard let store, store.isReadyForSync, defaults.bool(forKey: Self.clearTagsOnAttachKey) else { return }
        store.clearChangeTags(forgettingAudio: true)
        defaults.removeObject(forKey: Self.clearTagsOnAttachKey)
    }

    /// iCloud no longer holds what the change tags point at. History that
    /// can't be opened can't be written now; it forgets them once attached.
    private func clearChangeTags(forgettingAudio: Bool) {
        if let store, store.isReadyForSync {
            store.clearChangeTags(forgettingAudio: forgettingAudio)
        } else {
            defaults.set(true, forKey: Self.clearTagsOnAttachKey)
        }
    }

    /// The end of Turn Off, or of a Turn Off that found another account.
    private func finishTurningOff(status newStatus: NoteSyncStatus) {
        isDeletingFromICloud = false
        turnOffFailure = nil
        heldBackStart = nil
        heldBackStartOver = false
        // Without an engine, nothing else removes its saved state.
        if engine == nil { removeEngineFiles() }
        stopEngine(forgetState: true)
        setEnabled(false)
        defaults.removeObject(forKey: Self.needsFullStartKey)
        lastStartOver = nil
        status = newStatus
    }

    func handleLocalChanges(_ changes: [PipelineHistoryChange]) {
        coordinator?.handleLocalChanges(changes)
    }

    /// At launch and when Settings opens: audio a Turn Off and Delete from
    /// iCloud left behind is deleted again, while sync stays off.
    /// Only audio left in the signed-in account is deleted (or, when an
    /// account couldn't be read back then, audio the notes zone check says
    /// nobody uses); audio left in another account waits for it.
    func deleteLeftoverAudio() async {
        guard audioLeftInICloud, unavailableReason == nil, !isEnabled, !isTurningOn, audioZoneDelete == nil else { return }
        let delete = Task { await deleteLeftoverAudioInSignedInAccount() }
        audioZoneDelete = delete
        await delete.value
        audioZoneDelete = nil
    }

    private func deleteLeftoverAudioInSignedInAccount() async {
        let current = await accountID()
        defer {
            let left = accountsWithAudioLeft
            audioLeftOnlyInOtherAccounts = current != nil && !left.isEmpty && !left.contains { $0 == current || $0.isEmpty }
        }
        guard let entry = [current, ""].compactMap({ $0 }).first(where: accountsWithAudioLeft.contains) else {
            print("[NoteSync] Audio left in iCloud waits for the account it was left in")
            return
        }
        switch await deleteLeftoverAudioZone() {
        case .deleted, .inUse:
            accountsWithAudioLeft.removeAll { $0 == entry }
        case .failed:
            print("[NoteSync] Audio left in iCloud still couldn't be deleted")
        }
    }

    private var accountsWithAudioLeft: [String] {
        get { defaults.stringArray(forKey: Self.audioLeftInICloudKey) ?? [] }
        set {
            audioLeftInICloud = !newValue.isEmpty
            if newValue.isEmpty { audioLeftOnlyInOtherAccounts = false }
            if newValue.isEmpty {
                defaults.removeObject(forKey: Self.audioLeftInICloudKey)
            } else {
                defaults.set(newValue, forKey: Self.audioLeftInICloudKey)
            }
        }
    }

    /// Fetches now when sync is on: at launch, and when notes or Settings open.
    func fetchSoon() {
        engine?.fetchNow()
    }

    /// Asks the engine to fetch and waits for it: Download, Then Delete
    /// reads which recordings are only in iCloud right after. False without
    /// sync running or when the fetch failed. True doesn't mean iCloud was
    /// asked (#562): only changes the engine knew of are sure to be here.
    /// That makes it the cheap first step; before deleting,
    /// `checkRecordingsInICloudBeforeDelete` asks the server (#839).
    /// With `timeLimit`, a fetch still running after that many seconds
    /// counts as failed: the engine's fetch has no limit of its own, and
    /// the run waiting on it holds both switches in Settings.
    func fetchChangesAndWait(timeLimit: TimeInterval? = nil) async -> Bool {
        guard let engine else { return false }
        guard let timeLimit else { return await engine.fetchChangesAndWait() }
        let race = FetchRace()
        return await withCheckedContinuation { continuation in
            race.continuation = continuation
            Task { @MainActor in race.finish(await engine.fetchChangesAndWait()) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeLimit * 1_000_000_000))
                race.finish(false)
            }
        }
    }

    /// The first answer wins: the fetch's, or false when the time ran out.
    @MainActor
    private final class FetchRace {
        var continuation: CheckedContinuation<Bool, Never>?

        func finish(_ fetched: Bool) {
            continuation?.resume(returning: fetched)
            continuation = nil
        }
    }

    /// A download found a part missing: a sync may bring a newer marker,
    /// and the note's marker is checked against iCloud.
    func audioMissing(noteID: UUID) {
        fetchSoon()
        coordinator?.handleAudioMissing(noteID: noteID)
    }

    /// What downloads note audio, while sync runs.
    var audioPartFetcher: NoteAudioPartFetching? {
        engine as? NoteAudioPartFetching
    }

    /// False while sync is off, or paused with no engine (notes it couldn't
    /// save here, history that can't be opened): nothing downloads then.
    var isEngineRunning: Bool { engine != nil }

    /// Sync Now in Settings: changes that failed are tried again, and sync
    /// paused for notes it couldn't save here starts over. A press while it
    /// runs does nothing.
    func syncNow() async {
        guard isEnabled, !isSyncingNow else { return }
        if engine == nil, status == .paused(.couldNotSaveHere) {
            lastStartOver = now()
            startEngine(initialUpload: true)
            return
        }
        guard let engine else { return }
        isSyncingNow = true
        defer { isSyncingNow = false }
        coordinator?.retryFailedNow()
        await engine.syncNow()
    }

    /// `turningOn`: nothing failed in this sync yet; what an earlier one
    /// left (in another account, perhaps) is dropped, not sent.
    private func startEngine(initialUpload: Bool, turningOn: Bool = false) {
        guard let store else { return }
        guard !isDeletingFromICloud else {
            heldBackStart = initialUpload || (heldBackStart ?? false)
            return
        }
        guard store.isReadyForSync else {
            // Recovered history is attached as a new store, which starts
            // sync again.
            print("[NoteSync] Waiting for note history before syncing")
            status = .paused(.historyUnavailable)
            return
        }
        guard let engine = makeEngine(NoteSyncEngineEvents(remoteChange: { [weak self] change in
            self?.onRemoteChange?(change)
        })) else { return }
        // Read before anything can fail and overwrite it. A full upload sends
        // every note again, so only the deletes are still owed then.
        let onDisk = turningOn ? nil : loadFailedChanges()
        if turningOn { _ = saveFailedChanges(nil) }
        var failedBefore = onDisk
        if initialUpload { failedBefore?.saves = [] }
        let coordinator = NoteSyncCoordinator(store: store, engine: engine, localAudioURL: localAudioURL)
        coordinator.onStatusChange = { [weak self] status in
            self?.coordinatorStatusChanged(status)
        }
        coordinator.onTrafficChange = { [weak self, weak coordinator] in
            guard let self, let coordinator, self.coordinator === coordinator else { return }
            self.sendingCount = coordinator.sendingCount
            self.comingNotes = coordinator.comingNotes
            self.isEngineBusy = coordinator.isEngineBusy
        }
        coordinator.onNeedsFullRefetch = { [weak self] in
            // Restart after the engine's current event returns.
            DispatchQueue.main.async { self?.startOver() }
        }
        coordinator.onFailedChangesChange = { [weak self] changes in
            self?.saveFailedChanges(changes.isEmpty ? nil : changes) ?? false
        }
        engine.attach(coordinator)
        self.engine = engine
        self.coordinator = coordinator
        status = coordinator.status
        engine.start()
        if let failedBefore, !failedBefore.isEmpty {
            coordinator.restoreFailedChanges(failedBefore, onDisk: onDisk)
        } else if onDisk != nil {
            _ = saveFailedChanges(nil)
        }
        if initialUpload {
            coordinator.startInitialUpload()
        } else {
            coordinator.resumeAudioUploads()
        }
    }

    private func startOver() {
        guard isEnabled, coordinator != nil else { return }
        if isDeletingFromICloud {
            // Not while the engine deletes from iCloud: sync turns off after,
            // or, if the delete fails, starts over then.
            defaults.set(true, forKey: Self.needsFullStartKey)
            heldBackStart = true
            heldBackStartOver = true
            return
        }
        defaults.set(true, forKey: Self.needsFullStartKey)
        stopEngine(forgetState: true)
        // History that can't be read pauses sync (in startEngine) until it's
        // recovered; a store that fails again pauses it rather than looping.
        if store?.isReadyForSync == true {
            if let last = lastStartOver, now().timeIntervalSince(last) < Self.startOverWindow {
                print("[NoteSync] Paused: notes from iCloud couldn't be saved again")
                status = .paused(.couldNotSaveHere)
                return
            }
            print("[NoteSync] Starting over after a record couldn't be saved")
            lastStartOver = now()
        }
        startEngine(initialUpload: true)
    }

    private func stopEngine(forgetState: Bool) {
        if engine != nil { onEngineStop?() }
        // Deletes waiting in a state about to be dropped are kept instead.
        if forgetState { coordinator?.keepPendingDeletes() }
        coordinator?.stop()
        engine?.stop(forgetState: forgetState)
        engine = nil
        coordinator = nil
        sendingCount = 0
        comingNotes = []
        isEngineBusy = false
    }

    private func coordinatorStatusChanged(_ newStatus: NoteSyncStatus) {
        status = newStatus
        switch newStatus {
        case .upToDate, .paused(.notesFailed):
            // A sync got all the way through, so its engine holds what a
            // full start queued.
            defaults.removeObject(forKey: Self.needsFullStartKey)
            if case .upToDate = newStatus { removeLeftoverAudioIfDue() }
            if defaults.string(forKey: Self.syncAccountKey) == nil { learnSyncAccount() }
        case .paused(.accountChanged), .paused(.signedOut), .paused(.deletedElsewhere):
            // Sync starts again only when the user turns it on, so notes
            // never cross into another account.
            stopEngine(forgetState: true)
            setEnabled(false)
        default:
            break
        }
    }

    /// Up to date, so this Mac's view of its notes is current; iCloud's
    /// copy still decides each removal. A search that couldn't reach iCloud
    /// is tried again at the next up-to-date sync.
    private func removeLeftoverAudioIfDue() {
        // A date ahead of the clock (it was set back) doesn't hold it off.
        if let last = defaults.object(forKey: Self.lastLeftoverScanKey) as? Date,
           last <= now(), now().timeIntervalSince(last) < Self.leftoverScanInterval { return }
        guard let coordinator, searchingCoordinator !== coordinator else { return }
        searchingCoordinator = coordinator
        coordinator.removeLeftoverAudioSoon { [weak self, weak coordinator] searched in
            guard let self else { return }
            // A search of a coordinator since replaced records nothing.
            guard let coordinator, self.coordinator === coordinator else { return }
            self.searchingCoordinator = nil
            // A search that couldn't reach iCloud is tried again in an hour.
            guard self.isEnabled else { return }
            let retry = self.now().addingTimeInterval(60 * 60 - Self.leftoverScanInterval)
            self.defaults.set(searched ? self.now() : retry, forKey: Self.lastLeftoverScanKey)
        }
    }

    /// For sync turned on before Quill kept its account, or when it
    /// couldn't be read then. Only after a sync got through: an account
    /// changed while Quill was quit has been reported (and sync turned off)
    /// by then.
    private func learnSyncAccount() {
        guard !isLearningAccount else { return }
        isLearningAccount = true
        let syncing = coordinator
        Task { @MainActor [weak self] in
            defer { self?.isLearningAccount = false }
            guard let self, let account = await self.accountID(), self.isEnabled, self.coordinator === syncing,
                  self.defaults.string(forKey: Self.syncAccountKey) == nil else { return }
            self.defaults.set(account, forKey: Self.syncAccountKey)
        }
    }

    private func setEnabled(_ enabled: Bool) {
        if !enabled { onSyncDisabled?() }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        if !enabled {
            _ = saveFailedChanges(nil)
            defaults.removeObject(forKey: Self.syncAccountKey)
            defaults.removeObject(forKey: Self.lastLeftoverScanKey)
        }
    }
}
