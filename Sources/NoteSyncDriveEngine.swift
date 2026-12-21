import AppKit
import Foundation
import Network
import QuillNoteSyncCore

/// Sends a Drive request: the app's `URLSession`, or a fake Drive in tests.
protocol NoteSyncDriveTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Gives the signed-in Google account's access token for `drive.appdata`.
/// `forceRefresh` asks for a new one after Drive refused the last.
protocol NoteSyncDriveTokenProvider: Sendable {
    func accessToken(forceRefresh: Bool) async throws -> String
}

/// What the engine tells sync. `NoteSyncCoordinator` is it in the app;
/// tests use a fake.
@MainActor
protocol NoteSyncDriveEngineSink: AnyObject {
    func handleFetched(_ records: [NoteSyncFetched], deletions: [UUID]) -> NoteSyncRemoteChange
    func handleFetchFinished(pending: Int)
    func outgoing(for id: UUID) -> NoteSyncOutgoing?
    func handleSaved(id: UUID, systemFields: Data)
    func handleDeleted(id: UUID)
    func handleSendFailures(_ failures: [NoteSyncSendFailure])
    func handleChangesWentThrough()
    func handleSendApplied()
    func handleZoneDeleted()
    func handleNetworkChange(isOnline: Bool)
    /// Every note with a change tag, and the tag: what the store knows was
    /// synced, so a lost engine state doesn't hide deletions elsewhere.
    func notesWithSyncTags() -> [UUID: Data]
    func outgoingAudio(for part: NoteAudioPartID) -> NoteSyncOutgoingAudio?
    func handleAudioPartSaved(_ part: NoteAudioPartID) async
    func handleAudioSendFailures(_ failures: [NoteAudioSendFailure])
    func handleAudioPartDeleted(_ part: NoteAudioPartID)
}

extension NoteSyncCoordinator: NoteSyncDriveEngineSink {}

/// A failed Drive request, as the engine reads it.
enum NoteSyncDriveError: Error, Equatable {
    case drive(NoteSyncDriveAPI.Failure)
    /// No connection, or the request timed out.
    case offline
    /// No Google account to ask with (signed out, or the token was revoked).
    case signedOut
    /// The folder holds a format newer than this version reads.
    case newerFormat(Int)
    /// A reply that isn't what Drive sends.
    case unreadable
    /// The folder was emptied by Turn Off and Delete on another device.
    case emptiedElsewhere
    /// This Mac's Turn Off and Delete stopped after the format file went:
    /// note files are left, and no run reads or writes until it is done.
    case deleteIncomplete
    /// The coordinator didn't take what was fetched (sync stopped, or the
    /// store wasn't ready): the position isn't saved, so it comes again.
    case notApplied
}

/// What the store keeps per note for Drive: the note's file and the
/// version this Mac last saw of it. Opaque to the coordinator, as
/// CloudKit's system fields are.
struct NoteSyncDriveFileTag: Codable, Equatable {
    let fileID: String
    let version: Int64?

    func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    static func decode(_ data: Data?) -> NoteSyncDriveFileTag? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(NoteSyncDriveFileTag.self, from: data)
    }
}

/// The engine's saved state: where the changes feed is, the files it
/// knows, and the changes still to send.
struct NoteSyncDriveEngineState: Codable, Equatable {
    var pageToken: String?
    /// Every note file this Mac knows of, so a removal in the changes feed
    /// (which names only the file) can be read as a note's.
    var noteFiles: [String: UUID] = [:]
    var pendingSaves: [UUID] = []
    var pendingDeletes: [UUID] = []
    var pendingAudioSaves: [String] = []
    var pendingAudioDeletes: [String] = []
    /// The folder's format file was read (or written) and is one this reads.
    var formatChecked = false
    /// That file, so a search that misses it once isn't read as the
    /// folder being emptied elsewhere.
    var formatFileID: String?
    /// That file's version when it was read, so a change to it (another
    /// device writing a newer format) is read again before going on.
    var formatVersion: Int64?
    /// Second copies of a note, removed once the merge is saved to the kept
    /// file, so a device that hasn't read them yet doesn't lose them.
    var extraCopies: [UUID: [String]] = [:]
    /// This Mac's Turn Off and Delete removed a format file and then
    /// failed: runs wait, so the missing file isn't read as another
    /// device's delete, until the delete is done again.
    var deleteAllIncomplete = false
    /// Parts this Mac uploaded, by record name, with their file: asked by
    /// ID, which Drive answers at once, where a search may not see a file
    /// just written.
    var audioFiles: [String: String] = [:]

    init() {}

    // Every key is optional, so a file from another version still reads.
    init(from decoder: Decoder) throws {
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

    var pendingCount: Int {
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
final class NoteSyncDriveEngine: NoteSyncEngineHandle, NoteAudioPartFetching, @unchecked Sendable {
    static let fetchInterval: TimeInterval = 5 * 60

    private let stateURL: URL
    private let events: NoteSyncEngineEvents
    private let transport: NoteSyncDriveTransport
    private let tokens: NoteSyncDriveTokenProvider
    @MainActor private weak var sink: NoteSyncDriveEngineSink?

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
    /// Set while this Mac deletes everything: no run reads the folder.
    private var isDeletingAll = false
    /// The coordinator was told this Mac is offline.
    private var reportedOffline = false
    /// Sends recording parts one after another, beside the runs, so text
    /// never waits behind a long upload.
    private var audioLane: Task<Void, Never>?
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?

    init(
        stateURL: URL,
        events: NoteSyncEngineEvents,
        transport: NoteSyncDriveTransport,
        tokens: NoteSyncDriveTokenProvider
    ) {
        self.stateURL = stateURL
        self.events = events
        self.transport = transport
        self.tokens = tokens
        state = Self.loadState(from: stateURL)
    }

    // MARK: - NoteSyncEngineHandle

    func attach(_ coordinator: NoteSyncCoordinator) {
        MainActor.assumeIsolated { sink = coordinator }
    }

    @MainActor
    func attach(sink: NoteSyncDriveEngineSink) {
        self.sink = sink
    }

    /// Call on the main thread.
    func start() {
        let timer = Timer(timeInterval: Self.fetchInterval, repeats: true) { [weak self] _ in
            self?.fetchNow()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.fetchNow()
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied { self?.fetchNow() }
        }
        monitor.start(queue: DispatchQueue(label: "com.woosublee.quill.note-sync.drive-network"))
        pathMonitor = monitor
        fetchNow()
    }

    func fetchNow() {
        Task { _ = await run() }
    }

    func fetchChangesAndWait() async -> Bool {
        await run()
    }

    func syncNow() async {
        _ = await run()
    }

    func stop(forgetState: Bool) {
        lock.withLock { audioLane }?.cancel()
        lock.withLock {
            isStopped = true
            if forgetState {
                state = NoteSyncDriveEngineState()
                try? FileManager.default.removeItem(at: stateURL)
            }
        }
        let stopObservers = { [self] in
            timer?.invalidate()
            timer = nil
            if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
            wakeObserver = nil
            pathMonitor?.cancel()
            pathMonitor = nil
        }
        if Thread.isMainThread { stopObservers() } else { DispatchQueue.main.async(execute: stopObservers) }
        // A caller waiting on a run that won't come is let go.
        let waiting: [CheckedContinuation<Bool, Never>] = lock.withLock {
            guard !isRunning else { return [] }
            defer { waiters = [] }
            return waiters
        }
        for waiter in waiting { waiter.resume(returning: false) }
    }

    func enqueueSaves(_ ids: [UUID]) {
        mutate { state in
            for id in ids {
                saveGenerations[id, default: 0] += 1
                if !state.pendingSaves.contains(id) { state.pendingSaves.append(id) }
            }
            state.pendingDeletes.removeAll { ids.contains($0) }
        }
        fetchNow()
    }

    func enqueueDeletes(_ ids: [UUID]) {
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

    func cancelDeletes(_ ids: [UUID]) {
        mutate { $0.pendingDeletes.removeAll { ids.contains($0) } }
    }

    func enqueueAudioSaves(_ parts: [NoteAudioPartID]) {
        mutate { state in
            for name in parts.map(\.recordName) where !state.pendingAudioSaves.contains(name) {
                state.pendingAudioSaves.append(name)
            }
        }
        fetchNow()
    }

    func enqueueAudioDeletes(_ parts: [NoteAudioPartID]) {
        mutate { state in
            for name in parts.map(\.recordName) where !state.pendingAudioDeletes.contains(name) {
                state.pendingAudioDeletes.append(name)
            }
        }
        fetchNow()
    }

    func pendingAudioSaves() -> [NoteAudioPartID] {
        lock.withLock { state.pendingAudioSaves.compactMap(NoteAudioPartID.init(recordName:)) }
    }

    func pendingAudioDeletes() -> [NoteAudioPartID] {
        lock.withLock { state.pendingAudioDeletes.compactMap(NoteAudioPartID.init(recordName:)) }
    }

    func pendingChangeCount() -> Int {
        lock.withLock { state.pendingCount }
    }

    func pendingNoteDeletes() -> [UUID] {
        lock.withLock { state.pendingDeletes }
    }

    func cancelAudioSaves(noteID: UUID) {
        mutate { $0.pendingAudioSaves.removeAll { NoteAudioPartID(recordName: $0)?.noteID == noteID } }
    }

    func cancelAudioDeletes(noteID: UUID) {
        mutate { $0.pendingAudioDeletes.removeAll { NoteAudioPartID(recordName: $0)?.noteID == noteID } }
    }

    func cancelAudioDeletes(_ parts: [NoteAudioPartID]) {
        let names = Set(parts.map(\.recordName))
        mutate { $0.pendingAudioDeletes.removeAll { names.contains($0) } }
    }

    // MARK: - Audio

    /// A few parts are asked for by name; more, by listing the folder once.
    /// A part whose own search failed is listed as unread (#846); offline
    /// or an account to look at throws, as it says nothing of any part.
    func lookUpAudioParts(_ parts: [NoteAudioPartID]) async throws -> NoteAudioPartsLookup {
        let client = DriveClient(transport: transport, tokens: tokens)
        var lookup = NoteAudioPartsLookup()
        var asked = parts
        if parts.count > Self.lookupByNameLimit {
            let names = Set(try await client.listAll().map(\.name))
            let known = lock.withLock { state.audioFiles }
            for part in parts where names.contains(NoteSyncDriveLayout.audioFileName(part)) { lookup.found.insert(part) }
            // A listing may not show a file just written: this Mac's own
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

    static let lookupByNameLimit = 20

    /// Offline, signed out, or an account to look at: nothing to do with
    /// the one file asked about.
    static func isAboutEveryRequest(_ error: NoteSyncDriveError) -> Bool {
        switch error {
        case .offline, .signedOut, .drive(.accountNeedsAttention), .drive(.tokenExpired), .drive(.retryLater): true
        default: false
        }
    }

    func audioParts(ofNotes ids: Set<UUID>) async throws -> [NoteAudioPartID] {
        try await allAudioParts().map(\.part).filter { ids.contains($0.noteID) }
    }

    /// Every part in the folder, names and times only. A part without a
    /// time counts as just saved, so a leftover search spares it.
    func allAudioParts() async throws -> [NoteAudioPartInICloud] {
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
    func fetchAudioPart(_ part: NoteAudioPartID, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let client = DriveClient(transport: transport, tokens: tokens)
        let destination = downloadsDirectory.appendingPathComponent("\(part.recordName)-\(UUID().uuidString).fetched")
        do {
            let files = try await client.find(name: NoteSyncDriveLayout.audioFileName(part))
            guard let file = files.min(by: { $0.id < $1.id }) else { throw NoteAudioFetchError.missing }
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
                guard let total, total > 0, !data.isEmpty || offset >= total else { throw NoteAudioFetchError.failed }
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
        case is CancellationError, is NoteAudioFetchError: error
        case NoteSyncDriveError.offline: NoteAudioFetchError.offline
        case NoteSyncDriveError.drive(.notFound): NoteAudioFetchError.missing
        default: NoteAudioFetchError.failed
        }
    }

    func audioOfNotesInICloud(_ ids: Set<UUID>, timeLimited: Bool) async throws -> [UUID: NoteAudioInICloud] {
        let copies = try await noteCopiesInICloud(ids)
        return copies.mapValues { copy in
            switch copy {
            case .noNote: .noNote
            case .failed: .unreadable
            case .found(let fetched): NoteAudioInICloud.read(payload: fetched.payload)
            }
        }
    }

    func noteCopiesInICloud(_ ids: Set<UUID>) async throws -> [UUID: NoteCopyInICloud] {
        let client = DriveClient(transport: transport, tokens: tokens)
        var copies: [UUID: NoteCopyInICloud] = [:]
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
    func deleteAllFromICloud() async throws -> Bool {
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
        return !audioLeft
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
    func run() async -> Bool {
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
        } catch {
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
        await MainActor.run { sink?.handleFetchFinished(pending: pending) }
        return fetched
    }

    /// Starts sending queued parts unless that is under way already.
    private func startAudioLane() {
        lock.withLock {
            guard audioLane == nil, !isStopped, !isDeletingAll, !state.deleteAllIncomplete,
                  !state.pendingAudioSaves.isEmpty else { return }
            audioLane = Task { await self.sendAudio() }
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
            await MainActor.run {
                guard let sink else { return }
                if wentThrough { sink.handleChangesWentThrough() }
                if !reported.isEmpty { sink.handleAudioSendFailures(reported) }
            }
            if keep {
                lock.withLock { audioLane = nil }
                return
            }
        }
    }

    /// For tests: returns once no part is being sent.
    func audioSent() async {
        while let lane = lock.withLock({ audioLane }) { await lane.value }
    }

    /// Tells sync what a failed run means. Getting through again clears an
    /// offline it was told of.
    private func report(_ error: Error?) async {
        switch error {
        case NoteSyncDriveError.offline?:
            lock.withLock { reportedOffline = true }
            await MainActor.run { sink?.handleNetworkChange(isOnline: false) }
        case NoteSyncDriveError.signedOut?, NoteSyncDriveError.drive(.accountNeedsAttention)?:
            await MainActor.run { sink?.handleSendFailures([.accountNeedsAttention]) }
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
        if wasOffline { await MainActor.run { sink?.handleNetworkChange(isOnline: true) } }
    }

    /// The first run writes the format file, or reads the one there. A
    /// folder that had one and lost it was emptied by another device: sync
    /// pauses and every note stays on this Mac. That is also how a folder
    /// without one reads to a Mac whose notes carry Drive tags (its state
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
        let hadSynced = checked ? true : await hasDriveTags()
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
    private func hasDriveTags() async -> Bool {
        let tags = await MainActor.run { sink?.notesWithSyncTags() ?? [:] }
        return tags.values.contains { NoteSyncDriveFileTag.decode($0) != nil }
    }

    /// Another device emptied the folder: sync stops, notes stay.
    private func emptiedElsewhere() async -> NoteSyncDriveError {
        await MainActor.run { sink?.handleZoneDeleted() }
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
    /// Notes this Mac synced that aren't there any more were deleted.
    private func fetchEverything(_ client: DriveClient) async throws {
        // Asked first, so a change made while listing is read next time.
        let startToken = try await client.startPageToken()
        let sorted = NoteSyncDriveLayout.sort(try await client.listAll())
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
        // What this Mac knows was synced: its state, and the store's tags
        // (in case the state was lost).
        var known = Set(lock.withLock { state.noteFiles }.values)
        let tagged = await MainActor.run { sink?.notesWithSyncTags() ?? [:] }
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
        if !merged.isEmpty { enqueueSaves(Array(merged.keys)) }
    }

    /// The second copies the coordinator merged: one of a note it skipped
    /// (a copy this version can't read) stays in Drive.
    private static func merged(_ extras: [UUID: [String]], by change: NoteSyncRemoteChange) -> [UUID: [String]] {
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
            if !merged.isEmpty { enqueueSaves(Array(merged.keys)) }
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
            return nil
        }
        // A copy merged into the kept file carries no version, so the next
        // save of the note reads the kept file before writing it.
        let tag = kept.map { NoteSyncDriveFileTag(fileID: $0.id, version: nil) }
            ?? NoteSyncDriveFileTag(fileID: file.id, version: file.version)
        return NoteSyncFetched(noteID: id, payload: payload, systemFields: tag.encoded())
    }

    /// What the coordinator made of the records. Throws `notApplied` when
    /// it didn't look at them.
    @discardableResult
    private func apply(_ records: [NoteSyncFetched], deletions: [UUID]) async throws -> NoteSyncRemoteChange {
        guard !records.isEmpty || !deletions.isEmpty else { return NoteSyncRemoteChange() }
        let events = self.events
        let change: NoteSyncRemoteChange? = await MainActor.run {
            guard let change = sink?.handleFetched(records, deletions: deletions) else { return nil }
            if change != NoteSyncRemoteChange() { events.remoteChange(change) }
            return change
        }
        guard let change, !change.notTaken else { throw NoteSyncDriveError.notApplied }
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
                await MainActor.run { sink?.handleDeleted(id: id) }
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
        await MainActor.run {
            guard let sink else { return }
            if changed { sink.handleChangesWentThrough() }
            if !sendFailures.isEmpty { sink.handleSendFailures(sendFailures) }
            if !sentAudioFailures.isEmpty { sink.handleAudioSendFailures(sentAudioFailures) }
            sink.handleSendApplied()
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
              let outgoing = await MainActor.run(body: { sink?.outgoingAudio(for: part) }) else {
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
            await Task { @MainActor in await self.sink?.handleAudioPartSaved(part) }.value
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

    /// A part this Mac uploaded is asked for by its file's ID; any other,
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
            await MainActor.run { sink?.handleAudioPartDeleted(part) }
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
        guard let outgoing = await MainActor.run(body: { sink?.outgoing(for: id) }) else {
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
            let fields = NoteSyncDriveFileTag(fileID: saved.id, version: saved.version).encoded()
            await MainActor.run { sink?.handleSaved(id: id, systemFields: fields) }
            await removeExtraCopies(client, of: id, keeping: saved.id)
            return .done
        } catch {
            return outcome(of: error, noteID: id, isDelete: false)
        }
    }

    /// Another device changed the note's file since this Mac last read it:
    /// its copy goes to the coordinator to merge, which sends the merge again.
    private func conflict(_ client: DriveClient, id: UUID, file: NoteSyncDriveLayout.File) async throws -> SendOutcome {
        let payload = try await client.download(fileID: file.id)
        mutate { $0.noteFiles[file.id] = id }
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

    static func loadState(from url: URL) -> NoteSyncDriveEngineState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(NoteSyncDriveEngineState.self, from: data) else {
            return NoteSyncDriveEngineState()
        }
        return state
    }

    /// For tests.
    var currentState: NoteSyncDriveEngineState { lock.withLock { state } }
}

/// One run's Drive requests: the token added, refreshed once when Drive
/// refuses it, and each reply read into a value or a `NoteSyncDriveError`.
struct DriveClient: Sendable {
    let transport: NoteSyncDriveTransport
    let tokens: NoteSyncDriveTokenProvider

    func call(_ request: URLRequest) async throws -> Data {
        try await exchange(request).0
    }

    /// The reply itself, for a header or a status that isn't a failure
    /// (`accepting`, such as a resumable upload's 308).
    func exchange(_ request: URLRequest, accepting: Set<Int> = []) async throws -> (Data, HTTPURLResponse) {
        var refreshed = false
        while true {
            let token: String
            do {
                token = try await tokens.accessToken(forceRefresh: refreshed)
            } catch let error as NoteSyncDriveError {
                throw error
            } catch let error as URLError where Self.isOffline(error) {
                throw NoteSyncDriveError.offline
            } catch {
                throw NoteSyncDriveError.signedOut
            }
            let data: Data
            let response: HTTPURLResponse
            do {
                (data, response) = try await transport.send(NoteSyncDriveAPI.authorized(request, accessToken: token))
            } catch let error as URLError where Self.isOffline(error) {
                throw NoteSyncDriveError.offline
            }
            if accepting.contains(response.statusCode) { return (data, response) }
            switch NoteSyncDriveAPI.failure(status: response.statusCode, body: data) {
            case nil:
                return (data, response)
            case .tokenExpired? where !refreshed:
                refreshed = true
            case let failure?:
                throw NoteSyncDriveError.drive(failure)
            }
        }
    }

    static func isOffline(_ error: URLError) -> Bool {
        [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed]
            .contains(error.code)
    }

    private func decode<T>(_ data: Data, _ read: (Data) throws -> T) throws -> T {
        do { return try read(data) } catch { throw NoteSyncDriveError.unreadable }
    }

    func startPageToken() async throws -> String {
        try decode(try await call(NoteSyncDriveAPI.startPageTokenRequest()), NoteSyncDriveAPI.decodeStartPageToken)
    }

    func changes(pageToken: String) async throws -> NoteSyncDriveAPI.ChangeList {
        try decode(try await call(NoteSyncDriveAPI.changesRequest(pageToken: pageToken)), NoteSyncDriveAPI.decodeChangeList)
    }

    func listAll() async throws -> [NoteSyncDriveLayout.File] {
        var files: [NoteSyncDriveLayout.File] = []
        var pageToken: String?
        repeat {
            let page = try decode(try await call(NoteSyncDriveAPI.listRequest(pageToken: pageToken)), NoteSyncDriveAPI.decodeFileList)
            files += page.files
            pageToken = page.nextPageToken
        } while pageToken != nil
        return files
    }

    func find(name: String) async throws -> [NoteSyncDriveLayout.File] {
        var files: [NoteSyncDriveLayout.File] = []
        var pageToken: String?
        repeat {
            let page = try decode(try await call(NoteSyncDriveAPI.findRequest(name: name, pageToken: pageToken)), NoteSyncDriveAPI.decodeFileList)
            files += page.files
            pageToken = page.nextPageToken
        } while pageToken != nil
        return files
    }

    func metadata(fileID: String) async throws -> NoteSyncDriveLayout.File {
        try decode(try await call(NoteSyncDriveAPI.metadataRequest(fileID: fileID)), NoteSyncDriveAPI.decodeFile)
    }

    func download(fileID: String) async throws -> Data {
        try await call(NoteSyncDriveAPI.downloadRequest(fileID: fileID))
    }

    func create(name: String, appProperties: [String: String], content: Data, contentType: String) async throws -> NoteSyncDriveLayout.File {
        let request = try NoteSyncDriveAPI.createRequest(name: name, appProperties: appProperties, content: content, contentType: contentType)
        return try decode(try await call(request), NoteSyncDriveAPI.decodeFile)
    }

    func update(fileID: String, appProperties: [String: String], content: Data, contentType: String) async throws -> NoteSyncDriveLayout.File {
        let request = try NoteSyncDriveAPI.updateRequest(fileID: fileID, appProperties: appProperties, content: content, contentType: contentType)
        return try decode(try await call(request), NoteSyncDriveAPI.decodeFile)
    }

    func delete(fileID: String) async throws {
        _ = try await call(NoteSyncDriveAPI.deleteRequest(fileID: fileID))
    }

    /// Sends `range` of `file` as a new Drive file, a chunk at a time,
    /// through one resumable session.
    func upload(name: String, appProperties: [String: String], file: URL, range: Range<Int64>) async throws -> NoteSyncDriveLayout.File {
        let total = Int64(range.count)
        let start = try NoteSyncDriveAPI.resumableCreateRequest(
            name: name,
            appProperties: appProperties,
            contentType: "application/octet-stream",
            byteCount: total
        )
        let (_, response) = try await exchange(start)
        guard let session = NoteSyncDriveAPI.resumableSessionURL(from: response) else { throw NoteSyncDriveError.unreadable }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var offset: Int64 = 0
        while true {
            try Task.checkCancellation()
            let length = min(Int64(NoteSyncDriveAPI.chunkSize), total - offset)
            try input.seek(toOffset: UInt64(range.lowerBound + offset))
            let body = try input.read(upToCount: Int(length)) ?? Data()
            guard body.count == Int(length) else { throw NoteAudioPartsError.pastEnd }
            var request = NoteSyncDriveAPI.chunkRequest(sessionURL: session, offset: offset, length: length, total: total)
            request.httpBody = body
            let (data, reply) = try await exchange(request, accepting: [308])
            switch NoteSyncDriveAPI.chunkReply(status: reply.statusCode, range: reply.value(forHTTPHeaderField: "Range"), body: data) {
            case .finished(let saved)?:
                return saved
            case .next(let next)?:
                // Drive kept less than sent: the rest goes from where it is.
                guard next > offset || length == 0, next < total else { throw NoteSyncDriveError.unreadable }
                offset = next
            case nil:
                throw NoteSyncDriveError.unreadable
            }
        }
    }
}
