import Foundation
import QuillNoteSyncCore

/// Note changes that failed and haven't gone through: only note IDs.
struct NoteSyncFailedChanges: Codable, Equatable {
    var saves: Set<UUID> = []
    var deletes: Set<UUID> = []

    var isEmpty: Bool { saves.isEmpty && deletes.isEmpty }
}

/// What the coordinator needs from the note store. `PipelineHistoryStore`
/// provides it; tests use a fake.
protocol NoteSyncLocalStore: AnyObject {
    /// False while the store can't save (it needs recovery).
    var isReadyForSync: Bool { get }
    func syncRecord(id: UUID) -> NoteSyncRecord?
    /// Whether the note is on this Mac; nil when the store can't be read,
    /// which must never count as gone.
    func noteExists(id: UUID) -> Bool?
    func syncSystemFields(id: UUID) -> Data?
    func setSyncSystemFields(_ data: Data?, id: UUID) throws
    /// `forgettingAudio`: iCloud lost the audio too, so markers go.
    func clearAllSyncSystemFields(forgettingAudio: Bool) throws
    func syncableNoteIDs() -> [UUID]
    func isSyncable(id: UUID) -> Bool
    func applySynced(_ record: NoteSyncRecord, systemFields: Data?) throws -> NoteSyncApplyResult
    func removeSynced(id: UUID) throws -> DeletedPipelineHistoryAssets?
    func audioManifest(id: UUID) -> NoteAudioManifest?
    func setAudioManifest(_ manifest: NoteAudioManifest?, id: UUID) throws
    /// The SHA-256 of the audio file this Mac is uploading, which names its
    /// parts; kept on this Mac only.
    func audioUploadKey(id: UUID) -> String?
    func setAudioUploadKey(_ key: String?, id: UUID) throws
    /// Upload keys that applying other Macs' records cleared (their audio
    /// file replaced the one this Mac was sending), taken once.
    func takeClearedAudioUploadKeys() -> [UUID: String]
    /// What audio sync needs of every syncable note, in the order of
    /// `syncableNoteIDs`; the real store reads it in one fetch.
    func audioSyncSnapshots() -> [NoteAudioSyncSnapshot]
    /// The same for every note, settled or not (#843): a note that doesn't
    /// sync now can still have a recording only in iCloud. Nil when the
    /// notes can't be read.
    func audioSnapshotsOfEveryNote() -> [NoteAudioSyncSnapshot]?
}

/// A note's audio file on this Mac.
struct NoteSyncLocalAudio: Equatable {
    let url: URL
    let name: String
    let bytes: Int64

    var partCount: Int { NoteAudioParts.count(bytes: bytes) }

    /// The file named so on this Mac and its size, when it is here.
    static func find(named name: String?, resolve: (String) -> URL?) -> NoteSyncLocalAudio? {
        guard let name, let url = resolve(name),
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        else { return nil }
        return NoteSyncLocalAudio(url: url, name: name, bytes: size.int64Value)
    }
}

extension PipelineHistoryStore: NoteSyncLocalStore {}

extension NoteSyncLocalStore {
    /// Stale change tags only cause conflicts that merge on the next upload,
    /// so a failure here is logged, not fatal.
    func clearChangeTags(forgettingAudio: Bool) {
        do {
            try clearAllSyncSystemFields(forgettingAudio: forgettingAudio)
        } catch {
            print("[NoteSync] Couldn't clear change tags")
        }
    }

    /// The note's audio file on this Mac and its size, when it is here.
    func localAudioFile(id: UUID, resolve: (String) -> URL?) -> NoteSyncLocalAudio? {
        NoteSyncLocalAudio.find(named: audioFileName(id: id), resolve: resolve)
    }

    /// Note by note, for stores without a single fetch.
    func audioSyncSnapshots() -> [NoteAudioSyncSnapshot] {
        syncableNoteIDs().map { id in
            NoteAudioSyncSnapshot(id: id, audioFileName: audioFileName(id: id), manifest: audioManifest(id: id), uploadKey: audioUploadKey(id: id))
        }
    }

    private func audioFileName(id: UUID) -> String? {
        guard case .string(let name)? = syncRecord(id: id)?.fields[NoteSyncField.audioFileName.rawValue] else { return nil }
        return name
    }
}

/// The sync engine's pending changes, as the coordinator sees them.
protocol NoteSyncEngineClient: AnyObject {
    func enqueueSaves(_ ids: [UUID])
    /// Drops queued saves of notes that turned out to be there already.
    func cancelSaves(_ ids: [UUID])
    func enqueueDeletes(_ ids: [UUID])
    /// Drops deletes still waiting to go up.
    func cancelDeletes(_ ids: [UUID])
    func enqueueAudioSaves(_ parts: [NoteAudioPartID])
    func enqueueAudioDeletes(_ parts: [NoteAudioPartID])
    /// Audio parts still waiting to go up, for every note.
    func pendingAudioSaves() -> [NoteAudioPartID]
    /// Audio parts waiting to be deleted.
    func pendingAudioDeletes() -> [NoteAudioPartID]
    /// Changes of any kind still waiting to go up.
    func pendingChangeCount() -> Int
    /// The notes whose text, and whose recording parts, wait to go up, from
    /// one read of the queue.
    func notesWaitingToGoUp() -> (text: Set<UUID>, audio: Set<UUID>)
    /// Note deletes waiting in the engine.
    func pendingNoteDeletes() -> [UUID]
    func cancelAudioSaves(noteID: UUID)
    /// Drops audio deletes still waiting to go up, for a note that came back.
    func cancelAudioDeletes(noteID: UUID)
    /// Drops waiting deletes of these parts, which a note uses again.
    func cancelAudioDeletes(_ parts: [NoteAudioPartID])
    /// Which of these parts iCloud holds. Never reads the audio. A part
    /// whose own read failed is listed as unread instead of failing every
    /// part asked (#846). A failed request still throws.
    func lookUpAudioParts(_ parts: [NoteAudioPartID]) async throws -> NoteAudioPartsLookup
    /// Every part in iCloud for these notes, whatever file it came from.
    func audioParts(ofNotes ids: Set<UUID>) async throws -> [NoteAudioPartID]
    /// Every part in iCloud, with when it was saved there.
    func allAudioParts() async throws -> [NoteAudioPartInICloud]
    /// What iCloud's copy of each of these notes says of its audio.
    /// `timeLimited` keeps a stalled request from holding up its caller.
    func audioOfNotesInICloud(_ ids: Set<UUID>, timeLimited: Bool) async throws -> [UUID: NoteAudioInICloud]
}

enum NoteSyncPauseReason: Equatable {
    case offline
    case quotaExceeded(pending: Int)
    /// iCloud needs the account looked at (a password, new terms) in
    /// System Settings. Sync stays on and goes on once it works again.
    case accountNeedsAttention
    case accountChanged
    case signedOut
    case deletedElsewhere
    /// Some notes kept failing to go up; the rest of sync goes on.
    /// `willRetry`: some of them are still waiting for another try.
    case notesFailed(count: Int, willRetry: Bool)
    /// Notes from iCloud couldn't be saved on this Mac, even after starting
    /// over: sync waits for Sync Now or a relaunch.
    case couldNotSaveHere
    /// Note history can't be read (it is being recovered): sync goes on
    /// once the recovered history is in place.
    case historyUnavailable
}

enum NoteSyncStatus: Equatable {
    case off
    case starting
    /// The first upload is running. How many notes go up or come down is
    /// counted apart (`NoteSyncController.traffic`).
    case uploading
    case upToDate(Date)
    case paused(NoteSyncPauseReason)
}

extension NoteSyncStatus {
    /// What Settings shows at the right of the sync row (#1032): the counts
    /// and the spinner while a pass runs, else the last sync's time (nil
    /// before the first) with Sync Now. So a first sync that keeps failing
    /// shows Sync Now between its tries. Nil while sync is off or paused,
    /// whose sentence shows instead. With no pass running, what waits to go
    /// up (its next try, say) and a recording that downloads show their
    /// counts beside Sync Now, as on the iPhone: the time alone would read
    /// as all sent.
    func line(traffic: NoteSyncTraffic, isRunning: Bool, isSyncingNow: Bool) -> NoteSyncLine? {
        let lastSynced: Date?
        switch self {
        case .off, .paused: return nil
        case .starting, .uploading: lastSynced = nil
        case .upToDate(let date): lastSynced = date
        }
        guard isRunning || isSyncingNow else {
            return traffic.isEmpty ? .upToDate(lastSynced) : .syncing(traffic)
        }
        return .make(
            accountNeedsAttention: false, isOnline: true, isStorageFull: false, failingNotes: 0,
            pendingUploads: traffic.up, pendingDownloads: traffic.down,
            isWorking: isSyncingNow || lastSynced == nil,
            lastSynced: lastSynced
        )
    }
}

/// Whether CKSyncEngine is fetching or sending now. It says when its own
/// passes begin and end; a fetch or send asked for here also ends when its
/// call returns or throws, so one that failed without a word doesn't read as
/// still running. A send the engine began itself also ends once a fetch
/// asked for here finds nothing left to send.
struct NoteSyncPassActivity {
    private var askedFetches = 0
    private var askedSends = 0
    private var isFetching = false
    private var isSending = false

    var isRunning: Bool { askedFetches > 0 || askedSends > 0 || isFetching || isSending }

    mutating func askedFetchBegan() { askedFetches += 1 }
    mutating func askedFetchEnded(nothingToSend: Bool) {
        askedFetches = max(0, askedFetches - 1)
        if askedFetches == 0 { isFetching = false }
        if nothingToSend { isSending = false }
    }
    mutating func askedSendBegan() { askedSends += 1 }
    mutating func askedSendEnded() {
        askedSends = max(0, askedSends - 1)
        if askedSends == 0 { isSending = false }
    }
    mutating func fetching(_ isOn: Bool) { isFetching = isOn }
    mutating func sending(_ isOn: Bool) { isSending = isOn }
}

struct NoteSyncRemoteChange: Equatable {
    var changed: [UUID] = []
    var purged: [DeletedPipelineHistoryAssets] = []
    /// Records that couldn't be read or applied.
    var skipped = 0
    /// The notes of those records, so an engine knows which copies it may
    /// not remove (a second Drive copy that wasn't merged).
    var skippedNotes: Set<UUID> = []
    /// What arrived wasn't (all) applied: sync stopped, the store wasn't
    /// ready, or it couldn't save. An engine that keeps its own position
    /// reads the same changes again rather than move past them.
    var notTaken = false

    /// What changed, so "nothing changed" (`== NoteSyncRemoteChange()`)
    /// still reads true for changes not taken.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.changed == rhs.changed && lhs.purged == rhs.purged
            && lhs.skipped == rhs.skipped && lhs.skippedNotes == rhs.skippedNotes
    }
}

/// Decides what to send and applies what arrives. It knows nothing about
/// CloudKit: the engine adapter turns its records into `CKRecord`s.
@MainActor
final class NoteSyncCoordinator {
    private let store: NoteSyncLocalStore
    private let engine: NoteSyncEngineClient
    private let now: () -> Date
    private let localAudioURL: (String) -> URL?
    private let hashFile: (URL) async throws -> String
    /// Notes of the first upload whose text, or whose audio, isn't up yet.
    private var uploadWaitingText: Set<UUID> = []
    private var uploadWaitingAudio: Set<UUID> = []
    var firstUploadWaiting: Set<UUID> { uploadWaitingText.union(uploadWaitingAudio) }
    /// The first upload is running, whatever the line shows: what it waits
    /// for is counted while notes that couldn't sync show first (#815), or a
    /// notice (offline, an account to look at) does. It ends once nothing
    /// is left to send, or when the account changes or iCloud data is
    /// deleted.
    private var isFirstUploadRunning = false

    private(set) var status: NoteSyncStatus = .starting {
        didSet {
            if status != oldValue { onStatusChange?(status) }
        }
    }
    var onStatusChange: ((NoteSyncStatus) -> Void)?
    /// How many notes this Mac still sends, with their recordings (#1032).
    /// A recording only being checked against iCloud isn't one.
    private(set) var sendingCount = 0 {
        didSet {
            if sendingCount != oldValue { onTrafficChange?() }
        }
    }
    /// Notes the engine knows it is about to read. Only Drive lists them
    /// first; CKSyncEngine hands notes over without saying how many come.
    private(set) var comingNotes: Set<UUID> = [] {
        didSet {
            if comingNotes != oldValue { onTrafficChange?() }
        }
    }
    /// The engine reads or sends right now; false between tries.
    private(set) var isEngineBusy = false {
        didSet {
            if isEngineBusy != oldValue { onTrafficChange?() }
        }
    }
    var onTrafficChange: (() -> Void)?
    private var sendingText: Set<UUID> = []
    private var sendingAudio: Set<UUID> = []
    /// Notes whose last part is up and whose marker isn't written yet, so
    /// the count doesn't drop and come back when the marker goes up.
    private var finishingAudio: Set<UUID> = []
    private var isCountScheduled = false
    /// A fetched record couldn't be saved locally while the engine moved
    /// past it, so sync must start over from the beginning.
    var onNeedsFullRefetch: (() -> Void)?
    /// Changes that failed to send, tried again after a wait; ones that
    /// keep failing are given up until their note changes or Sync Now.
    private var saveRetries = NoteSyncRetries<UUID>()
    private var deleteRetries = NoteSyncRetries<UUID>()
    /// Note saves and deletes that failed and aren't confirmed yet (the
    /// retries keep them until they go through or aren't wanted), so they
    /// outlive a relaunch: CKSyncEngine drops a change that failed for good.
    /// Reported when a send, fetch or local change has changed them.
    /// Returns false when they couldn't be kept, so the next change tries
    /// again.
    var onFailedChangesChange: ((NoteSyncFailedChanges) -> Bool)?
    private var reportedFailedChanges = NoteSyncFailedChanges()
    private var audioSaveRetries = NoteSyncRetries<NoteAudioPartID>()
    private var audioDeleteRetries = NoteSyncRetries<NoteAudioPartID>()
    private var quotaRetryPending = false
    /// Notes whose parts in iCloud are being checked, and notes to check
    /// again after the next sync because a check couldn't finish.
    private var audioChecking: Set<UUID> = []
    private var audioToCheck: Set<UUID> = []
    /// Notes whose leftover parts must be looked for, because no marker
    /// names them, with the part keys to remove (nil: every key the note
    /// doesn't use); kept when the lookup failed.
    private var audioToClean: [UUID: Set<String>?] = [:]
    /// Marked notes of the first upload, held back until their marker is
    /// checked: a marker from another account must not reach this one.
    private var savesAfterCheck: Set<UUID> = []
    /// Held notes whose copy there turned out to be the same as here: once
    /// checked they go up only if their marker changed (#1033).
    private var heldButSame: Set<UUID> = []
    /// A check let such notes go without sending: no send will end the first
    /// upload, so the check does.
    private var settlesAfterCheck = false
    /// Set once the controller replaces or drops this coordinator: work
    /// still running (an audio check, a hash) must not touch the store.
    private var isRetired = false
    /// Audio work started so far (checks and clean-ups), for tests to wait on.
    private(set) var lastAudioCheck: Task<Void, Never>?

    /// After an account change or a deletion elsewhere nothing more is sent;
    /// sync starts again only when the user turns it on.
    private var isStopped: Bool {
        if isRetired { return true }
        switch status {
        case .paused(.accountChanged), .paused(.signedOut), .paused(.deletedElsewhere): return true
        default: return false
        }
    }

    init(
        store: NoteSyncLocalStore,
        engine: NoteSyncEngineClient,
        now: @escaping () -> Date = Date.init,
        localAudioURL: @escaping (String) -> URL? = { _ in nil },
        hashFile: @escaping (URL) async throws -> String = NoteSyncCoordinator.hashOffMain
    ) {
        self.store = store
        self.engine = engine
        self.now = now
        self.localAudioURL = localAudioURL
        self.hashFile = hashFile
    }

    nonisolated static func hashOffMain(_ url: URL) async throws -> String {
        try await Task.detached(priority: .utility) { try NoteAudioParts.sha256(of: url) }.value
    }

    /// Queues every settled note on this Mac, for turning sync on. The ones
    /// the first read finds there unchanged leave the queue again
    /// (`alreadyThere`), so a read that fails never drops one. Audio
    /// is checked against iCloud first: parts already there aren't sent
    /// again, and a marker left from audio iCloud no longer has is cleared.
    func startInitialUpload() {
        let notes = store.audioSyncSnapshots()
        let ids = notes.map(\.id)
        uploadWaitingText = Set(ids)
        savesAfterCheck = Set(notes.filter { $0.manifest != nil }.map(\.id))
        engine.enqueueSaves(ids.filter { !savesAfterCheck.contains($0) })
        uploadWaitingAudio = Set(notes.filter { $0.manifest == nil && usableAudio($0) != nil }.map(\.id))
        status = ids.isEmpty ? .starting : .uploading
        isFirstUploadRunning = !ids.isEmpty
        countSending()
        print("[NoteSync] Queued \(ids.count) notes for the first upload")
        checkAudioSoon(ids, verifyMarked: true, snapshots: notes)
    }

    /// After a relaunch: audio that isn't marked as in iCloud and isn't
    /// waiting to go up, such as audio whose last part went up just before
    /// the app quit. What the engine kept queued from before counts at once.
    func resumeAudioUploads() {
        countSending()
        let notes = store.audioSyncSnapshots()
        checkAudioSoon(notes.map(\.id), verifyMarked: false, snapshots: notes)
    }

    /// A note that changed: its audio, when it isn't in iCloud yet, is
    /// checked against iCloud and the missing parts sent. A note already
    /// being checked is checked again afterward.
    func queueAudioUploads(for ids: [UUID]) {
        guard !isStopped else { return }
        let busy = notesWithAudioInFlight()
        var check: [UUID] = []
        for id in ids where !busy.contains(id) && !audioToCheck.contains(id) {
            if audioChecking.contains(id) {
                // The running check may have read the note before this
                // change: check it again afterward.
                audioToCheck.insert(id)
                continue
            }
            guard store.audioManifest(id: id) == nil, usableAudio(id) != nil else { continue }
            check.append(id)
        }
        checkAudioSoon(check, verifyMarked: false)
    }

    /// Counts again what waits to go up: note saves and recording parts in
    /// the engine, ones that failed and wait for their next try, and notes
    /// held until their marker is checked. Reading a
    /// long queue takes a while, so everything that changes in one turn of
    /// the main loop is counted once, after it.
    private func countSending() {
        guard !isCountScheduled else { return }
        isCountScheduled = true
        DispatchQueue.main.async { [weak self] in self?.countSendingNow() }
    }

    private func countSendingNow() {
        isCountScheduled = false
        if isStopped {
            sendingText = []
            sendingAudio = []
        } else {
            let waiting = engine.notesWaitingToGoUp()
            sendingText = waiting.text.union(savesAfterCheck).union(saveRetries.waiting)
            sendingAudio = waiting.audio.union(finishingAudio)
                .union(audioSaveRetries.waiting.map(\.noteID))
        }
        sendingCount = sendingText.union(sendingAudio).count
    }

    /// A note's text went up: counted at once, without reading the engine's
    /// queue for every note.
    private func textSent(_ id: UUID) {
        guard sendingText.remove(id) != nil, !sendingAudio.contains(id) else { return }
        sendingCount -= 1
    }

    func handleEngineBusy(_ isBusy: Bool) {
        guard !isRetired else { return }
        isEngineBusy = isBusy
    }

    /// The notes the Drive engine still has to read; empty once it's done.
    func handleNotesComing(_ ids: Set<UUID>) {
        guard !isStopped else { return }
        comingNotes = ids
    }

    /// Queues note saves, except notes held until their audio check ends.
    private func enqueueNoteSaves(_ ids: [UUID]) {
        let ready = ids.filter { !savesAfterCheck.contains($0) }
        if !ready.isEmpty { engine.enqueueSaves(ready) }
    }

    /// Notes with parts waiting in the engine or waiting for a retry.
    private func notesWithAudioInFlight() -> Set<UUID> {
        Set(engine.pendingAudioSaves().map(\.noteID)).union(audioSaveRetries.waiting.map(\.noteID))
    }

    private func localAudio(_ id: UUID) -> NoteSyncLocalAudio? {
        guard store.isSyncable(id: id) else { return nil }
        return store.localAudioFile(id: id, resolve: localAudioURL)
    }

    /// The local audio when it has bytes to send; an empty file counts as
    /// no file.
    private func usableAudio(_ id: UUID) -> NoteSyncLocalAudio? {
        localAudio(id).flatMap { $0.partCount > 0 ? $0 : nil }
    }

    private func usableAudio(_ note: NoteAudioSyncSnapshot) -> NoteSyncLocalAudio? {
        NoteSyncLocalAudio.find(named: note.audioFileName, resolve: localAudioURL).flatMap { $0.partCount > 0 ? $0 : nil }
    }

    /// Runs audio work in the background. `lastAudioCheck` then finishes
    /// once this and all earlier work did: one change can start a check and
    /// a clean-up, and a test waits on both.
    private func startAudioWork(_ work: @escaping @MainActor () async -> Void) {
        let earlier = lastAudioCheck
        lastAudioCheck = Task {
            await work()
            await earlier?.value
        }
    }

    private func checkAudioSoon(_ ids: [UUID], verifyMarked: Bool, snapshots: [NoteAudioSyncSnapshot]? = nil) {
        guard !ids.isEmpty, !isStopped else { return }
        startAudioWork {
            await self.checkAudio(ids, verifyMarked: verifyMarked, snapshots: snapshots)
            guard self.settlesAfterCheck else { return }
            self.settlesAfterCheck = false
            if self.engine.pendingChangeCount() == 0 { self.handleFetchFinished(pending: 0) }
        }
    }

    /// One note's audio as a check sees it: the file here, or only the
    /// marker for audio another Mac recorded.
    private struct AudioToCheck {
        let id: UUID
        let file: NoteSyncLocalAudio?
        let manifest: NoteAudioManifest?
        /// The SHA-256 naming the parts: the marker's, or the local file's.
        let sha256: String
        let count: Int

        var parts: [NoteAudioPartID] { NoteAudioPartID.parts(of: id, sha256: sha256, count: count) }
    }

    /// Compares each note's audio with the parts iCloud holds. Missing parts
    /// are sent; when every part is there the marker is written. With
    /// `verifyMarked`, audio already marked is checked too, including audio
    /// that isn't on this Mac, and a marker iCloud can't back is cleared.
    /// Notes whose part names are known are checked first, together; then
    /// each other file is read and its parts sent before the next is read.
    /// `snapshots` (turn-on, launch): every note's state, read in one fetch
    /// rather than note by note; a note missing from them is read alone.
    func checkAudio(_ ids: [UUID], verifyMarked: Bool, snapshots: [NoteAudioSyncSnapshot]? = nil) async {
        guard !isStopped else { return }
        let snapshots = snapshots.map { Dictionary($0.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        let busy = notesWithAudioInFlight()
        var named: [AudioToCheck] = []
        var unread: [(id: UUID, file: NoteSyncLocalAudio)] = []
        var release: [UUID] = []
        for id in ids {
            if busy.contains(id) || audioChecking.contains(id) {
                // Checked later: a held note keeps waiting for that.
                if audioChecking.contains(id) || savesAfterCheck.contains(id) { audioToCheck.insert(id) }
                continue
            }
            let note = snapshots?[id]
            let manifest = note.map(\.manifest) ?? store.audioManifest(id: id)
            let file = note.map(usableAudio) ?? usableAudio(id)
            if let manifest, verifyMarked, manifest.parts > 0 {
                named.append(AudioToCheck(id: id, file: file, manifest: manifest, sha256: manifest.sha256, count: manifest.parts))
            } else if manifest == nil, let file {
                if let key = note.map(\.uploadKey) ?? store.audioUploadKey(id: id) {
                    named.append(AudioToCheck(id: id, file: file, manifest: nil, sha256: key, count: file.partCount))
                } else {
                    unread.append((id, file))
                }
            } else if savesAfterCheck.contains(id) {
                // Nothing to check: it goes up as it is.
                release.append(id)
            }
        }
        releaseHeldNotes(release)
        let checking = Set(named.map(\.id) + unread.map(\.id))
        guard !checking.isEmpty else { return }
        audioChecking.formUnion(checking)
        defer { audioChecking.subtract(checking) }
        var remaining = checking
        if !named.isEmpty {
            guard let toRead = await settleAudio(named) else {
                if !isStopped { audioToCheck.formUnion(remaining) }
                return
            }
            remaining.subtract(named.map(\.id))
            // A marker iCloud couldn't back: the file here is read and sent
            // under its own name.
            for id in toRead {
                guard let file = usableAudio(id) else { continue }
                unread.append((id, file))
                remaining.insert(id)
            }
        }
        for note in unread {
            guard !isStopped else { return }
            guard let sha256 = await uploadKey(note.id, file: note.file) else {
                guard !isStopped else { return }
                remaining.remove(note.id)
                if store.noteExists(id: note.id) != false { audioToCheck.insert(note.id) }
                continue
            }
            guard await settleAudio([AudioToCheck(
                id: note.id, file: note.file, manifest: nil, sha256: sha256, count: note.file.partCount
            )]) != nil else {
                if !isStopped { audioToCheck.formUnion(remaining) }
                return
            }
            remaining.remove(note.id)
        }
    }

    /// The notes among `ids` whose marker iCloud backs with every part, and
    /// whose note in iCloud names that same marker, asked now (#839): parts
    /// alone may be an upload whose note never went up.
    /// A note with no marker, with audio in flight, or being checked is left out.
    /// A missing part starts the existing repair (`handleAudioMissing`) and the
    /// note is left out. iCloud's note naming no marker or another one leaves
    /// the note out and starts nothing. Nil when iCloud couldn't be asked
    /// (sync stopped, a thrown error, a read that timed out): that says
    /// nothing about any of the notes. A note one of whose parts iCloud
    /// wouldn't read for that record alone (#846) is left out too, starting
    /// nothing, so the caller lets it wait like an unconfirmed note while the
    /// rest go ahead; a missing part still starts the repair. The rule is
    /// `NoteAudioOffloadPolicy.isConfirmedInICloud`.
    /// Nothing else changes: removing this Mac's copy of a recording relies
    /// on the answer, so a note that changed while iCloud answered is left
    /// out too.
    func confirmAudioInICloud(_ ids: [UUID]) async -> Set<UUID>? {
        guard !isStopped else { return nil }
        let unsettled = notesWithUnsettledAudio()
        var asked: [UUID: NoteAudioManifest] = [:]
        for id in Set(ids) where !unsettled.contains(id) {
            // An empty recording has no part to confirm.
            guard let manifest = store.audioManifest(id: id), manifest.parts > 0 else { continue }
            asked[id] = manifest
        }
        guard !asked.isEmpty else { return [] }
        func parts(_ id: UUID, _ manifest: NoteAudioManifest) -> [NoteAudioPartID] {
            NoteAudioPartID.parts(of: id, sha256: manifest.sha256, count: manifest.parts)
        }
        let lookup: NoteAudioPartsLookup
        let notesInICloud: [UUID: NoteAudioInICloud]
        do {
            // A part iCloud wouldn't read leaves only its note out (#846), so
            // one bad record can't hold up every pass.
            lookup = try await engine.lookUpAudioParts(asked.flatMap { parts($0.key, $0.value) })
            // Time-limited: a stalled read would hold up every later pass.
            // A note with an unread part is left out below, so it isn't asked.
            let readable = asked.filter { !parts($0.key, $0.value).contains(where: lookup.unread.contains) }
            notesInICloud = readable.isEmpty
                ? [:]
                : try await engine.audioOfNotesInICloud(Set(readable.keys), timeLimited: true)
        } catch {
            print("[NoteSync] Couldn't confirm audio in iCloud")
            return nil
        }
        guard !isStopped else { return nil }
        let unsettledNow = notesWithUnsettledAudio()
        var confirmed: Set<UUID> = []
        if !lookup.unread.isEmpty {
            print("[NoteSync] Couldn't read \(lookup.unread.count) audio part(s) in iCloud")
        }
        for (id, manifest) in asked {
            guard !unsettledNow.contains(id), store.audioManifest(id: id) == manifest else { continue }
            let noteParts = parts(id, manifest)
            // A part iCloud said it doesn't have: the note isn't backed.
            if !lookup.missing(of: noteParts).isEmpty {
                handleAudioMissing(noteID: id)
                continue
            }
            // An unread part says nothing: neither confirmed nor missing.
            guard !lookup.hasUnread(in: noteParts) else { continue }
            var serverMarker: NoteAudioManifest?
            if case .marker(let marker)? = notesInICloud[id] { serverMarker = marker }
            if NoteAudioOffloadPolicy.isConfirmedInICloud(local: manifest, partsPresent: true, serverMarker: serverMarker) {
                confirmed.insert(id)
            }
        }
        return confirmed
    }

    /// Notes this Mac deleted for good whose delete iCloud hasn't confirmed:
    /// waiting in the engine or in the retries, including given-up ones.
    var noteDeletesOwed: Set<UUID> {
        Set(engine.pendingNoteDeletes())
            .union(deleteRetries.unconfirmed)
            .union(deleteRetries.givenUp)
    }

    /// Notes whose audio isn't settled: parts going up or waiting to be
    /// deleted, the note waiting to be deleted, or a check running or owed.
    private func notesWithUnsettledAudio() -> Set<UUID> {
        notesWithAudioInFlight()
            .union(engine.pendingAudioDeletes().map(\.noteID))
            .union(audioDeleteRetries.waiting.map(\.noteID))
            .union(engine.pendingNoteDeletes())
            .union(audioChecking)
            .union(audioToCheck)
            .union(savesAfterCheck)
    }

    /// Held notes go up now, with whatever marker remains.
    private func releaseHeldNotes(_ ids: [UUID]) {
        guard !ids.isEmpty, !isStopped else { return }
        savesAfterCheck.subtract(ids)
        let same = heldButSame.intersection(ids)
        heldButSame.subtract(ids)
        let send = ids.filter { !same.contains($0) }
        if !send.isEmpty { engine.enqueueSaves(send) }
        if !same.isEmpty {
            uploadWaitingText.subtract(same)
            settlesAfterCheck = true
            reportUploadProgress()
        }
        countSending()
    }

    /// Notes of the first upload the read found there exactly as they are
    /// here: their text isn't sent (#1033). Held ones still wait for their
    /// marker's check, which sends them if the marker changes.
    private func alreadyThere(_ ids: [UUID]) {
        let same = ids.filter(uploadWaitingText.contains)
        guard !same.isEmpty else { return }
        heldButSame.formUnion(same.filter(savesAfterCheck.contains))
        let queued = same.filter { !savesAfterCheck.contains($0) }
        guard !queued.isEmpty else { return }
        engine.cancelSaves(queued)
        uploadWaitingText.subtract(queued)
        reportUploadProgress()
    }

    /// Looks the notes' parts up and acts on what is missing: sends it, or
    /// marks audio that is all there, or clears a marker iCloud can't back.
    /// Returns the notes whose file here must be read (an unbacked marker),
    /// or nil when the lookup failed or sync stopped.
    private func settleAudio(_ notes: [AudioToCheck]) async -> [UUID]? {
        // A part this note's file needs is never deleted: a delete waiting
        // for it (an earlier file with the same bytes) is dropped.
        let needed = notes.filter { $0.manifest == nil }.flatMap(\.parts)
        if !needed.isEmpty {
            engine.cancelAudioDeletes(needed)
            for part in needed { audioDeleteRetries.forget(part) }
        }
        let lookup: NoteAudioPartsLookup
        do {
            // A part iCloud wouldn't read leaves only its note to be checked
            // again (#853), so one bad record can't hold up every note.
            lookup = try await engine.lookUpAudioParts(notes.flatMap(\.parts))
        } catch {
            print("[NoteSync] Couldn't check audio in iCloud")
            return nil
        }
        guard !isStopped else { return nil }
        let found = lookup.found
        if !lookup.unread.isEmpty {
            print("[NoteSync] Couldn't read \(lookup.unread.count) audio part(s) in iCloud")
        }
        let busyNow = notesWithAudioInFlight()
        var send: [NoteAudioPartID] = []
        var marked: [UUID] = []
        var unmarked: [UUID] = []
        var recheck: Set<UUID> = []
        // Checked again for a part iCloud wouldn't read; its text still goes up.
        var unreadNotes: Set<UUID> = []
        var toRead: [UUID] = []
        for note in notes {
            // The note may have changed while iCloud answered: it is
            // checked again after the next sync.
            guard !busyNow.contains(note.id), usableAudio(note.id) == note.file,
                  store.audioManifest(id: note.id) == note.manifest,
                  note.manifest != nil || store.audioUploadKey(id: note.id) == note.sha256 else {
                if store.noteExists(id: note.id) != false { recheck.insert(note.id) }
                continue
            }
            let noteParts = note.parts
            let missing = lookup.missing(of: noteParts)
            // iCloud said nothing about an unread part: the note is checked
            // again after the next sync.
            let hasUnread = lookup.hasUnread(in: noteParts)
            if hasUnread { unreadNotes.insert(note.id) }
            if missing.isEmpty {
                guard !hasUnread else { continue }
                if note.manifest == nil, let file = note.file {
                    let manifest = NoteAudioManifest(
                        sha256: note.sha256,
                        bytes: file.bytes,
                        partSize: NoteAudioParts.partSize,
                        parts: note.count
                    )
                    do {
                        try store.setAudioManifest(manifest, id: note.id)
                        marked.append(note.id)
                    } catch {
                        print("[NoteSync] Couldn't record uploaded audio")
                    }
                }
                continue
            }
            if note.manifest != nil {
                do {
                    try store.setAudioManifest(nil, id: note.id)
                    unmarked.append(note.id)
                } catch {
                    print("[NoteSync] Couldn't clear an audio marker")
                    continue
                }
                // Audio that isn't here can't be sent; only its marker goes.
                // A file here is read again rather than taken for the marked
                // one, so its parts are named after its own bytes.
                if note.file != nil, (try? store.setAudioUploadKey(nil, id: note.id)) != nil {
                    toRead.append(note.id)
                }
                continue
            }
            send += missing.filter { !audioSaveRetries.givenUp.contains($0) }
        }
        audioToCheck.formUnion(recheck.union(unreadNotes))
        if !send.isEmpty {
            engine.enqueueAudioSaves(send)
            print("[NoteSync] Queued \(send.count) audio parts iCloud doesn't have")
        }
        // The note goes up again so other Macs see its marker change.
        heldButSame.subtract(marked + unmarked)
        enqueueNoteSaves(marked + unmarked)
        // A note held for an unread part goes up now: its marker is unchanged,
        // and a read that keeps failing mustn't keep its text from iCloud.
        let checked = notes.map(\.id).filter { !recheck.contains($0) }
        releaseHeldNotes(checked.filter(savesAfterCheck.contains))
        if !unmarked.isEmpty {
            if isFirstUploadRunning {
                uploadWaitingAudio.formUnion(unmarked.filter { usableAudio($0) != nil })
            }
            print("[NoteSync] Cleared \(unmarked.count) audio markers iCloud couldn't back")
        }
        if !marked.isEmpty {
            uploadWaitingAudio.subtract(marked)
            reportUploadProgress()
        }
        countSending()
        return toRead
    }

    /// The SHA-256 naming this file's parts: kept from an earlier read, or
    /// read now off the main thread and kept. Nil when the file can't be
    /// read or the note changed meanwhile.
    private func uploadKey(_ id: UUID, file: NoteSyncLocalAudio) async -> String? {
        if let key = store.audioUploadKey(id: id) { return key }
        let sha256: String
        do {
            sha256 = try await hashFile(file.url)
        } catch {
            print("[NoteSync] Couldn't read audio to upload it")
            return nil
        }
        guard !isStopped, usableAudio(id) == file, store.audioManifest(id: id) == nil else { return nil }
        if let key = store.audioUploadKey(id: id) { return key }
        do {
            try store.setAudioUploadKey(sha256, id: id)
        } catch {
            print("[NoteSync] Couldn't record audio to upload")
            return nil
        }
        return sha256
    }

    private func cleanUpAudioSoon(_ targets: [UUID: Set<String>?]) {
        guard !targets.isEmpty, !isStopped else { return }
        startAudioWork { await self.cleanUpAudio(targets) }
    }

    /// Deletes parts of these notes that nothing uses any more: every part
    /// of a deleted note, or the parts of an earlier file. Used when no
    /// marker names them (another Mac stopped mid-upload, or an upload here
    /// was cut short). It lists the notes' parts in iCloud, never the audio.
    /// A key set limits it to those keys (what this Mac sent); nil, for a
    /// deleted note, removes every key, but not once the note is back.
    func cleanUpAudio(_ targets: [UUID: Set<String>?]) async {
        guard !isStopped else { return }
        let found: [NoteAudioPartID]
        do {
            found = try await engine.audioParts(ofNotes: Set(targets.keys))
        } catch {
            if !isStopped { mergeCleanUp(targets) }
            print("[NoteSync] Couldn't look for leftover audio")
            return
        }
        guard !isStopped else { return }
        // A note being checked may be about to use some of these parts.
        let checkingNow = Set(targets.keys).intersection(audioChecking)
        mergeCleanUp(targets.filter { checkingNow.contains($0.key) })
        let pending = Set(engine.pendingAudioSaves())
        // The keys a note still uses, read once per note that needs them.
        var used: [UUID: Set<String>] = [:]
        func usedKeys(_ id: UUID) -> Set<String> {
            if let keys = used[id] { return keys }
            let keys = Self.usedAudioKeys(manifest: store.audioManifest(id: id), uploadKey: store.audioUploadKey(id: id))
            used[id] = keys
            return keys
        }
        var exists: [UUID: Bool?] = [:]
        let leftover = found.filter { part in
            guard !checkingNow.contains(part.noteID), !pending.contains(part) else { return false }
            guard case .some(.some(let keys)) = targets[part.noteID] else {
                // A deleted note: every part, unless it came back (another
                // Mac edited it), when the other Mac may be uploading.
                // A note that can't be read counts as here, and is looked
                // at again after a later sync.
                if exists[part.noteID] == nil { exists[part.noteID] = store.noteExists(id: part.noteID) }
                return exists[part.noteID] == .some(false)
            }
            return keys.contains(part.key) && !usedKeys(part.noteID).contains(part.key)
        }
        mergeCleanUp(targets.filter { exists[$0.key] == .some(nil) })
        if !leftover.isEmpty {
            engine.enqueueAudioDeletes(leftover)
            print("[NoteSync] Deleting \(leftover.count) leftover audio parts")
        }
    }

    /// Another Mac's new audio file replaced the one this Mac was sending
    /// (a fetch or a conflict merge cleared the upload key): only what this
    /// Mac sent goes; the other Mac's upload of the new file stays.
    private func cleanUpsForClearedUploads() -> [UUID: Set<String>?] {
        store.takeClearedAudioUploadKeys().mapValues { [NoteAudioPartID.key(sha256: $0)] }
    }

    /// Adds clean-ups to retry; "every unused key" wins over a key set.
    private func mergeCleanUp(_ targets: [UUID: Set<String>?]) {
        for (id, keys) in targets {
            switch (audioToClean[id], keys) {
            case (.none, _):
                audioToClean[id] = keys
            case (.some(.some(let earlier)), .some(let more)):
                audioToClean[id] = earlier.union(more)
            default:
                audioToClean[id] = .some(nil)
            }
        }
    }

    /// Stops this Mac's work on a note's audio: waiting parts are cancelled
    /// and retries forgotten. Returns the keys of the parts it was sending
    /// (waiting, to retry, or given up), some of which may be in iCloud.
    private func stopAudioWork(on id: UUID, pending: [NoteAudioPartID]) -> Set<String> {
        let waiting = pending.filter { $0.noteID == id }
        if !waiting.isEmpty { engine.cancelAudioSaves(noteID: id) }
        let retrying = audioSaveRetries.waiting.union(audioSaveRetries.givenUp).filter { $0.noteID == id }
        audioSaveRetries.forget { $0.noteID == id }
        return Set((waiting + retrying).map(\.key))
    }

    /// What to delete for audio a note no longer uses: the parts its marker
    /// names, and whether others may be in iCloud that only a lookup finds
    /// (no marker, or an upload in progress).
    private func audioToDelete(of id: UUID, _ audio: NoteAudioSyncState?, wasSending: Bool) -> (parts: [NoteAudioPartID], lookUp: Bool) {
        guard let audio else { return ([], wasSending) }
        let parts = audio.manifest?.partIDs(noteID: id) ?? []
        let uploadUnmarked = audio.uploadKey != nil && audio.uploadKey != audio.manifest?.sha256
        return (parts, audio.manifest == nil || uploadUnmarked || wasSending)
    }

    /// A deleted note: nothing more goes up, and its parts are deleted.
    private func dropAudio(of id: UUID, _ audio: NoteAudioSyncState?, pending: [NoteAudioPartID]) -> (parts: [NoteAudioPartID], lookUp: Bool) {
        let wasSending = !stopAudioWork(on: id, pending: pending).isEmpty
        audioToCheck.remove(id)
        savesAfterCheck.remove(id)
        heldButSame.remove(id)
        uploadWaitingText.remove(id)
        uploadWaitingAudio.remove(id)
        return audioToDelete(of: id, audio, wasSending: wasSending)
    }

    /// During the first upload, notes that couldn't sync show ahead of it,
    /// the order both apps use (`NoteSyncLine`); it shows again once they
    /// go up.
    private func reportUploadProgress() {
        guard isFirstUploadRunning else { return }
        // A notice (a full iCloud, an account, offline) stays until it clears.
        switch status {
        case .uploading, .paused(.notesFailed): break
        default: return
        }
        status = firstUploadLine
    }

    /// The first upload's line: notes that couldn't sync, else that it runs.
    /// Failed notes stay shown while a retry of theirs is in flight, so the
    /// line doesn't flip back and forth at every retry.
    private var firstUploadLine: NoteSyncStatus {
        let failing = failingNotes
        if failing.count > 0 {
            return .paused(.notesFailed(count: failing.count, willRetry: failing.willRetry))
        }
        if case .paused(.notesFailed) = status,
           !saveRetries.unconfirmed.isEmpty || !audioSaveRetries.unconfirmed.isEmpty {
            return status
        }
        return .uploading
    }

    /// After a notice clears: the first upload's line while it still runs,
    /// else starting, until the next fetch settles the status.
    private func showUploadOrStarting() {
        status = isFirstUploadRunning && !firstUploadWaiting.isEmpty ? firstUploadLine : .starting
    }

    func handleLocalChanges(_ changes: [PipelineHistoryChange]) {
        guard !isStopped else { return }
        var saves: [UUID] = []
        var deletes: [UUID] = []
        var audioDeletes: [NoteAudioPartID] = []
        var lookUp: [UUID] = []
        var keyedLookUp: [UUID: Set<String>?] = [:]
        var pending: [NoteAudioPartID]?
        for change in changes {
            switch change {
            case .saved(let id):
                // An edit sends its note again and tries its given-up
                // audio again; parts still waiting keep their wait. Its new
                // save is queued in the engine, which keeps it; a note not
                // settled yet (retranscribing, say) isn't shown as failing,
                // but keeps its save owed until it settles.
                for part in audioSaveRetries.givenUp where part.noteID == id {
                    audioSaveRetries.forget(part)
                }
                heldButSame.remove(id)
                let owed = saveRetries.unconfirmed.contains(id)
                saveRetries.forget(id)
                if store.isSyncable(id: id) {
                    saves.append(id)
                } else if owed {
                    saveRetries.remember(id)
                }
            case .deleted(let id, let wasSynced, let audio):
                saveRetries.forget(id)
                deleteRetries.forget(id)
                if wasSynced { deletes.append(id) }
                // Parts still waiting never go up; parts already sent are
                // deleted.
                if pending == nil { pending = engine.pendingAudioSaves() }
                let drop = dropAudio(of: id, audio, pending: pending ?? [])
                audioDeletes += drop.parts
                if drop.lookUp { lookUp.append(id) }
            case .audioReplaced(let id, let previous):
                // The earlier file's parts go. The deletes wait in the
                // engine, so a quit doesn't lose them; if the new file has
                // the same bytes, its check drops them before they're sent.
                if pending == nil { pending = engine.pendingAudioSaves() }
                let sending = stopAudioWork(on: id, pending: pending ?? [])
                let sent = sending.union([previous.uploadKey].compactMap { $0.map(NoteAudioPartID.key(sha256:)) })
                let drop = audioToDelete(of: id, previous, wasSending: !sending.isEmpty)
                audioDeletes += drop.parts
                // The note is still here, so only what this Mac sent is
                // looked for: another Mac's upload for it stays.
                if drop.lookUp, !sent.isEmpty { keyedLookUp[id] = sent }
            }
        }
        // An edit tries a failing note again from the start, so the line may change.
        reportUploadProgress()
        if !saves.isEmpty {
            enqueueNoteSaves(saves)
            queueAudioUploads(for: saves)
        }
        if !deletes.isEmpty { engine.enqueueDeletes(deletes) }
        if !audioDeletes.isEmpty { engine.enqueueAudioDeletes(audioDeletes) }
        reportFailedChanges()
        countSending()
        var cleanUps = keyedLookUp
        for id in lookUp { cleanUps[id] = .some(nil) }
        cleanUpAudioSoon(cleanUps)
    }

    /// The record to send for `id`, or nil when the note is gone or still
    /// in progress (its pending change is then dropped).
    func outgoing(for id: UUID) -> NoteSyncOutgoing? {
        guard !isStopped else { return nil }
        guard store.isSyncable(id: id), let record = store.syncRecord(id: id) else {
            // The engine drops the save without a word. A failed one of a
            // note gone ends; one of a note not settled (or not readable
            // right now) stays kept, and goes once the note saves again.
            if store.noteExists(id: id) == false { saveRetries.forget(id) }
            return nil
        }
        return NoteSyncOutgoing(record: record, systemFields: store.syncSystemFields(id: id))
    }

    func handleSaved(id: UUID, systemFields: Data) {
        guard !isStopped else { return }
        switch store.noteExists(id: id) {
        case false?:
            // Deleted here while its upload was in flight: the delete is
            // kept until it goes through.
            saveRetries.forget(id)
            deleteRetries.remember(id)
            engine.enqueueDeletes([id])
            textSent(id)
            return
        case nil:
            // Can't tell: it went up all the same, and the next save
            // records its change tag.
            saveRetries.forget(id)
            uploadWaitingText.remove(id)
            textSent(id)
            reportUploadProgress()
            return
        case true?:
            break
        }
        do {
            try store.setSyncSystemFields(systemFields, id: id)
        } catch {
            // Without its change tag the next save conflicts and merges, so
            // the note isn't lost; it just isn't counted as uploaded. A kept
            // save stays kept, so the next launch sends it and records it.
            print("[NoteSync] Couldn't record an uploaded note")
            return
        }
        saveRetries.forget(id)
        uploadWaitingText.remove(id)
        textSent(id)
        reportUploadProgress()
    }

    /// The part to send, or nil when it is stale: sync stopped, the audio
    /// is gone or already in iCloud, the part was named for another file,
    /// or the index is past the end.
    func outgoingAudio(for part: NoteAudioPartID) -> NoteSyncOutgoingAudio? {
        guard !isStopped, store.audioManifest(id: part.noteID) == nil,
              let file = usableAudio(part.noteID),
              part.index < file.partCount,
              let key = store.audioUploadKey(id: part.noteID),
              NoteAudioPartID.key(sha256: key) == part.key else { return nil }
        return NoteSyncOutgoingAudio(part: part, fileURL: file.url, byteCount: file.bytes)
    }

    /// These parts are up, and `handleAudioPartSaved` follows for each: their
    /// notes stay counted until then.
    func handleAudioPartsWentUp(_ parts: [NoteAudioPartID]) {
        finishingAudio.formUnion(parts.map(\.noteID))
    }

    /// After the last part of a note is up, checks that iCloud holds every
    /// part and writes the marker.
    func handleAudioPartSaved(_ part: NoteAudioPartID) async {
        let id = part.noteID
        finishingAudio.insert(id)
        defer {
            finishingAudio.remove(id)
            countSending()
        }
        audioSaveRetries.forget(part)
        guard !isStopped else { return }
        reportUploadProgress()
        switch store.noteExists(id: id) {
        case false?:
            // Deleted here while the part was in flight.
            engine.enqueueAudioDeletes([part])
            return
        case nil:
            // Can't tell: checked again after the next sync.
            audioToCheck.insert(id)
            return
        case true?:
            break
        }
        guard !notesWithAudioInFlight().contains(id) else { return }
        await checkAudio([id], verifyMarked: false)
    }

    /// A download found a part of this note's audio missing. A note's audio
    /// never changes, so the parts were deleted: a delete sent before the
    /// note came back (edited on another Mac) can't be recalled. The marker
    /// is checked, and one iCloud can't back is cleared so the Mac with the
    /// file sends it again.
    func handleAudioMissing(noteID: UUID) {
        checkAudioSoon([noteID], verifyMarked: true)
    }

    func handleAudioSendFailures(_ failures: [NoteAudioSendFailure]) {
        guard !isStopped else { return }
        let time = now()
        var quotaCount = 0
        var offline = false
        var account = false
        for failure in failures {
            switch failure {
            case .quotaExceeded(let part):
                quotaCount += 1
                quotaRetryPending = true
                audioSaveRetries.failed(part, at: time, keepTrying: true)
            case .network:
                offline = true
            case .accountNeedsAttention:
                account = true
            case .failed(let part):
                audioSaveRetries.failed(part, at: time)
                if audioSaveRetries.givenUp.contains(part) {
                    print("[NoteSync] Stopped retrying an audio part")
                }
            case .deleteFailed(let part):
                audioDeleteRetries.failed(part, at: time, keepTrying: true)
            }
        }
        countSending()
        setFailureStatus(quotaCount: quotaCount, account: account, offline: offline)
        if !failures.isEmpty {
            print("[NoteSync] \(failures.count) audio changes failed to send")
        }
    }

    /// A full iCloud outranks an account to look at, which outranks being
    /// offline (`NoteSyncProblem`, shared with the iPhone, #283).
    private func setFailureStatus(quotaCount: Int, account: Bool, offline: Bool) {
        // A note given up shows at once, ahead of the first upload's progress.
        reportUploadProgress()
        guard let problem = NoteSyncProblem.mostUrgent(
            storageFull: quotaCount > 0, accountNeedsAttention: account, offline: offline
        ) else { return }
        show(problem, quotaPending: quotaCount)
    }

    /// Offline never replaces a full iCloud or an account to look at: coming
    /// back online would clear a notice that still applies.
    private func showOffline() {
        show(.offline)
    }

    /// Shows `problem` unless one that outranks it is already shown.
    private func show(_ problem: NoteSyncProblem, quotaPending: Int = 0) {
        if let shown = shownProblem, shown.outranks(problem) { return }
        switch problem {
        case .storageFull: status = .paused(.quotaExceeded(pending: quotaPending))
        case .accountNeedsAttention: status = .paused(.accountNeedsAttention)
        case .offline: status = .paused(.offline)
        }
    }

    private var shownProblem: NoteSyncProblem? {
        switch status {
        case .paused(.quotaExceeded): .storageFull
        case .paused(.accountNeedsAttention): .accountNeedsAttention
        case .paused(.offline): .offline
        default: nil
        }
    }

    /// A change went through, so the account works again: the notice gives
    /// way to the upload it interrupted, if any.
    private func accountWorks() {
        guard !isStopped else { return }
        if case .paused(.accountNeedsAttention) = status {
            showUploadOrStarting()
        }
    }

    /// Some of a send went through, so the account works: called before
    /// that send's failures, which may show the notice again.
    func handleChangesWentThrough() {
        accountWorks()
        // A stale part the engine dropped says no more than this.
        countSending()
    }

    /// An audio part delete went through: a retry of it goes.
    func handleAudioPartDeleted(_ part: NoteAudioPartID) {
        audioDeleteRetries.forget(part)
    }

    func handleDeleted(id: UUID) {
        // Went through: a retry of it waiting from an earlier failure goes.
        deleteRetries.forget(id)
        // The note is usually gone already; nothing is left to update then.
        try? store.setSyncSystemFields(nil, id: id)
    }

    func handleSendFailures(_ failures: [NoteSyncSendFailure]) {
        // A send that fails after sync stopped must not swap the stop for
        // a quota or offline pause, which would let sync resume.
        guard !isStopped else { return }
        let time = now()
        var quotaCount = 0
        var offline = false
        var account = false
        var resend: [UUID] = []
        var deletes: [UUID] = []
        for failure in failures {
            switch failure {
            case .serverChanged(let id, let payload, let serverFields):
                switch store.noteExists(id: id) {
                case false?:
                    // Deleted here while the save was in flight: delete the
                    // server copy rather than bring the note back, and keep
                    // that delete until it goes through.
                    saveRetries.forget(id)
                    deleteRetries.remember(id)
                    deletes.append(id)
                    continue
                case nil:
                    // Can't tell: the save is tried again later.
                    saveRetries.failed(id, at: time, keepTrying: true)
                    continue
                case true?:
                    break
                }
                // Without a server copy merged in, the local note never
                // overwrites the server; the next fetch brings the server
                // copy, and the merge sends what this Mac has newer.
                guard let server = payload.flatMap({ try? NoteSyncPayload.decode($0) }),
                      server.noteID == id,
                      let result = try? store.applySynced(server, systemFields: serverFields) else {
                    continue
                }
                if result == .updated(needsUpload: false) {
                    // iCloud's copy matches: nothing of this save is left.
                    saveRetries.forget(id)
                } else {
                    resend.append(id)
                }
            case .quotaExceeded(let id):
                quotaCount += 1
                quotaRetryPending = true
                saveRetries.failed(id, at: time, keepTrying: true)
            case .network:
                offline = true
            case .accountNeedsAttention:
                account = true
            case .unknownItemOnDelete(let id):
                // Already gone from iCloud: the delete is done.
                deleteRetries.forget(id)
                try? store.setSyncSystemFields(nil, id: id)
            case .unknownItemOnSave(let id):
                // If the note was deleted elsewhere, the fetch removes it
                // here first and the retry is dropped.
                try? store.setSyncSystemFields(nil, id: id)
                saveRetries.failed(id, at: time)
            case .deleteFailed(let id):
                // A delete is never given up: the note would stay in iCloud
                // and on other Macs.
                deleteRetries.failed(id, at: time, keepTrying: true)
            case .other(let id):
                saveRetries.failed(id, at: time)
            }
        }
        if !resend.isEmpty { enqueueNoteSaves(resend) }
        if !deletes.isEmpty { engine.enqueueDeletes(deletes) }
        reportFailedChanges()
        cleanUpAudioSoon(cleanUpsForClearedUploads())
        countSending()
        setFailureStatus(quotaCount: quotaCount, account: account, offline: offline)
        if !failures.isEmpty {
            print("[NoteSync] \(failures.count) changes failed to send")
        }
    }

    func handleFetched(_ records: [NoteSyncFetched], deletions: [UUID]) -> NoteSyncRemoteChange {
        var change = NoteSyncRemoteChange()
        // After an account change or a deletion elsewhere, nothing that
        // arrives touches local notes.
        guard !isStopped else {
            change.notTaken = true
            return change
        }
        guard store.isReadyForSync else {
            onNeedsFullRefetch?()
            change.notTaken = true
            return change
        }
        var needsUpload: [UUID] = []
        var returned: [UUID] = []
        var same: [UUID] = []
        var needsFullRefetch = false
        for fetched in records {
            guard let payload = fetched.payload,
                  let record = try? NoteSyncPayload.decode(payload),
                  record.noteID == fetched.noteID else {
                change.skipped += 1
                change.skippedNotes.insert(fetched.noteID)
                continue
            }
            do {
                let result = try store.applySynced(record, systemFields: fetched.systemFields)
                // The note now holds iCloud's copy: a failed save of it is
                // moot, and one with newer changes here goes up below.
                saveRetries.forget(record.noteID)
                switch result {
                case .inserted:
                    change.changed.append(record.noteID)
                    returned.append(record.noteID)
                case .updated(needsUpload: false):
                    change.changed.append(record.noteID)
                    same.append(record.noteID)
                case .updated(needsUpload: true):
                    change.changed.append(record.noteID)
                    needsUpload.append(record.noteID)
                    heldButSame.remove(record.noteID)
                }
            } catch PipelineHistorySyncError.incompleteRecord, PipelineHistorySyncError.unreadableRecord {
                change.skipped += 1
                change.skippedNotes.insert(fetched.noteID)
            } catch {
                // The store couldn't save it; the record would be lost once
                // the engine saves its position.
                needsFullRefetch = true
            }
        }
        if needsFullRefetch {
            onNeedsFullRefetch?()
            change.notTaken = true
            return change
        }
        var audioDeletes: [NoteAudioPartID] = []
        var lookUp: [UUID] = []
        if !deletions.isEmpty {
            // Audio this Mac was sending for those notes stops, and what it
            // already sent is removed: the other Mac may not know about it.
            let pending = engine.pendingAudioSaves()
            for id in deletions {
                let hasAudio = store.syncRecord(id: id)?.fields[NoteSyncField.audioFileName.rawValue] != nil
                let audio = hasAudio
                    ? NoteAudioSyncState(manifest: store.audioManifest(id: id), uploadKey: store.audioUploadKey(id: id))
                    : nil
                if let assets = try? store.removeSynced(id: id) {
                    change.purged.append(assets)
                }
                saveRetries.forget(id)
                deleteRetries.forget(id)
                let drop = dropAudio(of: id, audio, pending: pending)
                audioDeletes += drop.parts
                if drop.lookUp { lookUp.append(id) }
            }
        }
        var cleanUps: [UUID: Set<String>?] = Dictionary(lookUp.map { ($0, nil) }, uniquingKeysWith: { first, _ in first })
        for (id, keys) in cleanUpsForClearedUploads() where cleanUps[id] == nil {
            cleanUps[id] = keys
        }
        if !audioDeletes.isEmpty { engine.enqueueAudioDeletes(audioDeletes) }
        cleanUpAudioSoon(cleanUps)
        if !returned.isEmpty {
            // A note deleted here while offline and edited on another Mac
            // is back: its delete must not remove it, or its audio, from
            // iCloud.
            for id in returned { deleteRetries.forget(id) }
            engine.cancelDeletes(returned)
            let back = Set(returned)
            audioDeleteRetries.forget { back.contains($0.noteID) }
            for id in returned {
                engine.cancelAudioDeletes(noteID: id)
                // A waiting clean-up would delete parts another Mac is
                // still sending for it.
                audioToClean[id] = nil
            }
        }
        reportFailedChanges()
        alreadyThere(same)
        if !needsUpload.isEmpty, !isStopped { enqueueNoteSaves(needsUpload) }
        countSending()
        // Another Mac may have cleared a marker for audio this Mac holds:
        // it is checked against iCloud and marked again when it's all there.
        // Notes with parts given up wait for an edit, Sync Now or a relaunch.
        let unmarked = change.changed.filter { id in
            store.audioManifest(id: id) == nil && usableAudio(id) != nil
                && !audioSaveRetries.givenUp.contains(where: { $0.noteID == id })
        }
        checkAudioSoon(unmarked, verifyMarked: false)
        if change.skipped > 0 {
            print("[NoteSync] Skipped \(change.skipped) records it could not read")
        }
        return change
    }

    /// While this Mac deletes its iCloud data, a finished fetch or send
    /// neither sends failed changes again nor settles the status: sync turns
    /// off after, or, if the delete is undone, `stopHoldingRetries` does
    /// both. (New sends meet the missing zone and are held by the engine.)
    var isHoldingRetries = false
    /// The delete was undone: the sync skipped meanwhile runs, counting
    /// what waits now, with what the undone delete put back.
    func stopHoldingRetries() {
        guard isHoldingRetries else { return }
        isHoldingRetries = false
        handleFetchFinished(pending: engine.pendingChangeCount())
    }

    /// An undone delete puts back deletes it had dropped or held; one for a
    /// note that came back meanwhile, or a part its note uses again, must
    /// not go. When the note can't be read, the delete is left to the
    /// retries, which check again later.
    func isDeleteStillWanted(noteID id: UUID) -> Bool {
        switch store.noteExists(id: id) {
        case false?: return true
        case true?: return false
        case nil:
            deleteRetries.failed(id, at: now(), keepTrying: true)
            return false
        }
    }

    func isDeleteStillWanted(_ part: NoteAudioPartID) -> Bool {
        guard let unused = isUnused(part) else {
            audioDeleteRetries.failed(part, at: now(), keepTrying: true)
            return false
        }
        return unused
    }

    /// Whether nothing here uses the part: its note is gone, or neither its
    /// marker nor this Mac's upload names it. Nil when the note can't be
    /// read.
    private func isUnused(_ part: NoteAudioPartID) -> Bool? {
        switch store.noteExists(id: part.noteID) {
        case false?: return true
        case nil: return nil
        case true?:
            let used = Self.usedAudioKeys(manifest: store.audioManifest(id: part.noteID), uploadKey: store.audioUploadKey(id: part.noteID))
            return !used.contains(part.key)
        }
    }

    /// The part keys a note uses here: its marker's, and this Mac's upload's.
    private static func usedAudioKeys(manifest: NoteAudioManifest?, uploadKey: String?) -> Set<String> {
        Set([manifest?.sha256, uploadKey].compactMap { $0.map(NoteAudioPartID.key(sha256:)) })
    }

    /// A part this old that nothing uses is left over: no upload still
    /// running on another Mac is that old.
    static let leftoverAge: TimeInterval = 7 * 24 * 60 * 60

    /// Runs after the audio work already started, and reports whether the
    /// search got through.
    func removeLeftoverAudioSoon(done: @escaping @MainActor (Bool) -> Void = { _ in }) {
        guard !isStopped else {
            done(false)
            return
        }
        let earlier = lastAudioCheck
        startAudioWork {
            await earlier?.value
            done(await self.removeLeftoverAudio())
        }
    }

    /// Removes parts of an earlier file that a note no longer uses: another
    /// Mac's upload that stopped once the note was marked, a file replaced
    /// before its parts were looked for, a note that came back mid-clean-up.
    /// Deleting audio can't be undone, so only this goes: week-old parts of
    /// a note whose marker in iCloud's copy names another file and whose
    /// marked parts are all in iCloud. This rests on a note's audio never
    /// changing once set (no feature replaces it): then no upload of another
    /// file for that note can be running. A feature that replaces audio
    /// must revisit this search first. Everything else
    /// stays: notes without a marker (some Mac may still be uploading), a
    /// marker with parts missing (one may be uploading again), notes iCloud
    /// doesn't hold (a Mac may not have sent the note yet), records that
    /// can't be read, and notes this Mac is sending, checking or can't read.
    /// Returns false when iCloud couldn't be asked, or wouldn't read a
    /// marked part (that note waits for the next search, #853).
    @discardableResult
    func removeLeftoverAudio() async -> Bool {
        guard !isStopped else { return false }
        let inICloud: [NoteAudioPartInICloud]
        do {
            inICloud = try await engine.allAudioParts()
        } catch {
            print("[NoteSync] Couldn't look for leftover audio")
            return false
        }
        guard !isStopped else { return false }
        let cutoff = now().addingTimeInterval(-Self.leftoverAge)
        var here = notesHere()
        let candidates = inICloud.filter { item in
            item.saved < cutoff && isOtherFile(item.part, here)
        }.map(\.part)
        guard !candidates.isEmpty else { return true }
        let notes: [UUID: NoteAudioInICloud]
        do {
            notes = try await engine.audioOfNotesInICloud(Set(candidates.map(\.noteID)), timeLimited: false)
        } catch {
            print("[NoteSync] Couldn't look for leftover audio")
            return false
        }
        guard !isStopped else { return false }
        var markers: [UUID: NoteAudioManifest] = [:]
        for (id, note) in notes {
            // A marker naming no parts backs nothing.
            if case .marker(let marker) = note, marker.parts > 0 { markers[id] = marker }
        }
        // A marker whose parts aren't all there may be uploaded again, under
        // another file's name, and one with parts this Mac is deleting may
        // soon have none: that note keeps everything.
        let marked = markers.flatMap { $0.value.partIDs(noteID: $0.key) }
        // A part iCloud wouldn't read isn't present, so its note keeps
        // everything and the others are still searched (#853).
        let lookup: NoteAudioPartsLookup
        do {
            lookup = marked.isEmpty ? NoteAudioPartsLookup() : try await engine.lookUpAudioParts(marked)
        } catch {
            print("[NoteSync] Couldn't look for leftover audio")
            return false
        }
        guard !isStopped else { return false }
        let deleting = Set(engine.pendingAudioDeletes()).union(audioDeleteRetries.waiting)
        let backed = Set(markers.filter { note in
            note.value.partIDs(noteID: note.key).allSatisfy { lookup.found.contains($0) && !deleting.contains($0) }
        }.keys)
        // A note with an unread part kept everything: the search runs again
        // soon, as after a failed one, though it removes the rest now.
        let searchedAll = lookup.unread.isEmpty
        // This Mac's state is read again: it may have changed meanwhile.
        here = notesHere()
        let leftover = candidates.filter { part in
            guard backed.contains(part.noteID), let marker = markers[part.noteID],
                  NoteAudioPartID.key(sha256: marker.sha256) != part.key else { return false }
            return isOtherFile(part, here)
        }
        guard !leftover.isEmpty else { return searchedAll }
        // A pause since (the account to look at, offline, say) or a stop
        // leaves the parts for the next search.
        if isStopped { return false }
        if case .paused = status { return false }
        engine.enqueueAudioDeletes(leftover)
        print("[NoteSync] Removing \(leftover.count) leftover audio parts")
        return searchedAll
    }

    /// What the search needs of this Mac's notes, read at once: the keys
    /// each settled note uses, and the parts being sent.
    private struct NotesHere {
        let usedKeys: [UUID: Set<String>]
        let sending: Set<NoteAudioPartID>
    }

    private func notesHere() -> NotesHere {
        let unsettled = audioChecking.union(audioToCheck).union(savesAfterCheck)
            .union(audioToClean.keys).union(notesWithAudioInFlight())
        var used: [UUID: Set<String>] = [:]
        for note in store.audioSyncSnapshots() where !unsettled.contains(note.id) {
            used[note.id] = Self.usedAudioKeys(manifest: note.manifest, uploadKey: note.uploadKey)
        }
        let sending = Set(engine.pendingAudioSaves()).union(audioSaveRetries.waiting).union(audioSaveRetries.givenUp)
        return NotesHere(usedKeys: used, sending: sending)
    }

    /// Whether the part belongs to a settled, syncable note here that uses
    /// another file, and isn't being sent. Notes not settled or not here keep
    /// their parts.
    private func isOtherFile(_ part: NoteAudioPartID, _ here: NotesHere) -> Bool {
        guard !here.sending.contains(part), let used = here.usedKeys[part.noteID] else { return false }
        return !used.contains(part.key)
    }

    /// A fetch or send finished. With nothing left to send, sync is up to date.
    func handleFetchFinished(pending: Int) {
        // What saves and deletes went through since is now known.
        defer {
            reportFailedChanges()
            countSending()
        }
        guard !isStopped else { return }
        guard !isHoldingRetries else { return }
        let retriedForQuota = quotaRetryPending
        quotaRetryPending = false
        // Anything queued again here isn't sent yet, so it keeps sync busy.
        var queuedAgain = false
        let time = now()
        // A save is sent again only for a note that can go up; the engine
        // would drop one for a note gone or not settled without a word.
        var saves: [UUID] = []
        for id in saveRetries.takeDue(at: time) {
            switch store.noteExists(id: id) {
            case true? where store.isSyncable(id: id): saves.append(id)
            case nil: saveRetries.failed(id, at: time, keepTrying: true)
            case false?: saveRetries.forget(id)
            // Not settled: kept, and sent once the note saves again.
            case true?: continue
            }
        }
        if !saves.isEmpty {
            enqueueNoteSaves(saves)
            queuedAgain = true
        }
        let deletes = deleteRetries.takeDue(at: time)
        if !deletes.isEmpty {
            // A note that came back (another Mac's edit) stays in iCloud,
            // and one that can't be read waits for a later sync.
            var retry: [UUID] = []
            for id in deletes {
                switch store.noteExists(id: id) {
                case false?: retry.append(id)
                case nil: deleteRetries.failed(id, at: time, keepTrying: true)
                case true?: deleteRetries.forget(id)
                }
            }
            if !retry.isEmpty {
                engine.enqueueDeletes(retry)
                queuedAgain = true
            }
        }
        let partSaves = audioSaveRetries.takeDue(at: time).filter { outgoingAudio(for: $0) != nil }
        if !partSaves.isEmpty {
            engine.enqueueAudioSaves(partSaves)
            queuedAgain = true
        }
        let partDeletes = audioDeleteRetries.takeDue(at: time)
        if !partDeletes.isEmpty {
            engine.enqueueAudioDeletes(partDeletes)
            queuedAgain = true
        }
        if !audioToCheck.isEmpty {
            let retry = Array(audioToCheck)
            audioToCheck = []
            // Only notes that were checked before land here, so a marked
            // one was meant to be verified.
            checkAudioSoon(retry, verifyMarked: true)
            queuedAgain = true
        }
        if !audioToClean.isEmpty {
            let retry = audioToClean
            audioToClean = [:]
            cleanUpAudioSoon(retry)
            queuedAgain = true
        }
        // Notes just queued again for lack of space aren't up to date yet;
        // the pause clears after a sync where they went up.
        if case .paused(.quotaExceeded) = status, retriedForQuota { return }
        // Saves that keep trying (for space, or until the note can be read)
        // or failed once aren't up to date; ones that failed again are
        // shown. A waiting delete isn't: its note is already gone here.
        let busy = pending > 0 || queuedAgain || !audioChecking.isEmpty || isWaitingQuietly
        // Shown until a change goes through, or nothing is left to send.
        if case .paused(.accountNeedsAttention) = status, busy { return }
        // Offline stays shown until the network comes back.
        if isOffline, case .paused(.offline) = status { return }
        if isFirstUploadRunning, !firstUploadWaiting.isEmpty, busy {
            // Back online: the upload's line again.
            if case .paused(.offline) = status { showUploadOrStarting() } else { reportUploadProgress() }
            return
        }
        if !busy {
            isFirstUploadRunning = false
            let failing = failingNotes
            status = failing.count == 0
                ? .upToDate(time)
                : .paused(.notesFailed(count: failing.count, willRetry: failing.willRetry))
        } else if case .paused(.offline) = status {
            // Back online with changes still to send.
            status = .starting
        }
    }

    private var isWaitingQuietly: Bool {
        !saveRetries.waitingQuietly.isEmpty || !audioSaveRetries.waitingQuietly.isEmpty
    }

    /// Notes whose text or audio keeps failing to go up, and whether any of
    /// them waits for another try. Deletes aren't counted: they keep trying.
    private var failingNotes: (count: Int, willRetry: Bool) {
        let notes = saveRetries.failing.union(audioSaveRetries.failing.map(\.noteID))
        let willRetry = !saveRetries.failingToRetry.isEmpty || !audioSaveRetries.failingToRetry.isEmpty
        return (notes.count, willRetry)
    }

    /// The engine's saved state is about to be dropped (starting over, or a
    /// replaced store): deletes waiting in it are kept here instead.
    func keepPendingDeletes() {
        for id in engine.pendingNoteDeletes() { deleteRetries.remember(id) }
        reportFailedChanges()
    }

    /// A sent batch was applied: what went through is known now.
    func handleSendApplied() {
        reportFailedChanges()
        countSending()
    }

    private func reportFailedChanges() {
        let current = NoteSyncFailedChanges(saves: saveRetries.unconfirmed, deletes: deleteRetries.unconfirmed)
        guard !isRetired, current != reportedFailedChanges else { return }
        if onFailedChangesChange?(current) != false { reportedFailedChanges = current }
    }

    /// After a relaunch: note changes that had failed are sent again (a save
    /// of a note still here, a delete of one that's gone) and kept until
    /// iCloud confirms them. One no longer wanted is forgotten (a note not
    /// settled sends itself once it is); one whose note can't be read waits
    /// in the retries.
    /// `onDisk` is what the kept file holds, when more than `changes`.
    func restoreFailedChanges(_ changes: NoteSyncFailedChanges, onDisk: NoteSyncFailedChanges? = nil) {
        guard !isStopped else { return }
        reportedFailedChanges = onDisk ?? changes
        let time = now()
        var saves: [UUID] = []
        for id in changes.saves {
            switch store.noteExists(id: id) {
            case true? where store.isSyncable(id: id):
                saveRetries.remember(id)
                saves.append(id)
            case nil:
                saveRetries.failed(id, at: time, keepTrying: true)
            case true?:
                // Not settled: kept, and sent once the note saves again.
                saveRetries.remember(id)
            case false?:
                continue
            }
        }
        var deletes: [UUID] = []
        for id in changes.deletes {
            switch store.noteExists(id: id) {
            case false?:
                deleteRetries.remember(id)
                deletes.append(id)
            case nil:
                deleteRetries.failed(id, at: time, keepTrying: true)
            case true?:
                continue
            }
        }
        if !saves.isEmpty { enqueueNoteSaves(saves) }
        if !deletes.isEmpty { engine.enqueueDeletes(deletes) }
        reportFailedChanges()
        countSending()
    }

    /// Sync Now: every change that failed, given up or still waiting, is
    /// tried again when this sync's fetch finishes.
    func retryFailedNow() {
        let time = now()
        saveRetries.retryAll(at: time)
        deleteRetries.retryAll(at: time)
        audioSaveRetries.retryAll(at: time)
        audioDeleteRetries.retryAll(at: time)
    }

    /// The Mac lost or regained its network. CKSyncEngine waits quietly
    /// while offline, so no send fails to say so; this does.
    func handleNetworkChange(isOnline: Bool) {
        isOffline = !isOnline
        guard !isStopped else { return }
        if !isOnline {
            showOffline()
        } else if case .paused(.offline) = status {
            // The fetch that follows settles the status.
            showUploadOrStarting()
        }
    }

    /// What the network monitor last said.
    private var isOffline = false

    /// The engine is stopping: nothing more is sent or written.
    func stop() {
        isRetired = true
    }

    func handleAccountChange(signedOut: Bool) {
        // Paused first, so sync stays stopped even if clearing fails.
        isFirstUploadRunning = false
        status = .paused(signedOut ? .signedOut : .accountChanged)
        // Markers stay: signing back into the same account finds the audio
        // there, and turning sync on checks them against iCloud.
        store.clearChangeTags(forgettingAudio: false)
        print("[NoteSync] Paused: iCloud account \(signedOut ? "signed out" : "changed")")
    }

    /// Every syncable note with a change tag, and its tag.
    func notesWithSyncTags() -> [UUID: Data] {
        var tags: [UUID: Data] = [:]
        for id in store.syncableNoteIDs() {
            if let data = store.syncSystemFields(id: id) { tags[id] = data }
        }
        return tags
    }

    func handleZoneDeleted() {
        isFirstUploadRunning = false
        status = .paused(.deletedElsewhere)
        store.clearChangeTags(forgettingAudio: true)
        print("[NoteSync] Paused: iCloud data was deleted from another Mac")
    }
}
