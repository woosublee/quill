import Foundation

/// What the engine tells sync: each app's coordinator (the Mac's through an adapter
/// that also reports remote changes), the iPhone's coordinator, or a fake
/// in tests. Called on the main actor, one call at a time per run.
@MainActor
public protocol NoteSyncDriveEngineSink: AnyObject, Sendable {
    /// Applies what arrived. `notTaken` makes the engine read it again.
    func handleFetched(_ records: [NoteSyncFetched], deletions: [UUID]) async -> NoteSyncDriveApplied
    /// The notes this run still has to read, known from Drive's listing;
    /// empty once the read ended. What this device wrote itself isn't one.
    func handleNotesComing(_ ids: Set<UUID>) async
    /// Whether the engine reads or sends right now: false between tries,
    /// also after one that failed.
    func handleEngineBusy(_ isBusy: Bool) async
    func handleFetchFinished(pending: Int) async
    func outgoing(for id: UUID) async -> NoteSyncOutgoing?
    func handleSaved(id: UUID, systemFields: Data) async
    func handleDeleted(id: UUID) async
    func handleSendFailures(_ failures: [NoteSyncSendFailure]) async
    func handleChangesWentThrough() async
    func handleSendApplied() async
    func handleZoneDeleted() async
    func handleNetworkChange(isOnline: Bool) async
    /// Every note with a change tag, and the tag: what the store knows was
    /// synced, so a lost engine state doesn't hide deletions elsewhere. Nil
    /// when the store can't be read: the run stops rather than guess.
    func notesWithSyncTags() async -> [UUID: Data]?
    func outgoingAudio(for part: NoteAudioPartID) async -> NoteSyncOutgoingAudio?
    func handleAudioPartSaved(_ part: NoteAudioPartID) async
    func handleAudioSendFailures(_ failures: [NoteAudioSendFailure]) async
    func handleAudioPartDeleted(_ part: NoteAudioPartID) async
}

extension NoteSyncDriveEngineSink {
    /// For an app that doesn't show how many notes come.
    public func handleNotesComing(_ ids: Set<UUID>) async {}
    /// For an app that doesn't show when a pass runs.
    public func handleEngineBusy(_ isBusy: Bool) async {}
}

/// What the coordinator made of fetched records, as far as the engine
/// needs: which notes changed, which it skipped (their second copies
/// stay), and whether it took them at all.
public struct NoteSyncDriveApplied: Equatable, Sendable {
    public var changed: [UUID]
    public var skippedNotes: Set<UUID>
    public var notTaken: Bool

    public init(changed: [UUID] = [], skippedNotes: Set<UUID> = [], notTaken: Bool = false) {
        self.changed = changed
        self.skippedNotes = skippedNotes
        self.notTaken = notTaken
    }
}

/// When the engine runs on its own besides being asked: each app's timer,
/// network, and wake or foreground signals. `start` is called on the main
/// thread; `stop` too.
public protocol NoteSyncDriveWakeups: AnyObject {
    func start(_ fire: @escaping @Sendable () -> Void)
    func stop()
}

/// What the store keeps per note for Drive: the note's file and the
/// version this device last saw of it. Opaque to the coordinator, as
/// CloudKit's system fields are.
public struct NoteSyncDriveFileTag: Codable, Equatable, Sendable {
    public let fileID: String
    public let version: Int64?

    public init(fileID: String, version: Int64?) {
        self.fileID = fileID
        self.version = version
    }

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    public static func decode(_ data: Data?) -> NoteSyncDriveFileTag? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(NoteSyncDriveFileTag.self, from: data)
    }
}

/// The engine's saved state: where the changes feed is, the files it
/// knows, and the changes still to send.
public struct NoteSyncDriveEngineState: Codable, Equatable, Sendable {
    public var pageToken: String?
    /// Every note file this device knows of, so a removal in the changes feed
    /// (which names only the file) can be read as a note's.
    public var noteFiles: [String: UUID] = [:]
    public var pendingSaves: [UUID] = []
    public var pendingDeletes: [UUID] = []
    public var pendingAudioSaves: [String] = []
    public var pendingAudioDeletes: [String] = []
    /// The folder's format file was read (or written) and is one this reads.
    public var formatChecked = false
    /// That file, so a search that misses it once isn't read as the
    /// folder being emptied elsewhere.
    public var formatFileID: String?
    /// That file's version when it was read, so a change to it (another
    /// device writing a newer format) is read again before going on.
    public var formatVersion: Int64?
    /// Second copies of a note, removed once the merge is saved to the kept
    /// file, so a device that hasn't read them yet doesn't lose them.
    public var extraCopies: [UUID: [String]] = [:]
    /// This device's Turn Off and Delete removed a format file and then
    /// failed: runs wait, so the missing file isn't read as another
    /// device's delete, until the delete is done again.
    public var deleteAllIncomplete = false
    /// Parts this device uploaded, by record name, with their file: asked by
    /// ID, which Drive answers at once, where a search may not see a file
    /// just written.
    public var audioFiles: [String: String] = [:]

    public init() {}

    // Every key is optional, so a file from another version still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pageToken = try c.decodeIfPresent(String.self, forKey: .pageToken)
        noteFiles = try c.decodeIfPresent([String: UUID].self, forKey: .noteFiles) ?? [:]
        pendingSaves = try c.decodeIfPresent([UUID].self, forKey: .pendingSaves) ?? []
        pendingDeletes = try c.decodeIfPresent([UUID].self, forKey: .pendingDeletes) ?? []
        pendingAudioSaves = try c.decodeIfPresent([String].self, forKey: .pendingAudioSaves) ?? []
        pendingAudioDeletes = try c.decodeIfPresent([String].self, forKey: .pendingAudioDeletes) ?? []
        formatChecked = try c.decodeIfPresent(Bool.self, forKey: .formatChecked) ?? false
        formatFileID = try c.decodeIfPresent(String.self, forKey: .formatFileID)
        formatVersion = try c.decodeIfPresent(Int64.self, forKey: .formatVersion)
        extraCopies = try c.decodeIfPresent([UUID: [String]].self, forKey: .extraCopies) ?? [:]
        deleteAllIncomplete = try c.decodeIfPresent(Bool.self, forKey: .deleteAllIncomplete) ?? false
        audioFiles = try c.decodeIfPresent([String: String].self, forKey: .audioFiles) ?? [:]
    }

    public var pendingCount: Int {
        pendingSaves.count + pendingDeletes.count + pendingAudioSaves.count + pendingAudioDeletes.count
    }
}

/// Note sync through the person's Google Drive `appDataFolder`
/// (woosublee/quill#1009). It stands where `NoteSyncCloudKitEngine` does:
/// the coordinator, the store, and the merge are the same.
///
/// - A note's file tag (`NoteSyncDriveFileTag`) plays the change tag: a
///   save reads the file's version first, and a newer one is downloaded and
///   reported as `serverChanged`, which the coordinator merges and sends
///   again, as it does for CloudKit.
/// - The changes feed's page token plays the zone change token; one Drive
///   refuses lists the whole folder again.
/// - Changes to send wait in the engine's own queue, saved with the token.
public final class NoteSyncDriveEngine: @unchecked Sendable {
    /// How often each app's wakeups run the engine with Quill in the back.
    public static let fetchInterval: TimeInterval = 5 * 60
    /// And with Quill in front (a window active on the Mac, the app open on
    /// the iPhone). Drive sends apps no push, so this is how soon another
    /// device's change shows while the person is looking; with nothing
    /// changed a pass is one small changes request.
    public static let activeFetchInterval: TimeInterval = 30

    /// The interval for Quill in front or in the back.
    public static func fetchInterval(isActive: Bool) -> TimeInterval {
        isActive ? activeFetchInterval : fetchInterval
    }

    private let stateURL: URL
    private let transport: NoteSyncDriveTransport
    private let tokens: NoteSyncDriveTokenProvider
    /// Held weakly, as a coordinator holds its engine. Under `lock`.
    private weak var attachedSink: NoteSyncDriveEngineSink?
    /// An adapter the engine owns, which holds its coordinator weakly.
    private var ownedSink: NoteSyncDriveEngineSink?

    private let lock = NSLock()
    private var state: NoteSyncDriveEngineState
    private var isStopped = false
    private var isRunning = false
    private var runAgain = false
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    /// Bumped by every enqueue, so a send finishing removes only the
    /// request it sent, never one made while it was in flight.
    private var saveGenerations: [UUID: Int] = [:]
    private var deleteGenerations: [UUID: Int] = [:]
    /// Set while this device deletes everything: no run reads the folder.
    private var isDeletingAll = false
    /// The coordinator was told this device is offline.
    private var reportedOffline = false
    /// The version of each note file as this device last wrote or read it,
    /// by file: the store's tags, read once, then every save. The changes
    /// feed also lists this device's own saves, which aren't coming notes.
    private var knownVersions: [String: Int64]?
    /// What the sink was last told is coming.
    private var comingNotes: Set<UUID> = []
    /// Sends recording parts one after another, beside the runs, so text
    /// never waits behind a long upload.
    private var audioLane: Task<Void, Never>?
    private let wakeups: NoteSyncDriveWakeups?

    public init(
        stateURL: URL,
        transport: NoteSyncDriveTransport,
        tokens: NoteSyncDriveTokenProvider,
        wakeups: NoteSyncDriveWakeups? = nil
    ) {
        self.stateURL = stateURL
        self.transport = transport
        self.tokens = tokens
        self.wakeups = wakeups
        state = Self.loadState(from: stateURL)
    }

    /// Attach once, before `start`: the changes feed's position belongs to
    /// the store behind this sink, so a store of its own gets an engine of
    /// its own (as each app makes a new engine for every start).
    ///
    /// The engine holds `sink` weakly, unless `owned`: then it keeps it,
    /// for an adapter that nothing else holds and that holds its
    /// coordinator weakly (never the coordinator itself, which holds the
    /// engine).
    public func attach(sink: NoteSyncDriveEngineSink, owned: Bool = false) {
        lock.withLock {
            attachedSink = sink
            ownedSink = owned ? sink : nil
        }
    }

    public var sink: NoteSyncDriveEngineSink? {
        lock.withLock { attachedSink }
    }

    /// Runs `body` with the sink on the main actor; nil without one.
    private func onSink<T: Sendable>(_ body: @escaping @MainActor (NoteSyncDriveEngineSink) async -> T) async -> T? {
        guard let sink else { return nil }
        return await Task { @MainActor in await body(sink) }.value
    }

    /// Call on the main thread.
    public func start() {
        wakeups?.start { [weak self] in self?.fetchNow() }
        fetchNow()
    }

    public func fetchNow() {
        Task { _ = await run() }
    }

    public func fetchChangesAndWait() async -> Bool {
        await run()
    }

    public func syncNow() async {
        _ = await run()
    }

    public func stop(forgetState: Bool) {
        lock.withLock { audioLane }?.cancel()
        lock.withLock {
            isStopped = true
            if forgetState {
                state = NoteSyncDriveEngineState()
                try? FileManager.default.removeItem(at: stateURL)
            }
        }
        if let wakeups {
            if Thread.isMainThread { wakeups.stop() } else { DispatchQueue.main.async { wakeups.stop() } }
        }
        // A caller waiting on a run that won't come is let go.
        let waiting: [CheckedContinuation<Bool, Never>] = lock.withLock {
            guard !isRunning else { return [] }
            defer { waiters = [] }
            return waiters
        }
        for waiter in waiting { waiter.resume(returning: false) }
    }

    public func enqueueSaves(_ ids: [UUID]) {
        mutate { state in
            for id in ids {
                saveGenerations[id, default: 0] += 1
                if !state.pendingSaves.contains(id) { state.pendingSaves.append(id) }
            }
            state.pendingDeletes.removeAll { ids.contains($0) }
        }
        fetchNow()
    }

    /// Saves the notes whose copies were merged, each to its kept file. A
    /// note whose delete is queued isn't saved: the delete goes on, and
    /// removes every copy. Checked and queued together, so a delete asked
    /// meanwhile isn't dropped.
    private func enqueueMergedSaves(_ ids: [UUID]) {
        var queued = false
        mutate { state in
            for id in ids where !state.pendingDeletes.contains(id) {
                saveGenerations[id, default: 0] += 1
                if !state.pendingSaves.contains(id) { state.pendingSaves.append(id) }
                queued = true
            }
        }
        if queued { fetchNow() }
    }

    public func enqueueDeletes(_ ids: [UUID]) {
        mutate { state in
            for id in ids {
                deleteGenerations[id, default: 0] += 1
                if !state.pendingDeletes.contains(id) { state.pendingDeletes.append(id) }
            }
            state.pendingSaves.removeAll { ids.contains($0) }
        }
        fetchNow()
    }

    /// Takes the save (or delete) off the queue unless it was asked again
    /// since `generation` was read.
    private func finishSave(_ id: UUID, generation: Int) {
        mutate { state in
            guard saveGenerations[id, default: 0] == generation else { return }
            state.pendingSaves.removeAll { $0 == id }
        }
    }

    private func finishDelete(_ id: UUID, generation: Int) {
        mutate { state in
            guard deleteGenerations[id, default: 0] == generation else { return }
            state.pendingDeletes.removeAll { $0 == id }
        }
    }

    /// A note back here keeps its file. One whose second copies were merged
    /// while its delete waited is saved now, so the merge reaches its kept
    /// file and the copies go.
    public func cancelDeletes(_ ids: [UUID]) {
        var queued = false
        mutate { state in
            for id in ids where state.pendingDeletes.contains(id) && state.extraCopies[id] != nil {
                saveGenerations[id, default: 0] += 1
                if !state.pendingSaves.contains(id) { state.pendingSaves.append(id) }
                queued = true
            }
            state.pendingDeletes.removeAll { ids.contains($0) }
        }
        if queued { fetchNow() }
    }

    public func enqueueAudioSaves(_ parts: [NoteAudioPartID]) {
        mutate { state in
            for name in parts.map(\.recordName) where !state.pendingAudioSaves.contains(name) {
                state.pendingAudioSaves.append(name)
            }
        }
        fetchNow()
    }

    public func enqueueAudioDeletes(_ parts: [NoteAudioPartID]) {
        mutate { state in
            for name in parts.map(\.recordName) where !state.pendingAudioDeletes.contains(name) {
                state.pendingAudioDeletes.append(name)
            }
        }
        fetchNow()
    }

    public func pendingAudioSaves() -> [NoteAudioPartID] {
        lock.withLock { state.pendingAudioSaves.compactMap(NoteAudioPartID.init(recordName:)) }
    }

    public func pendingAudioDeletes() -> [NoteAudioPartID] {
        lock.withLock { state.pendingAudioDeletes.compactMap(NoteAudioPartID.init(recordName:)) }
    }

    public func pendingChangeCount() -> Int {
        lock.withLock { state.pendingCount }
    }

    public func pendingNoteSaves() -> [UUID] {
        lock.withLock { state.pendingSaves }
    }

    public func pendingNoteDeletes() -> [UUID] {
        lock.withLock { state.pendingDeletes }
    }

    public func cancelAudioSaves(noteID: UUID) {
        mutate { $0.pendingAudioSaves.removeAll { NoteAudioPartID(recordName: $0)?.noteID == noteID } }
    }

    public func cancelAudioDeletes(noteID: UUID) {
        mutate { $0.pendingAudioDeletes.removeAll { NoteAudioPartID(recordName: $0)?.noteID == noteID } }
    }

    public func cancelAudioDeletes(_ parts: [NoteAudioPartID]) {
        let names = Set(parts.map(\.recordName))
        mutate { $0.pendingAudioDeletes.removeAll { names.contains($0) } }
    }

    // MARK: - Audio

    /// A few parts are asked for by name; more, by listing the folder once.
    /// A part whose own search failed is listed as unread (#846); offline
    /// or an account to look at throws, as it says nothing of any part.
    public func lookUpAudioParts(_ parts: [NoteAudioPartID]) async throws -> NoteAudioPartsLookup {
        let client = DriveClient(transport: transport, tokens: tokens)
        var lookup = NoteAudioPartsLookup()
        var asked = parts
        if parts.count > Self.lookupByNameLimit {
            let names = Set(try await client.listAll().map(\.name))
            let known = lock.withLock { state.audioFiles }
            for part in parts where names.contains(NoteSyncDriveLayout.audioFileName(part)) { lookup.found.insert(part) }
            // A listing may not show a file just written: this device's own
            // uploads are asked for by ID.
            asked = parts.filter { !lookup.found.contains($0) && known[$0.recordName] != nil }
        }
        for part in asked {
            do {
                if try await isInDrive(client, part) { lookup.found.insert(part) }
            } catch let error as NoteSyncDriveError where Self.isAboutEveryRequest(error) {
                throw error
            } catch {
                lookup.unread.insert(part)
            }
        }
        return lookup
    }

    public static let lookupByNameLimit = 20

    /// Offline, signed out, or an account to look at: nothing to do with
    /// the one file asked about.
    public static func isAboutEveryRequest(_ error: NoteSyncDriveError) -> Bool {
        switch error {
        case .offline, .signedOut, .drive(.accountNeedsAttention), .drive(.tokenExpired), .drive(.retryLater): true
        default: false
        }
    }

    public func audioParts(ofNotes ids: Set<UUID>) async throws -> [NoteAudioPartID] {
        try await allAudioParts().map(\.part).filter { ids.contains($0.noteID) }
    }

    /// Every part in the folder, names and times only. A part without a
    /// time counts as just saved, so a leftover search spares it.
    public func allAudioParts() async throws -> [NoteAudioPartInICloud] {
        let client = DriveClient(transport: transport, tokens: tokens)
        return try await client.listAll().compactMap { file in
            guard case .audio(let part)? = NoteSyncDriveLayout.item(of: file) else { return nil }
            return NoteAudioPartInICloud(part: part, saved: file.modifiedTime ?? Date())
        }
    }

    /// Where downloaded parts wait, beside the engine's state.
    private var downloadsDirectory: URL {
        stateURL.deletingLastPathComponent().appendingPathComponent("downloads", isDirectory: true)
    }

    /// Downloads one part a piece at a time into a new file under
    /// `downloads`, reporting how far it got.
    public func fetchAudioPart(_ part: NoteAudioPartID, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let client = DriveClient(transport: transport, tokens: tokens)
        let destination = downloadsDirectory.appendingPathComponent("\(part.recordName)-\(UUID().uuidString).fetched")
        do {
            let files = try await client.find(name: NoteSyncDriveLayout.audioFileName(part))
            guard let file = files.min(by: { $0.id < $1.id }) else { throw NoteAudioPartFetchError.missing }
            try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: destination.path, contents: nil)
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            var offset: Int64 = 0
            var total: Int64?
            repeat {
                try Task.checkCancellation()
                let request = NoteSyncDriveAPI.downloadRequest(fileID: file.id, range: offset..<(offset + NoteSyncDriveAPI.downloadPieceSize))
                let (data, response) = try await client.exchange(request)
                if response.statusCode == 206 {
                    try output.write(contentsOf: data)
                    offset += Int64(data.count)
                    total = NoteSyncDriveAPI.totalBytes(contentRange: response.value(forHTTPHeaderField: "Content-Range"))
                } else {
                    // The whole file came at once: it replaces any piece.
                    try output.truncate(atOffset: 0)
                    try output.seek(toOffset: 0)
                    try output.write(contentsOf: data)
                    offset = Int64(data.count)
                    total = offset
                }
                guard let total, total > 0, !data.isEmpty || offset >= total else { throw NoteAudioPartFetchError.failed }
                progress(min(1, Double(offset) / Double(total)))
            } while offset < (total ?? 0)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw Self.fetchError(error)
        }
    }

    private static func fetchError(_ error: Error) -> Error {
        switch error {
        case is CancellationError, is NoteAudioPartFetchError: error
        case NoteSyncDriveError.offline: NoteAudioPartFetchError.offline
        case NoteSyncDriveError.drive(.notFound): NoteAudioPartFetchError.missing
        default: NoteAudioPartFetchError.failed
        }
    }

    public func audioOfNotesInICloud(_ ids: Set<UUID>, timeLimited: Bool) async throws -> [UUID: NoteAudioInICloud] {
        let copies = try await noteCopiesInICloud(ids)
        return copies.mapValues { copy in
            switch copy {
            case .noNote: .noNote
            case .failed: .unreadable
            case .found(let fetched): NoteAudioInICloud.read(payload: fetched.payload)
            }
        }
    }

    public func noteCopiesInICloud(_ ids: Set<UUID>) async throws -> [UUID: NoteCloudCopy] {
        let client = DriveClient(transport: transport, tokens: tokens)
        var copies: [UUID: NoteCloudCopy] = [:]
        for id in ids {
            do {
                let files = try await client.find(name: NoteSyncDriveLayout.noteFileName(id))
                guard let file = files.sorted(by: { $0.id < $1.id }).first else {
                    copies[id] = .noNote
                    continue
                }
                let payload = try await client.download(fileID: file.id)
                copies[id] = .found(NoteSyncFetched(
                    noteID: id,
                    payload: payload,
                    systemFields: NoteSyncDriveFileTag(fileID: file.id, version: file.version).encoded()
                ))
            } catch NoteSyncDriveError.offline {
                throw NoteSyncDriveError.offline
            } catch {
                copies[id] = .failed
            }
        }
        return copies
    }

    /// Deletes every file in the folder. A run already going is waited for
    /// first, and no run starts until this is done, so no send can write a
    /// file after it was listed. Every format file goes first: until one is
    /// gone nothing is deleted, and a failure leaves sync and its queue as
    /// they were. Once one is gone every device reads the folder as emptied
    /// elsewhere (and keeps its notes); the note files go only when every
    /// format file is gone, so no device still reading one sees them go as
    /// deletes. A failure after that throws `deleteIncomplete`, and runs
    /// wait until the delete is done again. False when audio is left.
    public func deleteAllFromICloud() async throws -> Bool {
        lock.withLock { isDeletingAll = true }
        defer { lock.withLock { isDeletingAll = false } }
        await waitForRunToEnd()
        // An upload in flight finishes first, so its file is listed below.
        await lock.withLock { audioLane }?.value
        let client = DriveClient(transport: transport, tokens: tokens)
        let files = try await client.listAll().filter { NoteSyncDriveLayout.item(of: $0) != nil }
        let formats = files.filter { NoteSyncDriveLayout.item(of: $0) == .format }
        var formatGone = lock.withLock { state.deleteAllIncomplete }
        for file in formats {
            do {
                try await client.delete(fileID: file.id)
            } catch NoteSyncDriveError.drive(.notFound) {
            } catch {
                guard formatGone else { throw error }
                throw NoteSyncDriveError.deleteIncomplete
            }
            if !formatGone {
                formatGone = true
                mutate { $0.deleteAllIncomplete = true }
            }
        }
        var audioLeft = false
        for file in files.filter({ NoteSyncDriveLayout.item(of: $0) != .format }).sorted(by: { rank($0) < rank($1) }) {
            do {
                try await client.delete(fileID: file.id)
            } catch NoteSyncDriveError.drive(.notFound) {
            } catch {
                guard case .audio? = NoteSyncDriveLayout.item(of: file) else {
                    if !formatGone { throw error }
                    throw NoteSyncDriveError.deleteIncomplete
                }
                audioLeft = true
            }
        }
        mutate { state in
            state = NoteSyncDriveEngineState()
        }
        // Nothing runs again (`isDeletingAll` still holds runs off until
        // here): a pass before the caller's stop would write a new format
        // file into the emptied folder.
        lock.withLock { isStopped = true }
        return !audioLeft
    }

    /// Starts over from nothing, as a restart after notes couldn't be saved
    /// here asks: the changes feed, the files known, and the queue go, so
    /// everything is read again. The engine keeps running.
    public func forgetState() {
        mutate { state in
            state = NoteSyncDriveEngineState()
        }
    }

    /// Returns once no run is going. Called with `isDeletingAll` set, so a
    /// run asked meanwhile ends at once.
    private func waitForRunToEnd() async {
        _ = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let joined: Bool = lock.withLock {
                guard isRunning else { return false }
                waiters.append(continuation)
                return true
            }
            if !joined { continuation.resume(returning: true) }
        }
    }

    private func rank(_ file: NoteSyncDriveLayout.File) -> Int {
        switch NoteSyncDriveLayout.item(of: file) {
        case .format?: 0
        case .note?: 1
        case .audio?: 2
        case nil: 3
        }
    }

    // MARK: - Running

    /// Fetches, then sends what waits. A call made while a run goes on
    /// asks for one more pass after it, and returns when that pass is done.
    /// False when sync stopped, or the last pass couldn't read Drive.
    @discardableResult
    public func run() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            // Joining and deciding who leads happen under one lock, as the
            // leader's decision to finish does, so no caller is left waiting.
            enum Join { case stopped, waits, leads }
            let join: Join = lock.withLock {
                if isStopped { return .stopped }
                waiters.append(continuation)
                if isRunning {
                    runAgain = true
                    return .waits
                }
                isRunning = true
                return .leads
            }
            switch join {
            case .stopped: continuation.resume(returning: false)
            case .waits: break
            case .leads: Task { await self.lead() }
            }
        }
    }

    /// Each pass answers the callers that were waiting when it began; one
    /// who joins during a pass waits for the next. A pass may ask for
    /// another itself (more audio to send) without holding anyone up.
    private func lead() async {
        await reportBusy()
        while true {
            let batch: [CheckedContinuation<Bool, Never>] = lock.withLock {
                defer { waiters = [] }
                return waiters
            }
            let result = await runOnce()
            let stopped = lock.withLock { isStopped }
            for waiter in batch { waiter.resume(returning: result && !stopped) }
            // Deciding to stop and taking the waiters happen together, so a
            // caller that joins after this point starts a run of its own.
            let finished: [CheckedContinuation<Bool, Never>]? = lock.withLock {
                if (runAgain || !waiters.isEmpty) && !isStopped {
                    runAgain = false
                    return nil
                }
                runAgain = false
                isRunning = false
                defer { waiters = [] }
                return waiters
            }
            if let finished {
                await reportBusy()
                for waiter in finished { waiter.resume(returning: false) }
                return
            }
        }
    }

    private func runOnce() async -> Bool {
        guard !lock.withLock({ isStopped || isDeletingAll || state.deleteAllIncomplete }) else { return false }
        let client = DriveClient(transport: transport, tokens: tokens)
        // Nothing is read or written until the folder's format is known.
        do {
            try await checkFormat(client)
        } catch {
            await report(error)
            return false
        }
        var fetched = true
        do {
            try await fetch(client)
            await reportComing([])
        } catch {
            await reportComing([])
            await report(error)
            switch error {
            case NoteSyncDriveError.offline, NoteSyncDriveError.signedOut, NoteSyncDriveError.emptiedElsewhere:
                return false
            default:
                fetched = false
            }
        }
        guard !lock.withLock({ isStopped || isDeletingAll }) else { return false }
        await send(client)
        startAudioLane()
        let pending = lock.withLock { state.pendingCount }
        await onSink { await $0.handleFetchFinished(pending: pending) }
        return fetched
    }

    /// Read on the main actor as it is told, so of two reports the later one
    /// always holds.
    private func reportBusy() async {
        await onSink { sink in
            await sink.handleEngineBusy(self.lock.withLock { self.isRunning || self.audioLane != nil })
        }
    }

    /// Starts sending queued parts unless that is under way already.
    private func startAudioLane() {
        lock.withLock {
            guard audioLane == nil, !isStopped, !isDeletingAll, !state.deleteAllIncomplete,
                  !state.pendingAudioSaves.isEmpty else { return }
            audioLane = Task {
                await self.reportBusy()
                await self.sendAudio()
                await self.reportBusy()
            }
        }
    }

    /// One part at a time until the queue is empty, or a part is kept
    /// (offline, an account to look at), which waits for the next run.
    private func sendAudio() async {
        let client = DriveClient(transport: transport, tokens: tokens)
        while true {
            // Deciding to stop and leaving the lane happen together, so a
            // part queued meanwhile starts a lane of its own.
            let next: String? = lock.withLock {
                if !isStopped, !isDeletingAll, !Task.isCancelled, let name = state.pendingAudioSaves.first { return name }
                audioLane = nil
                return nil
            }
            guard let name = next else { return }
            let outcome = await saveAudioPart(client, name: name)
            var failures: [NoteAudioSendFailure] = []
            var keep = false
            switch outcome {
            case .done: break
            case .keep(let failure):
                if let failure { failures.append(failure) }
                keep = true
            case .drop(let failure): failures.append(failure)
            }
            let reported = failures
            let wentThrough = !keep && failures.isEmpty
            await onSink { sink in
                if wentThrough { await sink.handleChangesWentThrough() }
                if !reported.isEmpty { await sink.handleAudioSendFailures(reported) }
            }
            if keep {
                lock.withLock { audioLane = nil }
                return
            }
        }
    }

    /// For tests: returns once no part is being sent.
    public func audioSent() async {
        while let lane = lock.withLock({ audioLane }) { await lane.value }
    }

    /// Tells sync what a failed run means. Getting through again clears an
    /// offline it was told of.
    private func report(_ error: Error?) async {
        switch error {
        case NoteSyncDriveError.offline?:
            lock.withLock { reportedOffline = true }
            await onSink { await $0.handleNetworkChange(isOnline: false) }
        case NoteSyncDriveError.signedOut?, NoteSyncDriveError.drive(.accountNeedsAttention)?:
            await onSink { await $0.handleSendFailures([.accountNeedsAttention]) }
        case NoteSyncDriveError.newerFormat?:
            print("[NoteSync] Drive holds a newer format; sync waits for an update")
        case nil:
            break
        default:
            print("[NoteSync] Drive fetch failed")
        }
    }

    private func reportOnline() async {
        let wasOffline: Bool = lock.withLock {
            defer { reportedOffline = false }
            return reportedOffline
        }
        if wasOffline { await onSink { await $0.handleNetworkChange(isOnline: true) } }
    }

    /// The first run writes the format file, or reads the one there. A
    /// folder that had one and lost it was emptied by another device: sync
    /// pauses and every note stays on this device. That is also how a folder
    /// without one reads to a device whose notes carry Drive tags (its state
    /// was lost), so it never writes a new one over another device's delete.
    private func checkFormat(_ client: DriveClient) async throws {
        let (checked, knownID, knownVersion) = lock.withLock { (state.formatChecked, state.formatFileID, state.formatVersion) }
        if checked, let knownID {
            // Asked by ID, so a search that misses it can't read as a delete.
            let file: NoteSyncDriveLayout.File
            do {
                file = try await client.metadata(fileID: knownID)
            } catch NoteSyncDriveError.drive(.notFound) {
                throw await emptiedElsewhere()
            }
            await reportOnline()
            // Changed since it was read: another device may have written
            // a newer format.
            if file.version == nil || file.version != knownVersion { try await readFormat(client, file) }
            return
        }
        let files = try await client.find(name: NoteSyncDriveLayout.formatFileName)
        await reportOnline()
        if let file = files.sorted(by: { $0.id < $1.id }).first {
            try await readFormat(client, file)
            return
        }
        let hadSynced = checked ? true : try await hasDriveTags()
        if hadSynced {
            // One more look, by listing, before reading it as deleted elsewhere.
            let everything = try await client.listAll()
            if let file = everything.filter({ $0.name == NoteSyncDriveLayout.formatFileName }).min(by: { $0.id < $1.id }) {
                try await readFormat(client, file)
                return
            }
            throw await emptiedElsewhere()
        }
        let created = try await client.create(
            name: NoteSyncDriveLayout.formatFileName,
            appProperties: NoteSyncDriveLayout.formatProperties,
            content: NoteSyncDriveLayout.formatFileContent(),
            contentType: "application/json"
        )
        mutate { state in
            state.formatChecked = true
            state.formatFileID = created.id
            state.formatVersion = created.version
        }
    }

    /// Reads a format file; only one this version reads lets the run go on.
    private func readFormat(_ client: DriveClient, _ file: NoteSyncDriveLayout.File) async throws {
        let content = try await client.download(fileID: file.id)
        guard let format = NoteSyncDriveLayout.format(of: content) else { throw NoteSyncDriveError.unreadable }
        guard format <= NoteSyncDriveLayout.format else { throw NoteSyncDriveError.newerFormat(format) }
        mutate { state in
            state.formatChecked = true
            state.formatFileID = file.id
            state.formatVersion = file.version
        }
    }

    /// Tags are tied to the account they were made with: a Google account
    /// change clears them (as an iCloud account change does), so a new
    /// account's empty folder isn't read as one emptied elsewhere.
    private func hasDriveTags() async throws -> Bool {
        try await syncTags().values.contains { NoteSyncDriveFileTag.decode($0) != nil }
    }

    /// The store's tags. A store that can't be read ends the run: read as
    /// none, an emptied folder would get a new format file. With no sink
    /// there is no store, and nothing fetched is taken anyway.
    private func syncTags() async throws -> [UUID: Data] {
        switch await onSink({ await $0.notesWithSyncTags() }) {
        case .none: return [:]
        case .some(nil): throw NoteSyncDriveError.notApplied
        case .some(let tags?): return tags
        }
    }

    /// Another device emptied the folder: sync stops, notes stay.
    private func emptiedElsewhere() async -> NoteSyncDriveError {
        await onSink { await $0.handleZoneDeleted() }
        stop(forgetState: true)
        return .emptiedElsewhere
    }

    /// Before a removal in Drive deletes a note here: the format file is
    /// still there, so the removal isn't another device emptying the folder.
    private func confirmFolderKept(_ client: DriveClient) async throws {
        guard let id = lock.withLock({ state.formatFileID }) else { return }
        do {
            _ = try await client.metadata(fileID: id)
        } catch NoteSyncDriveError.drive(.notFound) {
            throw await emptiedElsewhere()
        }
    }

    /// Tells sync which of these note files hold something this device
    /// hasn't: only what is known, so none when the store's tags or a file's
    /// version can't be read.
    private func reportComing(files: [(id: UUID, file: NoteSyncDriveLayout.File)]) async {
        guard !files.isEmpty else { return }
        if lock.withLock({ knownVersions == nil }) {
            guard let tags = await onSink({ await $0.notesWithSyncTags() }) ?? nil else { return }
            var versions: [String: Int64] = [:]
            for tag in tags.values.compactMap(NoteSyncDriveFileTag.decode) { versions[tag.fileID] = tag.version }
            let read = versions
            lock.withLock { knownVersions = read }
        }
        let known = lock.withLock { knownVersions ?? [:] }
        await reportComing(Set(files.filter { $0.file.version != nil && $0.file.version != known[$0.file.id] }.map(\.id)))
    }

    /// This device now has this version of a note file.
    private func know(_ tag: NoteSyncDriveFileTag) {
        guard let version = tag.version else { return }
        lock.withLock { knownVersions?[tag.fileID] = version }
    }

    private func reportComing(_ ids: Set<UUID>) async {
        let changed: Bool = lock.withLock {
            defer { comingNotes = ids }
            return comingNotes != ids
        }
        if changed { await onSink { await $0.handleNotesComing(ids) } }
    }

    private func fetch(_ client: DriveClient) async throws {
        let token = lock.withLock { state.pageToken }
        if let token {
            do {
                try await fetchChanges(client, from: token)
                return
            } catch NoteSyncDriveError.drive(.pageTokenInvalid) {
                mutate { $0.pageToken = nil }
            }
        }
        try await fetchEverything(client)
    }

    /// Reads the whole folder: the first run, or a token Drive refused.
    /// Notes this device synced that aren't there any more were deleted.
    private func fetchEverything(_ client: DriveClient) async throws {
        // Asked first, so a change made while listing is read next time.
        let startToken = try await client.startPageToken()
        let sorted = NoteSyncDriveLayout.sort(try await client.listAll())
        await reportComing(files: (sorted.kept.map { ($0.key, $0.value) } + sorted.extra.flatMap { item, group in group.map { (item, $0) } })
            .compactMap { item, file in
                guard case .note(let id) = item else { return nil }
                return (id, file)
            })
        var records: [NoteSyncFetched] = []
        var files: [String: UUID] = [:]
        var extras: [UUID: [String]] = [:]
        for (item, file) in sorted.kept {
            guard case .note(let id) = item else { continue }
            files[file.id] = id
            if let record = try await fetchNote(client, id: id, file: file) { records.append(record) }
        }
        for (item, group) in sorted.extra {
            guard case .note(let id) = item, let kept = sorted.kept[item] else { continue }
            for file in group {
                files[file.id] = id
                if let record = try await fetchNote(client, id: id, file: file, tagWith: kept) { records.append(record) }
                extras[id, default: []].append(file.id)
            }
        }
        // What this device knows was synced: its state, and the store's tags
        // (in case the state was lost).
        var known = Set(lock.withLock { state.noteFiles }.values)
        let tagged = try await syncTags()
        for (id, data) in tagged where NoteSyncDriveFileTag.decode(data) != nil { known.insert(id) }
        let deletions = Array(known.subtracting(files.values))
        if !deletions.isEmpty { try await confirmFolderKept(client) }
        let change = try await apply(records, deletions: deletions)
        let merged = Self.merged(extras, by: change)
        mutate { state in
            state.noteFiles = files
            state.pageToken = startToken
            // The whole folder was read: these are the copies there are.
            state.extraCopies = merged
        }
        // Each merged note is saved to its kept file; the copies go after.
        if !merged.isEmpty { enqueueMergedSaves(Array(merged.keys)) }
    }

    /// The second copies the coordinator merged: one of a note it skipped
    /// (a copy this version can't read) stays in Drive.
    private static func merged(_ extras: [UUID: [String]], by change: NoteSyncDriveApplied) -> [UUID: [String]] {
        let applied = Set(change.changed).subtracting(change.skippedNotes)
        return extras.filter { applied.contains($0.key) }
    }

    /// Keeps only copies still there that aren't their note's kept file
    /// (the smallest ID), so a copy that became the only one isn't removed.
    private static func reconcile(_ extras: inout [UUID: [String]], files: [String: UUID]) {
        for (id, fileIDs) in extras {
            let kept = files.filter { $0.value == id }.keys.min()
            let left = Set(fileIDs.filter { files[$0] == id && $0 != kept })
            extras[id] = left.isEmpty ? nil : left.sorted()
        }
    }

    private func fetchChanges(_ client: DriveClient, from token: String) async throws {
        var pageToken = token
        while true {
            let page = try await client.changes(pageToken: pageToken)
            await reportComing(files: page.changes.compactMap { change in
                guard !change.removed, let file = change.file, case .note(let id)? = NoteSyncDriveLayout.item(of: file) else { return nil }
                return (id, file)
            })
            var records: [NoteSyncFetched] = []
            var removed: Set<UUID> = []
            var extras: [UUID: [String]] = [:]
            var files = lock.withLock { state.noteFiles }
            for change in page.changes {
                if change.removed {
                    if let id = files.removeValue(forKey: change.fileID) { removed.insert(id) }
                    continue
                }
                guard let file = change.file, case .note(let id)? = NoteSyncDriveLayout.item(of: file) else { continue }
                let others = files.filter { $0.value == id && $0.key != file.id }.map(\.key)
                files[file.id] = id
                guard !others.isEmpty else {
                    if let record = try await fetchNote(client, id: id, file: file) { records.append(record) }
                    continue
                }
                // Two copies of one note: the smallest ID is kept, as
                // `NoteSyncDriveLayout.sort` keeps it, and the rest merge in.
                let all = (others + [file.id]).sorted()
                let keptID = all[0]
                let keptFile = NoteSyncDriveLayout.File(id: keptID, name: file.name)
                for otherID in all.dropFirst() {
                    let copy = otherID == file.id ? file : NoteSyncDriveLayout.File(id: otherID, name: file.name)
                    if let record = try await fetchNote(client, id: id, file: copy, tagWith: keptFile) { records.append(record) }
                    extras[id, default: []].append(otherID)
                }
                if keptID == file.id, let record = try await fetchNote(client, id: id, file: file) {
                    // Its own tag carries no version, so the save that
                    // follows reads it again before writing.
                    records.append(NoteSyncFetched(
                        noteID: id,
                        payload: record.payload,
                        systemFields: NoteSyncDriveFileTag(fileID: keptID, version: nil).encoded()
                    ))
                }
            }
            // Decided once the page is read: another copy of the note (one
            // still there, or one that arrived later in the page) keeps it.
            let fileNotes = Set(files.values)
            let deletions = removed.filter { !fileNotes.contains($0) }.sorted { $0.uuidString < $1.uuidString }
            if !deletions.isEmpty { try await confirmFolderKept(client) }
            let change = try await apply(records, deletions: deletions)
            let merged = Self.merged(extras, by: change)
            let next = page.nextPageToken
            mutate { state in
                state.noteFiles = files
                // A note skipped now may hold a copy changed since its merge
                // was approved: none of its copies goes.
                for id in change.skippedNotes { state.extraCopies[id] = nil }
                for (id, fileIDs) in merged {
                    state.extraCopies[id, default: []] += fileIDs
                }
                Self.reconcile(&state.extraCopies, files: files)
                if next == nil, let newToken = page.newStartPageToken { state.pageToken = newToken }
            }
            if !merged.isEmpty { enqueueMergedSaves(Array(merged.keys)) }
            guard let next else { return }
            pageToken = next
        }
    }

    /// A note file's content, tagged with the file it came from, or with
    /// `tagWith` when it is a second copy merged into that one.
    private func fetchNote(
        _ client: DriveClient,
        id: UUID,
        file: NoteSyncDriveLayout.File,
        tagWith kept: NoteSyncDriveLayout.File? = nil
    ) async throws -> NoteSyncFetched? {
        let payload: Data
        do {
            payload = try await client.download(fileID: file.id)
        } catch NoteSyncDriveError.drive(.notFound) {
            await reportComing(lock.withLock { comingNotes }.subtracting([id]))
            return nil
        }
        await reportComing(lock.withLock { comingNotes }.subtracting([id]))
        // A copy merged into the kept file carries no version, so the next
        // save of the note reads the kept file before writing it.
        let tag = kept.map { NoteSyncDriveFileTag(fileID: $0.id, version: nil) }
            ?? NoteSyncDriveFileTag(fileID: file.id, version: file.version)
        return NoteSyncFetched(noteID: id, payload: payload, systemFields: tag.encoded())
    }

    /// What the coordinator made of the records. Throws `notApplied` when
    /// it didn't look at them.
    @discardableResult
    private func apply(_ records: [NoteSyncFetched], deletions: [UUID]) async throws -> NoteSyncDriveApplied {
        guard !records.isEmpty || !deletions.isEmpty else { return NoteSyncDriveApplied() }
        let change = await onSink { await $0.handleFetched(records, deletions: deletions) }
        guard let change, !change.notTaken else { throw NoteSyncDriveError.notApplied }
        for tag in records.compactMap({ NoteSyncDriveFileTag.decode($0.systemFields) }) { know(tag) }
        return change
    }

    // MARK: Sending

    private func send(_ client: DriveClient) async {
        let (saves, deletes, saveGen, deleteGen) = lock.withLock {
            (state.pendingSaves, state.pendingDeletes, saveGenerations, deleteGenerations)
        }
        var failures: [NoteSyncSendFailure] = []
        var wentThrough = false
        var stopSending = false

        for id in deletes {
            guard !stopSending, !lock.withLock({ isStopped || isDeletingAll }) else { break }
            let generation = deleteGen[id, default: 0]
            switch await deleteNote(client, id: id) {
            case .done:
                wentThrough = true
                finishDelete(id, generation: generation)
                await onSink { await $0.handleDeleted(id: id) }
            case .keep(let failure):
                // Offline or an account to look at: kept and sent again.
                if let failure { failures.append(failure) }
                stopSending = true
            case .drop(let failure):
                finishDelete(id, generation: generation)
                failures.append(failure)
            case .skip:
                finishDelete(id, generation: generation)
            }
        }

        for id in saves {
            guard !stopSending, !lock.withLock({ isStopped || isDeletingAll }) else { break }
            let generation = saveGen[id, default: 0]
            switch await saveNote(client, id: id) {
            case .done:
                wentThrough = true
                finishSave(id, generation: generation)
            case .keep(let failure):
                if let failure { failures.append(failure) }
                stopSending = true
            case .drop(let failure):
                finishSave(id, generation: generation)
                failures.append(failure)
            case .skip:
                finishSave(id, generation: generation)
            }
        }

        // Audio deletes are quick; parts go up in the audio lane after.
        var audioFailures: [NoteAudioSendFailure] = []
        let audioDeletes = lock.withLock { state.pendingAudioDeletes }
        for name in audioDeletes {
            guard !stopSending, !lock.withLock({ isStopped || isDeletingAll }) else { break }
            switch await deleteAudioPart(client, name: name) {
            case .done: wentThrough = true
            case .keep(let failure):
                if let failure { audioFailures.append(failure) }
                stopSending = true
            case .drop(let failure): audioFailures.append(failure)
            }
        }

        let sendFailures = failures
        let sentAudioFailures = audioFailures
        let changed = wentThrough
        await onSink { sink in
            if changed { await sink.handleChangesWentThrough() }
            if !sendFailures.isEmpty { await sink.handleSendFailures(sendFailures) }
            if !sentAudioFailures.isEmpty { await sink.handleAudioSendFailures(sentAudioFailures) }
            await sink.handleSendApplied()
        }
    }

    /// The merge is in the kept file now: the other copies can go.
    private func removeExtraCopies(_ client: DriveClient, of id: UUID, keeping kept: String) async {
        let extras = lock.withLock { state.extraCopies[id] ?? [] }.filter { $0 != kept }
        guard !extras.isEmpty else {
            mutate { $0.extraCopies[id] = nil }
            return
        }
        var left: [String] = []
        for fileID in extras {
            do {
                try await client.delete(fileID: fileID)
            } catch NoteSyncDriveError.drive(.notFound) {
            } catch {
                left.append(fileID)
                continue
            }
            mutate { _ = $0.noteFiles.removeValue(forKey: fileID) }
        }
        mutate { $0.extraCopies[id] = left.isEmpty ? nil : left }
    }

    private enum AudioOutcome {
        case done
        /// Left in the queue: sent again on the next run.
        case keep(NoteAudioSendFailure?)
        /// Taken off the queue; the coordinator retries it if it should.
        case drop(NoteAudioSendFailure)
    }

    /// A part's name says which bytes it holds, so one already in Drive is
    /// never written again. Each upload starts a new resumable session; one
    /// cut off is sent again whole on the next run.
    private func saveAudioPart(_ client: DriveClient, name: String) async -> AudioOutcome {
        guard let part = NoteAudioPartID(recordName: name),
              let outgoing = await onSink({ await $0.outgoingAudio(for: part) }) ?? nil else {
            // Stale: the audio is gone, already in Drive, or shorter.
            mutate { $0.pendingAudioSaves.removeAll { $0 == name } }
            return .done
        }
        do {
            let fileName = NoteSyncDriveLayout.audioFileName(part)
            if try await !isInDrive(client, part) {
                let range = NoteAudioParts.range(index: part.index, bytes: outgoing.byteCount)
                guard !range.isEmpty else { throw NoteAudioPartsError.pastEnd }
                let saved = try await client.upload(
                    name: fileName,
                    appProperties: NoteSyncDriveLayout.audioProperties(part, count: NoteAudioParts.count(bytes: outgoing.byteCount)),
                    file: outgoing.fileURL,
                    range: range
                )
                mutate { $0.audioFiles[name] = saved.id }
            }
            mutate { $0.pendingAudioSaves.removeAll { $0 == name } }
            await onSink { await $0.handleAudioPartSaved(part) }
            return .done
        } catch {
            switch error {
            case is CancellationError:
                // Sync stopped mid-upload: not a failure of the part.
                return .keep(nil)
            case NoteSyncDriveError.offline, NoteSyncDriveError.drive(.retryLater):
                return .keep(.network)
            case NoteSyncDriveError.signedOut, NoteSyncDriveError.drive(.accountNeedsAttention), NoteSyncDriveError.drive(.tokenExpired):
                return .keep(.accountNeedsAttention)
            case NoteSyncDriveError.drive(.storageFull):
                mutate { $0.pendingAudioSaves.removeAll { $0 == name } }
                return .drop(.quotaExceeded(part))
            default:
                mutate { $0.pendingAudioSaves.removeAll { $0 == name } }
                return .drop(.failed(part))
            }
        }
    }

    /// A part this device uploaded is asked for by its file's ID; any other,
    /// or one whose file is gone, by name.
    private func isInDrive(_ client: DriveClient, _ part: NoteAudioPartID) async throws -> Bool {
        if let fileID = lock.withLock({ state.audioFiles[part.recordName] }) {
            do {
                _ = try await client.metadata(fileID: fileID)
                return true
            } catch NoteSyncDriveError.drive(.notFound) {
                mutate { $0.audioFiles[part.recordName] = nil }
            }
        }
        return !(try await client.find(name: NoteSyncDriveLayout.audioFileName(part))).isEmpty
    }

    private func deleteAudioPart(_ client: DriveClient, name: String) async -> AudioOutcome {
        guard let part = NoteAudioPartID(recordName: name) else {
            mutate { $0.pendingAudioDeletes.removeAll { $0 == name } }
            return .done
        }
        do {
            for file in try await client.find(name: NoteSyncDriveLayout.audioFileName(part)) {
                do {
                    try await client.delete(fileID: file.id)
                } catch NoteSyncDriveError.drive(.notFound) {
                }
            }
            mutate { state in
                state.pendingAudioDeletes.removeAll { $0 == name }
                state.audioFiles[name] = nil
            }
            await onSink { await $0.handleAudioPartDeleted(part) }
            return .done
        } catch {
            switch error {
            case NoteSyncDriveError.offline, NoteSyncDriveError.drive(.retryLater):
                return .keep(.network)
            case NoteSyncDriveError.signedOut, NoteSyncDriveError.drive(.accountNeedsAttention), NoteSyncDriveError.drive(.tokenExpired):
                return .keep(.accountNeedsAttention)
            default:
                mutate { $0.pendingAudioDeletes.removeAll { $0 == name } }
                return .drop(.deleteFailed(part))
            }
        }
    }

    private enum SendOutcome {
        case done
        /// Left in the queue: sent again on the next run.
        case keep(NoteSyncSendFailure?)
        /// Taken off the queue; the coordinator decides what follows.
        case drop(NoteSyncSendFailure)
        /// Taken off the queue, nothing to tell.
        case skip
    }

    private func deleteNote(_ client: DriveClient, id: UUID) async -> SendOutcome {
        do {
            var fileIDs = lock.withLock { state.noteFiles.filter { $0.value == id }.map(\.key) }
            if fileIDs.isEmpty {
                fileIDs = try await client.find(name: NoteSyncDriveLayout.noteFileName(id)).map(\.id)
            }
            for fileID in fileIDs {
                do {
                    try await client.delete(fileID: fileID)
                } catch NoteSyncDriveError.drive(.notFound) {
                    // Gone already: the delete is done.
                }
                mutate { _ = $0.noteFiles.removeValue(forKey: fileID) }
            }
            mutate { $0.extraCopies[id] = nil }
            return .done
        } catch {
            return outcome(of: error, noteID: id, isDelete: true)
        }
    }

    /// Drive v3 can't make a write conditional on the version, so another
    /// device's write can land between the version check and the update.
    /// Nothing is lost: that device still holds its change, reads this
    /// Mac's file next, merges by field clocks, and sends what it has
    /// newer, so both converge.
    private func saveNote(_ client: DriveClient, id: UUID) async -> SendOutcome {
        guard let outgoing = await onSink({ await $0.outgoing(for: id) }) ?? nil else {
            // Gone, not settled, or sync stopped: dropped without a word,
            // as CloudKit's engine does; the coordinator keeps what it needs.
            return .skip
        }
        do {
            let content = try NoteSyncPayload.encode(outgoing.record)
            let schema: Int
            if case .int(let version)? = outgoing.record.fields[NoteSyncRecord.schemaVersionKey] {
                schema = Int(version)
            } else {
                schema = NoteSyncRecord.schemaVersion
            }
            let properties = NoteSyncDriveLayout.noteProperties(id, schemaVersion: schema)
            var tag = NoteSyncDriveFileTag.decode(outgoing.systemFields)
            if tag == nil {
                // No file known: another device may have made one already.
                let existing = try await client.find(name: NoteSyncDriveLayout.noteFileName(id))
                if let file = existing.sorted(by: { $0.id < $1.id }).first {
                    return try await conflict(client, id: id, file: file)
                }
            }
            if let current = tag {
                let file: NoteSyncDriveLayout.File
                do {
                    file = try await client.metadata(fileID: current.fileID)
                } catch NoteSyncDriveError.drive(.notFound) {
                    // Removed elsewhere: tried again without the tag; the
                    // fetch removes the note here first if it was deleted.
                    return .drop(.unknownItemOnSave(noteID: id))
                }
                if file.version != current.version {
                    return try await conflict(client, id: id, file: file)
                }
                tag = current
            }
            let saved: NoteSyncDriveLayout.File
            if let tag {
                saved = try await client.update(fileID: tag.fileID, appProperties: properties, content: content, contentType: "application/json")
            } else {
                saved = try await client.create(
                    name: NoteSyncDriveLayout.noteFileName(id),
                    appProperties: properties,
                    content: content,
                    contentType: "application/json"
                )
            }
            mutate { $0.noteFiles[saved.id] = id }
            know(NoteSyncDriveFileTag(fileID: saved.id, version: saved.version))
            let fields = NoteSyncDriveFileTag(fileID: saved.id, version: saved.version).encoded()
            await onSink { await $0.handleSaved(id: id, systemFields: fields) }
            await removeExtraCopies(client, of: id, keeping: saved.id)
            return .done
        } catch {
            return outcome(of: error, noteID: id, isDelete: false)
        }
    }

    /// Another device changed the note's file since this device last read it:
    /// its copy goes to the coordinator to merge, which sends the merge again.
    private func conflict(_ client: DriveClient, id: UUID, file: NoteSyncDriveLayout.File) async throws -> SendOutcome {
        let payload = try await client.download(fileID: file.id)
        mutate { $0.noteFiles[file.id] = id }
        know(NoteSyncDriveFileTag(fileID: file.id, version: file.version))
        return .drop(.serverChanged(
            noteID: id,
            serverPayload: payload,
            serverSystemFields: NoteSyncDriveFileTag(fileID: file.id, version: file.version).encoded()
        ))
    }

    private func outcome(of error: Error, noteID id: UUID, isDelete: Bool) -> SendOutcome {
        switch error {
        case NoteSyncDriveError.offline, NoteSyncDriveError.drive(.retryLater):
            return .keep(.network(noteID: id))
        case NoteSyncDriveError.signedOut, NoteSyncDriveError.drive(.accountNeedsAttention), NoteSyncDriveError.drive(.tokenExpired):
            return .keep(.accountNeedsAttention)
        case NoteSyncDriveError.drive(.storageFull) where !isDelete:
            return .drop(.quotaExceeded(noteID: id))
        default:
            return .drop(isDelete ? .deleteFailed(noteID: id) : .other(noteID: id))
        }
    }

    // MARK: - State

    private func mutate(_ change: (inout NoteSyncDriveEngineState) -> Void) {
        lock.withLock {
            guard !isStopped else { return }
            change(&state)
            saveState(state)
        }
    }

    private func saveState(_ state: NoteSyncDriveEngineState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stateURL, options: .atomic)
    }

    public static func loadState(from url: URL) -> NoteSyncDriveEngineState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(NoteSyncDriveEngineState.self, from: data) else {
            return NoteSyncDriveEngineState()
        }
        return state
    }

    /// For tests.
    public var currentState: NoteSyncDriveEngineState { lock.withLock { state } }
}
