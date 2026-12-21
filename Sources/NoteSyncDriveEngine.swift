import Foundation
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
final class NoteSyncDriveEngine: NoteSyncEngineHandle, @unchecked Sendable {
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
    private var timer: Timer?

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
        lock.withLock {
            isStopped = true
            if forgetState {
                state = NoteSyncDriveEngineState()
                try? FileManager.default.removeItem(at: stateURL)
            }
        }
        timer?.invalidate()
        timer = nil
    }

    func enqueueSaves(_ ids: [UUID]) {
        mutate { state in
            for id in ids where !state.pendingSaves.contains(id) { state.pendingSaves.append(id) }
            state.pendingDeletes.removeAll { ids.contains($0) }
        }
        fetchNow()
    }

    func enqueueDeletes(_ ids: [UUID]) {
        mutate { state in
            for id in ids where !state.pendingDeletes.contains(id) { state.pendingDeletes.append(id) }
            state.pendingSaves.removeAll { ids.contains($0) }
        }
        fetchNow()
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
    }

    func enqueueAudioDeletes(_ parts: [NoteAudioPartID]) {
        mutate { state in
            for name in parts.map(\.recordName) where !state.pendingAudioDeletes.contains(name) {
                state.pendingAudioDeletes.append(name)
            }
        }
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

    // Audio goes through Drive in the next step (#1009 step 2). Until then
    // the engine isn't reachable from Settings; these say nothing is there.

    func lookUpAudioParts(_ parts: [NoteAudioPartID]) async throws -> NoteAudioPartsLookup {
        NoteAudioPartsLookup(found: [], unread: Set(parts))
    }

    func audioParts(ofNotes ids: Set<UUID>) async throws -> [NoteAudioPartID] {
        throw NoteSyncDriveError.unreadable
    }

    func allAudioParts() async throws -> [NoteAudioPartInICloud] {
        throw NoteSyncDriveError.unreadable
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

    /// Deletes every file in the folder, notes first, then the format file
    /// last, so a device that reads the folder meanwhile never finds audio
    /// without its notes.
    func deleteAllFromICloud() async throws -> Bool {
        mutate { state in
            state.pendingSaves = []
            state.pendingDeletes = []
            state.pendingAudioSaves = []
            state.pendingAudioDeletes = []
        }
        let client = DriveClient(transport: transport, tokens: tokens)
        let files = try await client.listAll()
        let ordered = files.sorted { rank($0) < rank($1) }
        var audioLeft = false
        for file in ordered {
            do {
                try await client.delete(fileID: file.id)
            } catch NoteSyncDriveError.drive(.notFound) {
                continue
            } catch {
                if case .audio? = NoteSyncDriveLayout.item(of: file) {
                    audioLeft = true
                } else {
                    throw error
                }
            }
        }
        mutate { state in
            state.noteFiles = [:]
            state.pageToken = nil
            state.formatChecked = false
        }
        return !audioLeft
    }

    private func rank(_ file: NoteSyncDriveLayout.File) -> Int {
        switch NoteSyncDriveLayout.item(of: file) {
        case .note?: 0
        case .audio?: 1
        case nil: 2
        case .format?: 3
        }
    }

    // MARK: - Running

    /// Fetches, then sends what waits. Calls made while one runs are
    /// folded into one more run after it; each returns when a run that
    /// started after it finished. False when sync stopped or a fetch failed.
    @discardableResult
    func run() async -> Bool {
        let startsNow: Bool = lock.withLock {
            guard !isStopped else { return false }
            if isRunning {
                runAgain = true
                return false
            }
            isRunning = true
            return true
        }
        guard startsNow else {
            if lock.withLock({ isStopped }) { return false }
            return await withCheckedContinuation { continuation in
                lock.withLock { waiters.append(continuation) }
            }
        }
        var result = false
        while true {
            result = await runOnce()
            let again: Bool = lock.withLock {
                defer { runAgain = false }
                return runAgain && !isStopped
            }
            if !again { break }
        }
        let waiting: [CheckedContinuation<Bool, Never>] = lock.withLock {
            isRunning = false
            defer { waiters = [] }
            return waiters
        }
        for waiter in waiting { waiter.resume(returning: result) }
        return result
    }

    private func runOnce() async -> Bool {
        let client = DriveClient(transport: transport, tokens: tokens)
        let fetched: Bool
        do {
            try await checkFormat(client)
            try await fetch(client)
            fetched = true
        } catch NoteSyncDriveError.offline {
            await MainActor.run { sink?.handleNetworkChange(isOnline: false) }
            return false
        } catch NoteSyncDriveError.newerFormat {
            print("[NoteSync] Drive holds a newer format; sync waits for an update")
            return false
        } catch {
            print("[NoteSync] Drive fetch failed")
            fetched = false
        }
        guard !lock.withLock({ isStopped }) else { return false }
        await send(client)
        let pending = lock.withLock { state.pendingCount }
        await MainActor.run { sink?.handleFetchFinished(pending: pending) }
        return fetched
    }

    /// The first run writes the format file, or reads the one there. A
    /// folder that had one and lost it was emptied by another device.
    private func checkFormat(_ client: DriveClient) async throws {
        let checked = lock.withLock { state.formatChecked }
        let files = try await client.find(name: NoteSyncDriveLayout.formatFileName)
        if let file = files.sorted(by: { $0.id < $1.id }).first {
            if !checked {
                let content = try await client.download(fileID: file.id)
                guard let format = NoteSyncDriveLayout.format(of: content) else { throw NoteSyncDriveError.unreadable }
                guard format <= NoteSyncDriveLayout.format else { throw NoteSyncDriveError.newerFormat(format) }
                mutate { $0.formatChecked = true }
            }
            return
        }
        if checked {
            // Deleted elsewhere (Turn Off and Delete on another device).
            mutate { state in
                state = NoteSyncDriveEngineState()
            }
            await MainActor.run { sink?.handleZoneDeleted() }
            stop(forgetState: true)
            throw NoteSyncDriveError.unreadable
        }
        _ = try await client.create(
            name: NoteSyncDriveLayout.formatFileName,
            appProperties: NoteSyncDriveLayout.formatProperties,
            content: NoteSyncDriveLayout.formatFileContent(),
            contentType: "application/json"
        )
        mutate { $0.formatChecked = true }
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
    /// Notes this Mac knew that aren't there any more were deleted.
    private func fetchEverything(_ client: DriveClient) async throws {
        // Asked first, so a change made while listing is read next time.
        let startToken = try await client.startPageToken()
        let sorted = NoteSyncDriveLayout.sort(try await client.listAll())
        var records: [NoteSyncFetched] = []
        var files: [String: UUID] = [:]
        for (item, file) in sorted.kept {
            guard case .note(let id) = item else { continue }
            files[file.id] = id
            if let record = try await fetchNote(client, id: id, file: file) { records.append(record) }
        }
        // A note written twice at once: the other copies are merged into
        // the kept one here, and removed once this Mac has saved the merge.
        var extras: [String] = []
        for (item, group) in sorted.extra {
            guard case .note(let id) = item else { continue }
            for file in group {
                if let record = try await fetchNote(client, id: id, file: file, tagWith: sorted.kept[item]) {
                    records.append(record)
                }
                extras.append(file.id)
            }
        }
        let known = lock.withLock { state.noteFiles }
        let present = Set(files.values)
        let deletions = Array(Set(known.values).subtracting(present))
        try await apply(records, deletions: deletions)
        for id in extras {
            try? await client.delete(fileID: id)
        }
        mutate { state in
            state.noteFiles = files
            state.pageToken = startToken
        }
    }

    private func fetchChanges(_ client: DriveClient, from token: String) async throws {
        var pageToken = token
        while true {
            let page = try await client.changes(pageToken: pageToken)
            var records: [NoteSyncFetched] = []
            var deletions: [UUID] = []
            var files = lock.withLock { state.noteFiles }
            for change in page.changes {
                if change.removed {
                    if let id = files.removeValue(forKey: change.fileID) {
                        // Another copy of the same note may still be there.
                        if !files.values.contains(id) { deletions.append(id) }
                    }
                    continue
                }
                guard let file = change.file, case .note(let id)? = NoteSyncDriveLayout.item(of: file) else { continue }
                if let other = files.first(where: { $0.value == id && $0.key != file.id }), other.key < file.id {
                    // A second copy of a note: merged into the one kept.
                    let kept = NoteSyncDriveLayout.File(id: other.key, name: file.name)
                    if let record = try await fetchNote(client, id: id, file: file, tagWith: kept) { records.append(record) }
                    try? await client.delete(fileID: file.id)
                    continue
                }
                files[file.id] = id
                if let record = try await fetchNote(client, id: id, file: file) { records.append(record) }
            }
            try await apply(records, deletions: deletions)
            let next = page.nextPageToken
            mutate { state in
                state.noteFiles = files
                if next == nil, let newToken = page.newStartPageToken { state.pageToken = newToken }
            }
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

    private func apply(_ records: [NoteSyncFetched], deletions: [UUID]) async throws {
        guard !records.isEmpty || !deletions.isEmpty else { return }
        let events = self.events
        await MainActor.run {
            guard let change = sink?.handleFetched(records, deletions: deletions),
                  change != NoteSyncRemoteChange() else { return }
            events.remoteChange(change)
        }
    }

    // MARK: Sending

    private func send(_ client: DriveClient) async {
        let (saves, deletes) = lock.withLock { (state.pendingSaves, state.pendingDeletes) }
        var failures: [NoteSyncSendFailure] = []
        var wentThrough = false
        var stopSending = false

        for id in deletes {
            guard !stopSending else { break }
            switch await deleteNote(client, id: id) {
            case .done:
                wentThrough = true
                mutate { $0.pendingDeletes.removeAll { $0 == id } }
                await MainActor.run { sink?.handleDeleted(id: id) }
            case .keep(let failure):
                // Offline or an account to look at: kept and sent again.
                if let failure { failures.append(failure) }
                stopSending = true
            case .drop(let failure):
                mutate { $0.pendingDeletes.removeAll { $0 == id } }
                failures.append(failure)
            case .skip:
                mutate { $0.pendingDeletes.removeAll { $0 == id } }
            }
        }

        for id in saves {
            guard !stopSending, !lock.withLock({ isStopped }) else { break }
            switch await saveNote(client, id: id) {
            case .done:
                wentThrough = true
                mutate { $0.pendingSaves.removeAll { $0 == id } }
            case .keep(let failure):
                if let failure { failures.append(failure) }
                stopSending = true
            case .drop(let failure):
                mutate { $0.pendingSaves.removeAll { $0 == id } }
                failures.append(failure)
            case .skip:
                mutate { $0.pendingSaves.removeAll { $0 == id } }
            }
        }

        let sendFailures = failures
        let changed = wentThrough
        await MainActor.run {
            guard let sink else { return }
            if changed { sink.handleChangesWentThrough() }
            if !sendFailures.isEmpty { sink.handleSendFailures(sendFailures) }
            sink.handleSendApplied()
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
            return .done
        } catch {
            return outcome(of: error, noteID: id, isDelete: true)
        }
    }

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
        var refreshed = false
        while true {
            let token: String
            do {
                token = try await tokens.accessToken(forceRefresh: refreshed)
            } catch let error as NoteSyncDriveError {
                throw error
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
            switch NoteSyncDriveAPI.failure(status: response.statusCode, body: data) {
            case nil:
                return data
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
        try decode(try await call(NoteSyncDriveAPI.findRequest(name: name)), NoteSyncDriveAPI.decodeFileList).files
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
}
