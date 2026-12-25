import Foundation
import CoreData
import QuillNoteSyncCore
import QuillAITextCore
import QuillSummaryFormatCore
import QuillNoteCore

struct DeletedPipelineHistoryAssets: Equatable, Sendable {
    let historyID: UUID
    let audioFileName: String?
    let transcriptFileName: String?
}

enum PipelineHistoryStoreError: Error {
    case storeUnavailable
    case durableStoreUnavailable
    case historyEntryNotFound
}

/// A local note write, reported to iCloud sync through `onChange`.
enum PipelineHistoryChange: Equatable, Sendable {
    case saved(UUID)
    /// `wasSynced`: the note had reached iCloud (it has system fields).
    /// `audio`: set when the note had audio, so parts may be in iCloud.
    case deleted(UUID, wasSynced: Bool, audio: NoteAudioSyncState? = nil)
    /// The note's audio file changed; parts of the previous one may be in
    /// iCloud. Reported before the note's `.saved`.
    case audioReplaced(UUID, previous: NoteAudioSyncState)
}

enum NoteSyncApplyResult: Equatable, Sendable {
    case inserted
    /// `needsUpload`: this Mac had newer field groups, so the merged note
    /// goes back up.
    case updated(needsUpload: Bool)
}

enum PipelineHistorySyncError: Error {
    /// A record for a note this Mac doesn't have lacks a required field.
    case incompleteRecord
    /// A known field holds a value this build can't read.
    case unreadableRecord
}

struct HistoryArchiveSnapshotComponent: Codable, Equatable, Sendable {
    enum Identifier: String, Codable, CaseIterable, Sendable {
        case sqlite
        case sqliteWAL
        case sqliteSHM
        case assetReferenceSnapshot
        case audio
        case transcripts
        case cloudTranscriptionJobs
        case legacyRecoveryEvidence
    }

    let identifier: Identifier
    let relativePath: String
    let byteCount: UInt64
    let isDirectory: Bool
}

struct HistoryArchiveSnapshot: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let id: UUID
    let archivedAt: Date
    let components: [HistoryArchiveSnapshotComponent]
}

enum PipelineHistoryStoreAvailability: Equatable, Sendable {
    case ready
    case unavailable
}

enum PipelineHistoryDurability: Equatable, Sendable {
    case durable
    case inMemory
}

enum PipelineHistoryReferenceTrust: Equatable, Sendable {
    case complete
    case recovered
    case unavailable

    var permitsStartupReferenceCleanup: Bool {
        self == .complete
    }
}

enum PipelineHistoryAssetReferenceSnapshotState: Equatable {
    case matches
    case missing
    case mismatch
    case unavailable
}

private struct PipelineHistoryAssetReferenceSnapshot: Codable, Equatable {
    let audioFileNames: [String]
    let transcriptFileNames: [String]

    init(audioFileNames: Set<String>, transcriptFileNames: Set<String>) {
        self.audioFileNames = audioFileNames.sorted()
        self.transcriptFileNames = transcriptFileNames.sorted()
    }
}

final class PipelineHistoryStore {
    /// Built once and treated as immutable after static initialization. Sharing
    /// the schema prevents multiple entity descriptions from claiming the same
    /// NSManagedObject subclass when several in-memory stores coexist in tests.
    nonisolated(unsafe) private static let managedObjectModel = makeModel()

    private let container: NSPersistentContainer
    private var didReportRowsSharingAnID = false
    private let contextSaver: (NSManagedObjectContext) throws -> Void
    private let historyFetcher: (NSManagedObjectContext, NSFetchRequest<PipelineHistoryEntry>) throws -> [PipelineHistoryEntry]
    private let assetReferenceSnapshotURL: URL?
    private var isStoreLoaded: Bool
    private var canSynchronizeAssetReferenceSnapshot = false
    private(set) var hadPersistentStoreAtLoad: Bool
    private(set) var availability: PipelineHistoryStoreAvailability
    private(set) var loadError: Error?
    private(set) var durability: PipelineHistoryDurability
    private(set) var referenceTrust: PipelineHistoryReferenceTrust
    /// True for stores made in memory on purpose (tests), as opposed to a
    /// durable store that fell back to memory after a load failure.
    private let usesInMemoryStoreByDesign: Bool
    /// The clock used to stamp field changes and deletions. Tests replace it.
    var now: () -> Date = Date.init
    /// Called after every successful local write. Applying a synced record
    /// (`applySynced`, `removeSynced`) never calls it, so nothing echoes.
    var onChange: (([PipelineHistoryChange]) -> Void)?
    /// The notes' speaker labels (#190), kept in files of their own. They
    /// join a note's record when it's sent, and are written when one comes.
    var speakers: (read: (UUID) -> Data?, write: (UUID, Data) throws -> Void)?

    private var isDurableStore: Bool {
        durability == .durable
    }

    convenience init() {
        self.init(inMemory: false)
    }

    convenience init(inMemory: Bool) {
        self.init(
            storeURL: inMemory ? nil : Self.defaultStoreURL(),
            usesInMemoryStore: inMemory,
            persistentStoreLoader: Self.loadPersistentStoresSynchronously
        )
    }

    convenience init(storeURL: URL) {
        self.init(
            storeURL: storeURL,
            persistentStoreLoader: Self.loadPersistentStoresSynchronously
        )
    }

    convenience init(
        storeURL: URL,
        persistentStoreLoader: @escaping (NSPersistentContainer) -> Error?
    ) {
        self.init(
            storeURL: storeURL,
            usesInMemoryStore: false,
            persistentStoreLoader: persistentStoreLoader
        )
    }

    convenience init(
        storeURL: URL,
        persistentStoreLoader: @escaping (NSPersistentContainer) -> Error?,
        contextSaver: @escaping (NSManagedObjectContext) throws -> Void
    ) {
        self.init(
            storeURL: storeURL,
            usesInMemoryStore: false,
            persistentStoreLoader: persistentStoreLoader,
            contextSaver: contextSaver
        )
    }

    convenience init(
        storeURL: URL,
        historyFetcher: @escaping (
            NSManagedObjectContext,
            NSFetchRequest<PipelineHistoryEntry>
        ) throws -> [PipelineHistoryEntry]
    ) {
        self.init(
            storeURL: storeURL,
            usesInMemoryStore: false,
            persistentStoreLoader: Self.loadPersistentStoresSynchronously,
            historyFetcher: historyFetcher
        )
    }

    private init(
        storeURL: URL?,
        usesInMemoryStore: Bool,
        persistentStoreLoader: @escaping (NSPersistentContainer) -> Error?,
        contextSaver: @escaping (NSManagedObjectContext) throws -> Void = { context in
            try context.save()
        },
        historyFetcher: @escaping (
            NSManagedObjectContext,
            NSFetchRequest<PipelineHistoryEntry>
        ) throws -> [PipelineHistoryEntry] = { context, request in
            try context.fetch(request)
        }
    ) {
        container = NSPersistentContainer(
            name: "PipelineHistory",
            managedObjectModel: Self.managedObjectModel
        )
        self.contextSaver = contextSaver
        self.historyFetcher = historyFetcher
        assetReferenceSnapshotURL = Self.assetReferenceSnapshotURL(for: storeURL)
        isStoreLoaded = false
        hadPersistentStoreAtLoad = Self.hasPersistentStoreFiles(at: storeURL)
        availability = .ready
        loadError = nil
        durability = usesInMemoryStore ? .inMemory : .durable
        referenceTrust = .unavailable
        usesInMemoryStoreByDesign = usesInMemoryStore

        if usesInMemoryStore {
            configureInMemoryStore()
            loadError = persistentStoreLoader(container)
            isStoreLoaded = loadError == nil
            availability = isStoreLoaded ? .ready : .unavailable
            referenceTrust = .unavailable
            return
        }

        configurePersistentStore(at: storeURL)
        if let error = persistentStoreLoader(container) {
            loadError = error
            availability = .unavailable
            durability = .inMemory
            referenceTrust = .unavailable
            removeLoadedPersistentStores()
            configureInMemoryStore()
            isStoreLoaded = Self.loadPersistentStoresSynchronously(container: container) == nil
            print("[PipelineHistoryStore] Persistent history is unavailable; preserving the original store files.")
            return
        }

        isStoreLoaded = true
        availability = .ready
        durability = .durable
        referenceTrust = Self.makeReferenceTrust(
            isStoreLoaded: true,
            usesInMemoryStore: false,
            storeURL: storeURL
        )
    }

    @discardableResult
    func verifyHistoryReadable() -> Bool {
        guard availability == .ready, isStoreLoaded else {
            referenceTrust = .unavailable
            return false
        }
        var fetchError: Error?
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.fetchLimit = 1
                request.includesPropertyValues = false
                _ = try historyFetcher(container.viewContext, request)
            } catch {
                fetchError = error
            }
        }
        if let fetchError {
            markHistoryUnavailable(fetchError)
            return false
        }
        return true
    }

    func loadAllHistory() -> [PipelineHistoryItem] {
        guard availability == .ready, isStoreLoaded else {
            referenceTrust = .unavailable
            return []
        }
        var result: [PipelineHistoryItem] = []
        var fetchError: Error?
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
                let entities = try historyFetcher(container.viewContext, request)
                result = entities.compactMap(Self.makeHistoryItem(from:))
                reportRowsSharingAnIDOnce(result)
            } catch {
                fetchError = error
            }
        }
        if let fetchError {
            markHistoryUnavailable(fetchError)
        }
        return result
    }

    /// Says once per store, with no note content, how many rows share a
    /// note ID with another (#840). The store no longer makes them; this keeps
    /// an older one diagnosable. Call inside `performAndWait`.
    private func reportRowsSharingAnIDOnce(_ history: [PipelineHistoryItem]) {
        guard !didReportRowsSharingAnID, !history.isEmpty else { return }
        didReportRowsSharingAnID = true
        let extra = history.count - Set(history.map(\.id)).count
        if extra > 0 {
            print("[PipelineHistoryStore] \(extra) note row(s) share an ID with another row.")
        }
    }

    private func markHistoryUnavailable(_ error: Error) {
        availability = .unavailable
        isStoreLoaded = false
        loadError = error
        referenceTrust = .unavailable
        canSynchronizeAssetReferenceSnapshot = false
    }

    func detachForHistoryArchive() throws {
        guard availability == .unavailable else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        try detachPersistentStores()
        isStoreLoaded = false
        canSynchronizeAssetReferenceSnapshot = false
    }

    func detachForArchiveVerification() throws {
        try detachPersistentStores()
    }

    private func detachPersistentStores() throws {
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                container.viewContext.reset()
                let coordinator = container.persistentStoreCoordinator
                for store in coordinator.persistentStores {
                    try coordinator.remove(store)
                }
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
    }

    func assetReferenceSnapshotState(
        audioFileNames: Set<String>,
        transcriptFileNames: Set<String>
    ) -> PipelineHistoryAssetReferenceSnapshotState {
        guard availability == .ready else {
            canSynchronizeAssetReferenceSnapshot = false
            return .unavailable
        }
        guard let assetReferenceSnapshotURL else {
            canSynchronizeAssetReferenceSnapshot = false
            return .unavailable
        }
        guard FileManager.default.fileExists(atPath: assetReferenceSnapshotURL.path) else {
            canSynchronizeAssetReferenceSnapshot = false
            return .missing
        }
        do {
            let snapshot = try JSONDecoder().decode(
                PipelineHistoryAssetReferenceSnapshot.self,
                from: Data(contentsOf: assetReferenceSnapshotURL)
            )
            let currentSnapshot = PipelineHistoryAssetReferenceSnapshot(
                audioFileNames: audioFileNames,
                transcriptFileNames: transcriptFileNames
            )
            let state: PipelineHistoryAssetReferenceSnapshotState = snapshot == currentSnapshot
                ? .matches
                : .mismatch
            canSynchronizeAssetReferenceSnapshot = state == .matches
            return state
        } catch {
            canSynchronizeAssetReferenceSnapshot = false
            return .unavailable
        }
    }

    @discardableResult
    func bootstrapAssetReferenceSnapshot(
        audioFileNames: Set<String>,
        transcriptFileNames: Set<String>
    ) -> Bool {
        guard availability == .ready,
              assetReferenceSnapshotState(
            audioFileNames: audioFileNames,
            transcriptFileNames: transcriptFileNames
        ) == .missing else {
            return false
        }
        do {
            try saveAssetReferenceSnapshot(
                audioFileNames: audioFileNames,
                transcriptFileNames: transcriptFileNames
            )
            canSynchronizeAssetReferenceSnapshot = true
            return true
        } catch {
            return false
        }
    }

    func saveAssetReferenceSnapshot(
        audioFileNames: Set<String>,
        transcriptFileNames: Set<String>
    ) throws {
        guard availability == .ready,
              let assetReferenceSnapshotURL else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        let snapshot = PipelineHistoryAssetReferenceSnapshot(
            audioFileNames: audioFileNames,
            transcriptFileNames: transcriptFileNames
        )
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: assetReferenceSnapshotURL, options: .atomic)
    }

    /// Saves a new note. A note is one row (#840): an ID the store already
    /// holds is saved over that row (its sync changes reported, Recently
    /// Deleted kept), never added as a second one, so this is `upsert`.
    func append(_ item: PipelineHistoryItem, maxCount: Int) throws -> [DeletedPipelineHistoryAssets] {
        try upsert(item, maxCount: maxCount)
    }

    /// `keepsImportedDeletion` is for snapshot imports only: a new row then
    /// keeps the item's `deletedAt`, so a note archived while in Recently
    /// Deleted stays there. Every other save leaves `deletedAt` to
    /// `setDeletedAt`.
    func upsert(
        _ item: PipelineHistoryItem,
        maxCount: Int,
        requiresDurableStore: Bool = false,
        keepsImportedDeletion: Bool = false
    ) throws -> [DeletedPipelineHistoryAssets] {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        if requiresDurableStore, !isDurableStore {
            throw PipelineHistoryStoreError.durableStoreUnavailable
        }

        var thrownError: Error?
        var stamping = StampingResult(changed: false)
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.predicate = NSPredicate(format: "id == %@", item.id as CVarArg)
                let existing = try container.viewContext.fetch(request).first
                let entity = existing ?? PipelineHistoryEntry(context: container.viewContext)
                stamping = applyStamping(item, to: entity, isNew: existing == nil)
                if existing == nil, keepsImportedDeletion {
                    entity.deletedAt = item.deletedAt
                }
                try saveContext()
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        let changes = stamping.changes(for: item.id)
        if !changes.isEmpty { onChange?(changes) }
        let deletedAssets = try trim(
            to: maxCount,
            shouldSynchronizeAssetReferenceSnapshot: false
        )
        synchronizeAssetReferenceSnapshot()
        return deletedAssets
    }

    /// The saved note's clock, or nil when the note isn't saved. Items kept in
    /// memory carry the clock they were loaded with.
    func fieldClock(id: UUID) -> NoteFieldClock? {
        guard availability == .ready, isStoreLoaded else { return nil }
        var clock: NoteFieldClock?
        container.viewContext.performAndWait {
            let request = pipelineHistoryRequest()
            request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
            clock = (try? container.viewContext.fetch(request).first).flatMap {
                Self.decodeClock($0.fieldClockJSON)
            }
        }
        return clock
    }

    func update(
        _ item: PipelineHistoryItem,
        requiresDurableStore: Bool = false
    ) throws {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        if requiresDurableStore, !isDurableStore {
            throw PipelineHistoryStoreError.durableStoreUnavailable
        }

        var thrownError: Error?
        var didChangeAssetReferences = false
        var stamping = StampingResult(changed: false)
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.predicate = NSPredicate(format: "id == %@", item.id as CVarArg)
                guard let entity = try container.viewContext.fetch(request).first else {
                    throw PipelineHistoryStoreError.historyEntryNotFound
                }
                didChangeAssetReferences = entity.audioFileName != item.audioFileName
                    || entity.transcriptFileName != item.transcriptFileName
                stamping = applyStamping(item, to: entity, isNew: false)
                try saveContext()
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        let changes = stamping.changes(for: item.id)
        if !changes.isEmpty { onChange?(changes) }
        if didChangeAssetReferences {
            synchronizeAssetReferenceSnapshot()
        }
    }

    /// Moves a note into Recently Deleted (`date` set) or back out (`nil`).
    /// This is the only writer of `deletedAt`.
    @discardableResult
    func setDeletedAt(_ date: Date?, id: UUID) throws -> PipelineHistoryItem {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        guard isDurableStore || usesInMemoryStoreByDesign else {
            throw PipelineHistoryStoreError.durableStoreUnavailable
        }
        var result: PipelineHistoryItem?
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
                guard let entity = try container.viewContext.fetch(request).first else {
                    throw PipelineHistoryStoreError.historyEntryNotFound
                }
                let clock = (Self.decodeClock(entity.fieldClockJSON)
                    ?? NoteFieldClock.uniform(entity.timestamp ?? .distantPast))
                    .setting(.deletion, to: now())
                entity.deletedAt = date
                entity.fieldClockJSON = Self.encodeClock(clock)
                try saveContext()
                result = Self.makeHistoryItem(from: entity)
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        guard let result else { throw PipelineHistoryStoreError.historyEntryNotFound }
        onChange?([.saved(id)])
        return result
    }

    func delete(
        id: UUID,
        requiresDurableStore: Bool = false,
        beforeDeleting: (DeletedPipelineHistoryAssets) -> Void = { _ in }
    ) throws -> DeletedPipelineHistoryAssets? {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        if requiresDurableStore, !isDurableStore {
            throw PipelineHistoryStoreError.durableStoreUnavailable
        }

        var deletedAssets: DeletedPipelineHistoryAssets?
        var wasSynced = false
        var audio: NoteAudioSyncState?
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
                guard let entity = try container.viewContext.fetch(request).first else {
                    throw PipelineHistoryStoreError.historyEntryNotFound
                }
                let assets = Self.deletedAssets(from: entity)
                beforeDeleting(assets)
                deletedAssets = assets
                wasSynced = entity.syncSystemFields != nil
                audio = Self.audioState(of: entity)
                container.viewContext.delete(entity)
                try saveContext()
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        onChange?([.deleted(id, wasSynced: wasSynced, audio: audio)])
        if deletedAssets != nil {
            synchronizeAssetReferenceSnapshot()
        }
        return deletedAssets
    }

    func clearAll(
        requiresDurableStore: Bool = false,
        beforeDeleting: ([DeletedPipelineHistoryAssets]) -> Void = { _ in }
    ) throws -> [DeletedPipelineHistoryAssets] {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        if requiresDurableStore, !isDurableStore {
            throw PipelineHistoryStoreError.durableStoreUnavailable
        }

        var deletedAssets: [DeletedPipelineHistoryAssets] = []
        var changes: [PipelineHistoryChange] = []
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
                let entities = try historyFetcher(container.viewContext, request)
                deletedAssets = entities.map(Self.deletedAssets(from:))
                beforeDeleting(deletedAssets)
                changes = entities.compactMap(Self.deletionChange(for:))
                for entity in entities {
                    container.viewContext.delete(entity)
                }
                try saveContext()
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        if !changes.isEmpty { onChange?(changes) }
        if !deletedAssets.isEmpty {
            synchronizeAssetReferenceSnapshot()
        }
        return deletedAssets
    }

    func trim(
        to maxCount: Int,
        beforeDeleting: ([DeletedPipelineHistoryAssets]) -> Void = { _ in },
        shouldSynchronizeAssetReferenceSnapshot: Bool = true
    ) throws -> [DeletedPipelineHistoryAssets] {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        guard maxCount > 0 else {
            let deletedAssets = try clearAll(beforeDeleting: beforeDeleting)
            return deletedAssets
        }

        var deletedAssets: [DeletedPipelineHistoryAssets] = []
        var changes: [PipelineHistoryChange] = []
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
                let entities = try historyFetcher(container.viewContext, request)
                guard entities.count > maxCount else { return }
                let dropped = entities[maxCount...]
                deletedAssets = dropped.map(Self.deletedAssets(from:))
                beforeDeleting(deletedAssets)
                changes = dropped.compactMap(Self.deletionChange(for:))
                for entity in dropped {
                    container.viewContext.delete(entity)
                }
                try saveContext()
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        if !changes.isEmpty { onChange?(changes) }
        if shouldSynchronizeAssetReferenceSnapshot, !deletedAssets.isEmpty {
            synchronizeAssetReferenceSnapshot()
        }
        return deletedAssets
    }

    // MARK: - iCloud sync

    var isReadyForSync: Bool {
        availability == .ready && isStoreLoaded
    }

    /// The note as it travels to other Macs, with the unknown keys a newer
    /// build sent kept.
    func syncRecord(id: UUID) -> NoteSyncRecord? {
        var record: NoteSyncRecord?
        container.viewContext.performAndWait {
            record = (try? fetchEntry(id: id)).flatMap { $0.map(syncRecord(from:)) }
        }
        return record
    }

    func noteExists(id: UUID) -> Bool? {
        // A store that didn't load is an empty stand-in: it can't tell.
        guard isReadyForSync else { return nil }
        var exists: Bool?
        container.viewContext.performAndWait {
            do {
                exists = try fetchEntry(id: id) != nil
            } catch {
                exists = nil
            }
        }
        return exists
    }

    func syncSystemFields(id: UUID) -> Data? {
        var data: Data?
        container.viewContext.performAndWait {
            data = (try? fetchEntry(id: id))??.syncSystemFields
        }
        return data
    }

    func setSyncSystemFields(_ data: Data?, id: UUID) throws {
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                guard let entity = try fetchEntry(id: id) else {
                    throw PipelineHistoryStoreError.historyEntryNotFound
                }
                entity.syncSystemFields = data
                try saveContext()
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
    }

    /// The marker saying this note's audio is all in iCloud, if set.
    func audioManifest(id: UUID) -> NoteAudioManifest? {
        var data: Data?
        container.viewContext.performAndWait {
            data = (try? fetchEntry(id: id))??.audioSyncManifestJSON
        }
        return data.flatMap(NoteAudioManifest.decode)
    }

    /// Records that the audio is all in iCloud, or with nil that it isn't,
    /// and stamps the audio group so the change wins on other Macs.
    /// `onChange` is not called: the coordinator queues the note itself.
    func setAudioManifest(_ manifest: NoteAudioManifest?, id: UUID) throws {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                guard let entity = try fetchEntry(id: id) else {
                    throw PipelineHistoryStoreError.historyEntryNotFound
                }
                entity.audioSyncManifestJSON = manifest?.encoded()
                Self.stampAudioGroup(of: entity, at: now())
                try saveContext()
            } catch {
                container.viewContext.rollback()
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
    }

    /// Upload keys that applying another Mac's record cleared, until sync
    /// takes them.
    private var clearedUploadKeys: [UUID: String] = [:]

    func takeClearedAudioUploadKeys() -> [UUID: String] {
        defer { clearedUploadKeys = [:] }
        return clearedUploadKeys
    }

    /// The SHA-256 of the audio file this Mac is uploading, which names its
    /// parts. Kept on this Mac only; cleared when the audio file changes.
    func audioUploadKey(id: UUID) -> String? {
        var key: String?
        container.viewContext.performAndWait {
            key = (try? fetchEntry(id: id))??.audioSyncUploadKey
        }
        return key
    }

    func setAudioUploadKey(_ key: String?, id: UUID) throws {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                guard let entity = try fetchEntry(id: id) else {
                    throw PipelineHistoryStoreError.historyEntryNotFound
                }
                entity.audioSyncUploadKey = key
                try saveContext()
            } catch {
                container.viewContext.rollback()
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
    }

    /// When this Mac last used the note's recording (transcribed it,
    /// downloaded it, or played it). Kept on this Mac only: it never syncs,
    /// sits in no field-clock group, and writing it reports no change.
    func audioLastUsedAt(id: UUID) -> Date? {
        var date: Date?
        container.viewContext.performAndWait {
            date = (try? fetchEntry(id: id))??.audioLastUsedAt
        }
        return date
    }

    func setAudioLastUsedAt(_ date: Date, id: UUID) throws {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                guard let entity = try fetchEntry(id: id) else {
                    throw PipelineHistoryStoreError.historyEntryNotFound
                }
                entity.audioLastUsedAt = date
                try saveContext()
            } catch {
                container.viewContext.rollback()
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
    }

    /// Forgets which notes reached iCloud, after the iCloud data went away
    /// (account change, or deleted from iCloud). With `forgettingAudio`
    /// (iCloud lost the audio too) the audio markers go as well, stamped
    /// so a Mac that still holds one can't merge it back.
    func clearAllSyncSystemFields(forgettingAudio: Bool) throws {
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                let request = pipelineHistoryRequest()
                request.predicate = forgettingAudio
                    ? NSPredicate(format: "syncSystemFields != nil OR audioSyncManifestJSON != nil")
                    : NSPredicate(format: "syncSystemFields != nil")
                let entities = try historyFetcher(container.viewContext, request)
                let stamp = now()
                for entity in entities {
                    entity.syncSystemFields = nil
                    if forgettingAudio, entity.audioSyncManifestJSON != nil {
                        entity.audioSyncManifestJSON = nil
                        Self.stampAudioGroup(of: entity, at: stamp)
                    }
                }
                try saveContext()
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
    }

    /// Every note settled enough to send, Recently Deleted included.
    func syncableNoteIDs() -> [UUID] {
        var ids: [UUID] = []
        container.viewContext.performAndWait { ids = syncableEntities().map(\.id) }
        return ids
    }

    /// Every note settled enough to send, newest first. Call inside
    /// `performAndWait`.
    private func syncableEntities() -> [PipelineHistoryEntry] {
        let request = pipelineHistoryRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
        let entities = (try? historyFetcher(container.viewContext, request)) ?? []
        return entities.filter { NoteSyncEligibility.isSyncable(Self.makeHistoryItem(from: $0)) }
    }

    /// One fetch for every syncable note, instead of several per note.
    func audioSyncSnapshots() -> [NoteAudioSyncSnapshot] {
        var snapshots: [NoteAudioSyncSnapshot] = []
        container.viewContext.performAndWait {
            snapshots = syncableEntities().map(Self.audioSyncSnapshot)
        }
        return snapshots
    }

    /// One fetch for every note, settled or not, newest first (#843). Reads
    /// only the audio columns. Nil when the fetch fails.
    func audioSnapshotsOfEveryNote() -> [NoteAudioSyncSnapshot]? {
        var snapshots: [NoteAudioSyncSnapshot]?
        container.viewContext.performAndWait {
            let request = pipelineHistoryRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
            request.propertiesToFetch = ["id", "audioFileName", "audioSyncManifestJSON", "audioSyncUploadKey"]
            snapshots = (try? historyFetcher(container.viewContext, request))?.map(Self.audioSyncSnapshot)
        }
        return snapshots
    }

    private static func audioSyncSnapshot(_ entity: PipelineHistoryEntry) -> NoteAudioSyncSnapshot {
        NoteAudioSyncSnapshot(
            id: entity.id,
            audioFileName: entity.audioFileName,
            manifest: entity.audioSyncManifestJSON.flatMap(NoteAudioManifest.decode),
            uploadKey: entity.audioSyncUploadKey
        )
    }

    /// One fetch for every note, settled or not, so a note still waiting on
    /// its transcription is read as one without a transcript.
    /// The fetch reads only the audio and date columns (#842).
    /// `mayBeCandidate` sees each note from them first, as if it had a
    /// transcript and no unrecovered pieces, the values that rule nothing out.
    /// Only a note it accepts is read in full (transcript and status); any
    /// other is listed as having no transcript, so it can't be a candidate.
    /// Every row is still listed, for the pass's same-ID and same-file checks.
    func audioOffloadSnapshots(
        mayBeCandidate: (NoteAudioOffloadSnapshot) -> Bool = { _ in true }
    ) -> [NoteAudioOffloadSnapshot] {
        var snapshots: [NoteAudioOffloadSnapshot] = []
        container.viewContext.performAndWait {
            let request = pipelineHistoryRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
            request.propertiesToFetch = [
                "id", "audioFileName", "audioSyncManifestJSON", "audioLastUsedAt",
                "recordingEndedAt", "timestamp", "deletedAt"
            ]
            let entities = (try? historyFetcher(container.viewContext, request)) ?? []
            snapshots = entities.map { entity in
                var snapshot = NoteAudioOffloadSnapshot(
                    id: entity.id,
                    audioFileName: entity.audioFileName,
                    manifest: entity.audioSyncManifestJSON.flatMap(NoteAudioManifest.decode),
                    lastUsedAt: entity.audioLastUsedAt,
                    recordingEndedAt: entity.recordingEndedAt,
                    createdAt: entity.timestamp ?? Date(),
                    hasTranscript: true,
                    isRecentlyDeleted: entity.deletedAt != nil,
                    hasUnrecoveredPieces: false
                )
                guard mayBeCandidate(snapshot) else {
                    snapshot.hasTranscript = false
                    return snapshot
                }
                // Reads the rest of this row only.
                let item = Self.makeHistoryItem(from: entity)
                let finished = item.machineStatus == .completed && !item.isIncompleteTranscription
                let hasText = !item.displayedTranscript
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                snapshot.hasTranscript = finished && hasText
                snapshot.hasUnrecoveredPieces = item.hasUnrecoveredRecordingPieces
                return snapshot
            }
        }
        return snapshots
    }

    func isSyncable(id: UUID) -> Bool {
        var syncable = false
        container.viewContext.performAndWait {
            if let entity = (try? fetchEntry(id: id)) ?? nil {
                syncable = NoteSyncEligibility.isSyncable(Self.makeHistoryItem(from: entity))
            }
        }
        return syncable
    }

    /// Saves a record from iCloud, merged field group by field group with
    /// the note on this Mac. The merged clock and deletion are written as
    /// they are, never re-stamped, and `onChange` is not called.
    func applySynced(_ record: NoteSyncRecord, systemFields: Data?) throws -> NoteSyncApplyResult {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        guard !record.hasUnreadableKnownFields else {
            throw PipelineHistorySyncError.unreadableRecord
        }
        var remote = record
        remote.clock = record.clock.roundedToMilliseconds()
        var result: NoteSyncApplyResult?
        var didChangeAssetReferences = false
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                let existing = try fetchEntry(id: remote.noteID)
                var merged: NoteSyncRecord
                let item: PipelineHistoryItem
                let entity: PipelineHistoryEntry
                if let existing {
                    merged = NoteSyncMerge.merge(local: syncRecord(from: existing), remote: remote)
                    item = merged.applied(onto: Self.makeHistoryItem(from: existing))
                    didChangeAssetReferences = existing.audioFileName != item.audioFileName
                        || existing.transcriptFileName != item.transcriptFileName
                    entity = existing
                    result = .updated(needsUpload: merged != remote)
                } else {
                    guard let newItem = remote.newNote() else {
                        throw PipelineHistorySyncError.incompleteRecord
                    }
                    merged = remote
                    item = newItem
                    entity = PipelineHistoryEntry(context: container.viewContext)
                    didChangeAssetReferences = true
                    result = .inserted
                }
                // Another Mac's audio file: this Mac's upload of the old one
                // is moot, and what it sent is left for sync to clean up.
                if entity.audioFileName != item.audioFileName, let key = entity.audioSyncUploadKey {
                    entity.audioSyncUploadKey = nil
                    clearedUploadKeys[remote.noteID] = key
                }
                let speakersKey = NoteSyncField.speakers.rawValue
                if let speakers, case .data(let data)? = merged.fields[speakersKey] {
                    // First: if the note then can't be saved, the record
                    // comes again and merges to the same.
                    if speakers.read(remote.noteID) != data { try speakers.write(remote.noteID, data) }
                    merged.fields[speakersKey] = nil
                }
                Self.apply(item, to: entity)
                entity.fieldClockJSON = Self.encodeClock(merged.clock)
                entity.deletedAt = merged.deletedAt
                entity.syncExtraFieldsJSON = Self.encodeExtraFields(merged.fields)
                if case .data(let manifest)? = merged.fields[NoteSyncField.audioManifest.rawValue] {
                    entity.audioSyncManifestJSON = manifest
                } else {
                    entity.audioSyncManifestJSON = nil
                }
                if let systemFields { entity.syncSystemFields = systemFields }
                try saveContext()
            } catch {
                container.viewContext.rollback()
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        if didChangeAssetReferences { synchronizeAssetReferenceSnapshot() }
        guard let result else { throw PipelineHistoryStoreError.historyEntryNotFound }
        return result
    }

    /// The synced notice state kept beside each note, read in one pass:
    /// dismissed notices (#730) and live "same transcript" markers (#742),
    /// only for notes that have any. A cleared marker isn't listed.
    func noticeState() -> NoteNoticeState {
        guard availability == .ready, isStoreLoaded else { return NoteNoticeState() }
        var state = NoteNoticeState()
        container.viewContext.performAndWait {
            let request = pipelineHistoryRequest()
            request.predicate = NSPredicate(format: "syncExtraFieldsJSON != nil")
            for entity in (try? historyFetcher(container.viewContext, request)) ?? [] {
                let extras = Self.extraFields(of: entity)
                let ids = NoteDismissedNotices.decode(extras[NoteSyncField.dismissedNotices.rawValue])
                if !ids.isEmpty { state.dismissed[entity.id] = ids }
                if let marker = NoteUnchangedRetranscription.decode(
                    extras[NoteSyncField.unchangedRetranscription.rawValue]
                ), !marker.isCleared {
                    state.unchanged[entity.id] = marker
                }
                let conditional = NoteNoticeDismissals.decode(extras[NoteSyncField.noticeDismissals.rawValue])
                if !conditional.isEmpty { state.conditionalDismissals[entity.id] = conditional }
                if let marker = NoteUnchangedSummaryRegeneration.decode(
                    extras[NoteSyncField.unchangedSummaryRegeneration.rawValue]
                ), !marker.isCleared {
                    state.unchangedSummaries[entity.id] = marker
                }
            }
        }
        return state
    }

    /// Every note's dismissed notices (#730), for notes that have any.
    func dismissedNotices() -> [UUID: Set<String>] { noticeState().dismissed }

    /// Every note's live "same transcript" marker (#742).
    func unchangedRetranscriptions() -> [UUID: NoteUnchangedRetranscription] { noticeState().unchanged }

    /// Records that a notice was dismissed on this note, for good, and
    /// stamps the notices group so the dismissal reaches the other devices.
    /// The field is kept beside the note, never on `PipelineHistoryItem`, so
    /// code that copies an item can't drop it.
    func dismissNotice(_ notice: String, id: UUID) throws {
        try updateExtraFields(id: id, group: .notices) { extras in
            let key = NoteSyncField.dismissedNotices.rawValue
            guard !NoteDismissedNotices.decode(extras[key]).contains(notice) else { return nil }
            return NoteDismissedNotices.adding(notice, to: extras)
        }
    }

    /// Saves this note's "same transcript" marker (#742) and stamps its group
    /// so the notice reaches the other devices. Kept beside the note like the
    /// dismissed notices.
    func setUnchangedRetranscription(_ marker: NoteUnchangedRetranscription, id: UUID) throws {
        try updateExtraFields(id: id, group: .unchangedRetranscription) { extras in
            let key = NoteSyncField.unchangedRetranscription.rawValue
            guard NoteUnchangedRetranscription.decode(extras[key]) != marker else { return nil }
            var extras = extras
            extras[key] = marker.value
            return extras
        }
    }

    /// Ends this note's "same transcript" notice on every device (#742):
    /// dismissed, or a new retry started. Writes nothing when the stored
    /// marker is already cleared or there is none, so a retry on a note
    /// that never had the notice doesn't upload the note again.
    func clearUnchangedRetranscription(id: UUID) throws {
        try updateExtraFields(id: id, group: .unchangedRetranscription) { extras in
            let key = NoteSyncField.unchangedRetranscription.rawValue
            guard let current = NoteUnchangedRetranscription.decode(extras[key]), !current.isCleared else { return nil }
            var extras = extras
            extras[key] = NoteUnchangedRetranscription.cleared(at: now()).value
            return extras
        }
    }

    /// Records that a notice was dismissed on this note while `condition`
    /// holds (#745), and stamps the notices group so the dismissal reaches
    /// the other devices.
    func dismissNotice(_ key: String, condition: String, id: UUID) throws {
        try updateExtraFields(id: id, group: .notices) { extras in
            let field = NoteSyncField.noticeDismissals.rawValue
            guard let updated = NoteNoticeDismissals.decode(extras[field])
                .dismissing(key, condition: condition, at: now()) else { return nil }
            var extras = extras
            extras[field] = updated.value
            return extras
        }
    }

    /// Brings back, on every device, the dismissed notices whose keys start
    /// with `prefix` (#745). Writes nothing when none is dismissed, so a
    /// retry on a note without one doesn't upload the note again.
    func endNoticeDismissals(withPrefix prefix: String, id: UUID) throws {
        try updateExtraFields(id: id, group: .notices) { extras in
            let field = NoteSyncField.noticeDismissals.rawValue
            guard let updated = NoteNoticeDismissals.decode(extras[field])
                .ending(keysWithPrefix: prefix, at: now()) else { return nil }
            var extras = extras
            extras[field] = updated.value
            return extras
        }
    }

    /// Saves this note's "same summary" marker (#745) and stamps its group
    /// so the notice reaches the other devices.
    func setUnchangedSummaryRegeneration(_ marker: NoteUnchangedSummaryRegeneration, id: UUID) throws {
        try updateExtraFields(id: id, group: .unchangedSummaryRegeneration) { extras in
            let key = NoteSyncField.unchangedSummaryRegeneration.rawValue
            guard NoteUnchangedSummaryRegeneration.decode(extras[key]) != marker else { return nil }
            var extras = extras
            extras[key] = marker.value
            return extras
        }
    }

    /// Ends this note's "same summary" notice on every device (#745).
    /// Writes nothing when there is none to end.
    func clearUnchangedSummaryRegeneration(id: UUID) throws {
        try updateExtraFields(id: id, group: .unchangedSummaryRegeneration) { extras in
            let key = NoteSyncField.unchangedSummaryRegeneration.rawValue
            guard let current = NoteUnchangedSummaryRegeneration.decode(extras[key]), !current.isCleared else {
                return nil
            }
            var extras = extras
            extras[key] = NoteUnchangedSummaryRegeneration.cleared(at: now()).value
            return extras
        }
    }

    /// Moves speaker labels an earlier version received, and kept as a field
    /// it didn't know, to where they belong. They aren't fetched again.
    func takeKeptSpeakers() {
        guard availability == .ready, isStoreLoaded, let speakers else { return }
        let key = NoteSyncField.speakers.rawValue
        let marker = Data("\"\(key)\"".utf8)
        container.viewContext.performAndWait {
            let request = pipelineHistoryRequest()
            request.predicate = NSPredicate(format: "syncExtraFieldsJSON != nil")
            for entity in (try? historyFetcher(container.viewContext, request)) ?? []
            where entity.syncExtraFieldsJSON?.range(of: marker) != nil {
                var extras = Self.extraFields(of: entity)
                guard case .data(let data)? = extras.removeValue(forKey: key),
                      let kept = NoteSpeakerRecord(data: data) else { continue }
                let current = speakers.read(entity.id).flatMap { NoteSpeakerRecord(data: $0) }
                let merged = current?.merged(with: kept) ?? kept
                do {
                    if merged != current { try speakers.write(entity.id, merged.data) }
                    entity.syncExtraFieldsJSON = extras.isEmpty ? nil : try NoteSyncPayload.encodeFields(extras)
                    try saveContext()
                } catch {
                    // Still kept; the next launch tries again.
                    container.viewContext.rollback()
                }
            }
        }
    }

    /// The note's speaker labels were written (`speakers`): stamps their
    /// group, so the note is sent.
    func speakersChanged(id: UUID) throws {
        try updateExtraFields(id: id, group: .speakers) { $0 }
    }

    /// Rewrites a note's extra fields and stamps `group`. `transform` returns
    /// nil when nothing changes.
    private func updateExtraFields(
        id: UUID,
        group: NoteFieldGroup,
        _ transform: ([String: NoteSyncValue]) -> [String: NoteSyncValue]?
    ) throws {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        var changed = false
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                guard let entity = try fetchEntry(id: id) else {
                    throw PipelineHistoryStoreError.historyEntryNotFound
                }
                guard let extras = transform(Self.extraFields(of: entity)) else { return }
                entity.syncExtraFieldsJSON = extras.isEmpty ? nil : try NoteSyncPayload.encodeFields(extras)
                let clock = (Self.decodeClock(entity.fieldClockJSON)
                    ?? NoteFieldClock.uniform(entity.timestamp ?? .distantPast))
                    .setting(group, to: now())
                entity.fieldClockJSON = Self.encodeClock(clock)
                try saveContext()
                changed = true
            } catch {
                container.viewContext.rollback()
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        if changed { onChange?([.saved(id)]) }
    }

    /// Deletes a note that was deleted in iCloud. `onChange` is not called.
    /// Returns nil when the note is already gone.
    func removeSynced(id: UUID) throws -> DeletedPipelineHistoryAssets? {
        guard availability == .ready, isStoreLoaded else {
            throw PipelineHistoryStoreError.storeUnavailable
        }
        var deletedAssets: DeletedPipelineHistoryAssets?
        var thrownError: Error?
        container.viewContext.performAndWait {
            do {
                guard let entity = try fetchEntry(id: id) else { return }
                deletedAssets = Self.deletedAssets(from: entity)
                container.viewContext.delete(entity)
                try saveContext()
            } catch {
                thrownError = error
            }
        }
        if let thrownError { throw thrownError }
        if deletedAssets != nil { synchronizeAssetReferenceSnapshot() }
        return deletedAssets
    }

    /// Call inside `performAndWait`.
    private func fetchEntry(id: UUID) throws -> PipelineHistoryEntry? {
        let request = pipelineHistoryRequest()
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        return try container.viewContext.fetch(request).first
    }

    private static func deletionChange(for entity: PipelineHistoryEntry) -> PipelineHistoryChange? {
        .deleted(entity.id, wasSynced: entity.syncSystemFields != nil, audio: audioState(of: entity))
    }

    private static let knownSyncKeys = Set(NoteSyncField.allCases.map(\.rawValue))

    /// Marks the audio group as changed now, so the change wins merges.
    private static func stampAudioGroup(of entity: PipelineHistoryEntry, at date: Date) {
        let clock = (decodeClock(entity.fieldClockJSON) ?? NoteFieldClock.uniform(entity.timestamp ?? .distantPast))
            .setting(.audio, to: date)
        entity.fieldClockJSON = encodeClock(clock)
    }

    /// What iCloud may hold of the note's audio, or nil without audio.
    private static func audioState(of entity: PipelineHistoryEntry) -> NoteAudioSyncState? {
        guard entity.audioFileName != nil else { return nil }
        return NoteAudioSyncState(
            manifest: entity.audioSyncManifestJSON.flatMap(NoteAudioManifest.decode),
            uploadKey: entity.audioSyncUploadKey
        )
    }

    private func syncRecord(from entity: PipelineHistoryEntry) -> NoteSyncRecord {
        var record = NoteSyncRecord(item: Self.makeHistoryItem(from: entity))
        if let manifest = entity.audioSyncManifestJSON {
            record.fields[NoteSyncField.audioManifest.rawValue] = .data(manifest)
        }
        if let data = speakers?.read(entity.id) {
            record.fields[NoteSyncField.speakers.rawValue] = .data(data)
        }
        for (key, value) in Self.extraFields(of: entity) {
            if key == NoteSyncRecord.schemaVersionKey {
                if case .int(let kept) = value, case .int(let current)? = record.fields[key], kept > current {
                    record.fields[key] = value
                }
            } else if record.fields[key] == nil {
                record.fields[key] = value
            }
        }
        return record
    }

    /// Synced fields kept beside the note rather than in its columns.
    private static func extraFields(of entity: PipelineHistoryEntry) -> [String: NoteSyncValue] {
        entity.syncExtraFieldsJSON.flatMap { try? NoteSyncPayload.decodeFields($0) } ?? [:]
    }

    /// Store-level fields with no column of their own (the audio manifest
    /// has one), kept with the extra keys.
    private static let extraKnownSyncKeys = Set(
        NoteSyncField.allCases.filter { $0.isStoreLevel && $0 != .audioManifest }.map(\.rawValue)
    )

    /// Keys this build doesn't know, a newer schema version, and the known
    /// fields kept beside the note (`extraKnownSyncKeys`).
    private static func encodeExtraFields(_ fields: [String: NoteSyncValue]) -> Data? {
        let extras = fields.filter { key, value in
            if key == NoteSyncRecord.schemaVersionKey {
                if case .int(let version) = value { return version > NoteSyncRecord.schemaVersion }
                return true
            }
            return !knownSyncKeys.contains(key) || extraKnownSyncKeys.contains(key)
        }
        return extras.isEmpty ? nil : try? NoteSyncPayload.encodeFields(extras)
    }


    /// Applies `item` and advances the clock of the field groups it
    /// changed. `deletedAt` is left alone: only `setDeletedAt` and a
    /// snapshot import write it.
    /// What a write tells sync: whether a synced field group changed
    /// (always for a new row), and the previous audio when the file changed.
    private struct StampingResult {
        var changed: Bool
        var replacedAudio: NoteAudioSyncState?

        func changes(for id: UUID) -> [PipelineHistoryChange] {
            var changes: [PipelineHistoryChange] = []
            if let replacedAudio { changes.append(.audioReplaced(id, previous: replacedAudio)) }
            if changed { changes.append(.saved(id)) }
            return changes
        }
    }

    @discardableResult
    private func applyStamping(
        _ item: PipelineHistoryItem,
        to entity: PipelineHistoryEntry,
        isNew: Bool
    ) -> StampingResult {
        let previous = isNew ? nil : Self.makeHistoryItem(from: entity)
        let existing = isNew ? nil : Self.decodeClock(entity.fieldClockJSON)
        let clock = NoteFieldClock.stamped(
            previous: previous,
            current: item,
            existing: existing,
            now: now()
        )
        // A new audio file isn't in iCloud yet, whatever the old one was.
        var replacedAudio: NoteAudioSyncState?
        if let previous, previous.audioFileName != item.audioFileName {
            // Reported even with nothing marked: this Mac may have parts of
            // the earlier file waiting or partly sent.
            replacedAudio = Self.audioState(of: entity)
            entity.audioSyncManifestJSON = nil
            entity.audioSyncUploadKey = nil
        }
        Self.apply(item, to: entity)
        entity.fieldClockJSON = Self.encodeClock(clock)
        guard let previous, existing != nil else { return StampingResult(changed: true, replacedAudio: replacedAudio) }
        let changed = !NoteFieldClock.changedGroups(from: previous, to: item).isEmpty
        return StampingResult(changed: changed, replacedAudio: replacedAudio)
    }

    private static func decodeClock(_ data: Data?) -> NoteFieldClock? {
        data.flatMap { try? JSONDecoder().decode(NoteFieldClock.self, from: $0) }
    }

    private static func encodeClock(_ clock: NoteFieldClock) -> Data? {
        try? JSONEncoder().encode(clock)
    }

    private static func apply(
        _ item: PipelineHistoryItem,
        to entity: PipelineHistoryEntry
    ) {
        entity.id = item.id
        entity.intent = item.intent.rawValue
        entity.selectedText = item.selectedText
        entity.capturedSelection = item.capturedSelection
        entity.timestamp = item.timestamp
        entity.recordingStartedAt = item.recordingStartedAt
        entity.recordingEndedAt = item.recordingEndedAt
        entity.calendarMatchJSON = encodeCalendarMatch(item.calendarMatch)
        entity.rawTranscript = item.rawTranscript
        entity.postProcessedTranscript = item.postProcessedTranscript
        entity.postProcessingPrompt = item.postProcessingPrompt
        entity.systemPrompt = item.systemPrompt
        entity.contextSummary = item.contextSummary
        entity.contextSystemPrompt = item.contextSystemPrompt
        entity.contextPrompt = item.contextPrompt
        entity.contextScreenshotDataURL = item.contextScreenshotDataURL
        entity.contextScreenshotStatus = item.contextScreenshotStatus
        entity.postProcessingStatus = item.postProcessingStatus
        entity.aiProcessingOutcome = item.aiProcessingOutcome
        entity.debugStatus = item.debugStatus
        entity.customVocabulary = item.customVocabulary
        entity.customSystemPrompt = item.customSystemPrompt
        entity.audioFileName = item.audioFileName
        entity.usedLocalTranscription = item.usedLocalTranscription
        entity.usedContextCapture = item.usedContextCapture
        entity.usedPostProcessing = item.usedPostProcessing
        entity.transcriptionLanguageCode = item.transcriptionLanguageCode
        entity.spokenLanguageCode = item.spokenLanguageCode
        entity.spokenLanguageResolution = item.spokenLanguageResolution?.rawValue
        entity.meetingSummaryAttemptJSON = encodeMeetingSummaryAttempt(
            item.meetingSummaryAttempt
        )
        entity.localTranscriptionModelID = item.localTranscriptionModelID
        entity.transcriptFileName = item.transcriptFileName
        entity.contextAppName = item.contextAppName
        entity.contextBundleIdentifier = item.contextBundleIdentifier
        entity.contextWindowTitle = item.contextWindowTitle
        entity.customTitle = item.customTitle
        entity.meetingSummaryJSON = item.meetingSummaryJSON
    }

    private func saveContext() throws {
        guard container.viewContext.hasChanges else { return }
        do {
            try contextSaver(container.viewContext)
        } catch {
            container.viewContext.rollback()
            throw error
        }
    }

    private func synchronizeAssetReferenceSnapshot() {
        guard canSynchronizeAssetReferenceSnapshot,
              referenceTrust.permitsStartupReferenceCleanup,
              let fileNames = loadAssetReferenceFileNames() else {
            return
        }
        do {
            try saveAssetReferenceSnapshot(
                audioFileNames: fileNames.audio,
                transcriptFileNames: fileNames.transcripts
            )
        } catch {
            canSynchronizeAssetReferenceSnapshot = false
            referenceTrust = .unavailable
        }
    }

    private func loadAssetReferenceFileNames() -> (
        audio: Set<String>,
        transcripts: Set<String>
    )? {
        guard availability == .ready, isStoreLoaded else { return nil }
        var audioFileNames = Set<String>()
        var transcriptFileNames = Set<String>()
        var fetchError: Error?
        container.viewContext.performAndWait {
            do {
                let request = NSFetchRequest<NSDictionary>(entityName: "PipelineHistoryEntry")
                request.resultType = .dictionaryResultType
                request.propertiesToFetch = ["audioFileName", "transcriptFileName"]
                let rows = try container.viewContext.fetch(request)
                audioFileNames = Set(rows.compactMap { $0["audioFileName"] as? String })
                transcriptFileNames = Set(rows.compactMap { $0["transcriptFileName"] as? String })
            } catch {
                fetchError = error
            }
        }
        if let fetchError {
            markHistoryUnavailable(fetchError)
            return nil
        }
        return (audioFileNames, transcriptFileNames)
    }

    private func pipelineHistoryRequest() -> NSFetchRequest<PipelineHistoryEntry> {
        NSFetchRequest<PipelineHistoryEntry>(entityName: "PipelineHistoryEntry")
    }

    private static func deletedAssets(from entity: PipelineHistoryEntry) -> DeletedPipelineHistoryAssets {
        DeletedPipelineHistoryAssets(
            historyID: entity.id,
            audioFileName: entity.audioFileName,
            transcriptFileName: entity.transcriptFileName
        )
    }

    private func configurePersistentStore(at storeURL: URL?) {
        if let storeURL {
            let description = NSPersistentStoreDescription(url: storeURL)
            description.shouldMigrateStoreAutomatically = true
            description.shouldInferMappingModelAutomatically = true
            container.persistentStoreDescriptions = [description]
        } else {
            container.persistentStoreDescriptions = [NSPersistentStoreDescription()]
        }
    }

    private func configureInMemoryStore() {
        removeLoadedPersistentStores()
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]
    }

    private func removeLoadedPersistentStores() {
        let coordinator = container.persistentStoreCoordinator
        for store in coordinator.persistentStores {
            try? coordinator.remove(store)
        }
    }

    private enum RecoveryBackupInspection {
        case absent
        case present
        case unavailable
    }

    private static func makeReferenceTrust(
        isStoreLoaded: Bool,
        usesInMemoryStore: Bool,
        storeURL: URL?
    ) -> PipelineHistoryReferenceTrust {
        guard isStoreLoaded, !usesInMemoryStore else {
            return .unavailable
        }
        switch inspectRecoveryBackups(near: storeURL) {
        case .present:
            return .recovered
        case .unavailable:
            return .unavailable
        case .absent:
            return .complete
        }
    }

    private static func hasPersistentStoreFiles(at storeURL: URL?) -> Bool {
        guard let storeURL else { return false }
        return FileManager.default.fileExists(atPath: storeURL.path)
    }

    private static func assetReferenceSnapshotURL(for storeURL: URL?) -> URL? {
        guard let storeURL else { return nil }
        let storeName = storeURL.deletingPathExtension().lastPathComponent
        return storeURL.deletingLastPathComponent().appendingPathComponent(
            "\(storeName)-asset-references.json"
        )
    }

    private static func inspectRecoveryBackups(
        near storeURL: URL?
    ) -> RecoveryBackupInspection {
        guard let storeURL else { return .absent }
        let archiveInspection = inspectPublishedHistoryArchives(near: storeURL)
        switch archiveInspection {
        case .present, .unavailable:
            return archiveInspection
        case .absent:
            return inspectLegacyRecoveryEvidence(near: storeURL)
        }
    }

    private static func inspectPublishedHistoryArchives(
        near storeURL: URL
    ) -> RecoveryBackupInspection {
        let recoveryRootURL = storeURL.deletingLastPathComponent()
            .appendingPathComponent("Recovery", isDirectory: true)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: recoveryRootURL.path) else {
            return .absent
        }
        let transactionsURL = recoveryRootURL.appendingPathComponent(
            ".transactions",
            isDirectory: true
        )
        if fileManager.fileExists(atPath: transactionsURL.path) {
            do {
                guard try transactionsURL.resourceValues(forKeys: [.isDirectoryKey])
                    .isDirectory == true,
                      try fileManager.contentsOfDirectory(atPath: transactionsURL.path).isEmpty else {
                    return .unavailable
                }
            } catch {
                return .unavailable
            }
        }
        do {
            let entries = try fileManager.contentsOfDirectory(
                at: recoveryRootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            var hasPublishedArchive = false
            for entry in entries {
                let isDirectory = try entry.resourceValues(forKeys: [.isDirectoryKey])
                    .isDirectory == true
                if entry.lastPathComponent == ".transactions" {
                    guard isDirectory else { return .unavailable }
                    if try !fileManager.contentsOfDirectory(atPath: entry.path).isEmpty {
                        return .unavailable
                    }
                    continue
                }
                guard entry.lastPathComponent.hasPrefix("history-") else { continue }
                guard isDirectory else { return .unavailable }
                let manifestURL = entry.appendingPathComponent("manifest.json")
                let payloadURL = entry.appendingPathComponent("payload", isDirectory: true)
                guard fileManager.fileExists(atPath: manifestURL.path),
                      fileManager.fileExists(atPath: payloadURL.path) else {
                    return .unavailable
                }
                let manifest = try JSONDecoder().decode(
                    HistoryArchiveSnapshot.self,
                    from: Data(contentsOf: manifestURL)
                )
                guard manifest.schemaVersion == HistoryArchiveSnapshot.currentSchemaVersion,
                      entry.lastPathComponent.hasSuffix(
                        "-\(manifest.id.uuidString.lowercased())"
                      ) else {
                    return .unavailable
                }
                hasPublishedArchive = true
            }
            return hasPublishedArchive ? .present : .absent
        } catch {
            return .unavailable
        }
    }

    private static func inspectLegacyRecoveryEvidence(
        near storeURL: URL
    ) -> RecoveryBackupInspection {
        let recoveryRootURL = storeURL.deletingLastPathComponent()
            .appendingPathComponent("History Recovery", isDirectory: true)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: recoveryRootURL.path) else {
            return .absent
        }
        do {
            let entries = try fileManager.contentsOfDirectory(
                at: recoveryRootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            for entry in entries {
                guard try entry.resourceValues(forKeys: [.isDirectoryKey])
                    .isDirectory == true else {
                    continue
                }
                return .present
            }
            return .absent
        } catch {
            return .unavailable
        }
    }

    private static func defaultStoreURL() -> URL? {
        let baseURL = AppName.applicationSupportDirectory
        try? FileManager.default.createDirectory(
            at: baseURL,
            withIntermediateDirectories: true
        )
        return baseURL.appendingPathComponent("PipelineHistory.sqlite")
    }

    // Safe: loadPersistentStores calls back on a private queue, not the calling thread.
    static func loadPersistentStoresSynchronously(container: NSPersistentContainer) -> Error? {
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var capturedError: Error?
        var remainingCompletions = max(1, container.persistentStoreDescriptions.count)

        container.loadPersistentStores { _, error in
            lock.lock()
            if capturedError == nil, let error {
                capturedError = error
            }
            remainingCompletions -= 1
            let shouldSignal = remainingCompletions <= 0
            lock.unlock()

            if shouldSignal {
                semaphore.signal()
            }
        }

        semaphore.wait()
        return capturedError
    }

    private static func encodeCalendarMatch(_ match: CalendarEventMatch?) -> String? {
        guard let match, let data = try? JSONEncoder().encode(match) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func decodeCalendarMatch(_ json: String?) -> CalendarEventMatch? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(CalendarEventMatch.self, from: data)
    }

    private static func encodeMeetingSummaryAttempt(
        _ attempt: MeetingSummaryAttempt?
    ) -> Data? {
        attempt.flatMap { try? JSONEncoder().encode($0) }
    }

    private static func makeHistoryItem(from entity: PipelineHistoryEntry) -> PipelineHistoryItem {
        PipelineHistoryItem(
            intent: PipelineHistoryItemIntent(rawValue: entity.intent ?? "") ?? .dictation,
            selectedText: entity.selectedText,
            capturedSelection: entity.capturedSelection,
            id: entity.id,
            timestamp: entity.timestamp ?? Date(),
            recordingStartedAt: entity.recordingStartedAt,
            recordingEndedAt: entity.recordingEndedAt,
            calendarMatch: decodeCalendarMatch(entity.calendarMatchJSON),
            rawTranscript: entity.rawTranscript ?? "",
            postProcessedTranscript: entity.postProcessedTranscript ?? "",
            postProcessingPrompt: entity.postProcessingPrompt,
            systemPrompt: entity.systemPrompt,
            contextSummary: entity.contextSummary ?? "",
            contextSystemPrompt: entity.contextSystemPrompt,
            contextPrompt: entity.contextPrompt,
            contextScreenshotDataURL: entity.contextScreenshotDataURL,
            contextScreenshotStatus: entity.contextScreenshotStatus ?? "available (image)",
            postProcessingStatus: entity.postProcessingStatus ?? "",
            aiProcessingOutcome: entity.aiProcessingOutcome ?? "succeeded",
            debugStatus: entity.debugStatus ?? "",
            customVocabulary: entity.customVocabulary ?? "",
            customSystemPrompt: entity.customSystemPrompt ?? "",
            audioFileName: entity.audioFileName,
            usedLocalTranscription: entity.usedLocalTranscription,
            usedContextCapture: entity.usedContextCapture,
            usedPostProcessing: entity.usedPostProcessing,
            transcriptionLanguageCode: entity.transcriptionLanguageCode ?? "auto",
            spokenLanguageCode: entity.spokenLanguageCode,
            spokenLanguageResolution: entity.spokenLanguageResolution.flatMap(
                SpokenLanguageResolutionSource.init(rawValue:)
            ),
            meetingSummaryAttempt: entity.meetingSummaryAttemptJSON.flatMap {
                try? JSONDecoder().decode(MeetingSummaryAttempt.self, from: $0)
            },
            localTranscriptionModelID: entity.localTranscriptionModelID ?? TranscriptionModel.default.id,
            transcriptFileName: entity.transcriptFileName,
            contextAppName: entity.contextAppName,
            contextBundleIdentifier: entity.contextBundleIdentifier,
            contextWindowTitle: entity.contextWindowTitle,
            customTitle: entity.customTitle,
            meetingSummaryJSON: entity.meetingSummaryJSON,
            deletedAt: entity.deletedAt,
            fieldClock: decodeClock(entity.fieldClockJSON)
                ?? NoteFieldClock.uniform(entity.timestamp ?? .distantPast)
        )
    }

    private static func makeModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()

        let entity = NSEntityDescription()
        entity.name = "PipelineHistoryEntry"
        entity.managedObjectClassName = NSStringFromClass(PipelineHistoryEntry.self)

        entity.properties = [
            makeAttribute(name: "intent", type: .stringAttributeType, isOptional: true, defaultValue: "dictation"),
            makeAttribute(name: "selectedText", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "capturedSelection", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "id", type: .UUIDAttributeType, isOptional: false),
            makeAttribute(name: "timestamp", type: .dateAttributeType, isOptional: false),
            makeAttribute(name: "recordingStartedAt", type: .dateAttributeType, isOptional: true),
            makeAttribute(name: "recordingEndedAt", type: .dateAttributeType, isOptional: true),
            makeAttribute(name: "calendarMatchJSON", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "rawTranscript", type: .stringAttributeType, isOptional: false),
            makeAttribute(name: "postProcessedTranscript", type: .stringAttributeType, isOptional: false),
            makeAttribute(name: "postProcessingPrompt", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "systemPrompt", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "contextSummary", type: .stringAttributeType, isOptional: false),
            makeAttribute(name: "contextSystemPrompt", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "contextPrompt", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "contextScreenshotDataURL", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "contextScreenshotStatus", type: .stringAttributeType, isOptional: false),
            makeAttribute(name: "postProcessingStatus", type: .stringAttributeType, isOptional: false),
            makeAttribute(name: "aiProcessingOutcome", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "debugStatus", type: .stringAttributeType, isOptional: false),
            makeAttribute(name: "customVocabulary", type: .stringAttributeType, isOptional: false),
            makeAttribute(name: "customSystemPrompt", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "audioFileName", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "usedLocalTranscription", type: .booleanAttributeType, isOptional: false),
            makeAttribute(name: "usedContextCapture", type: .booleanAttributeType, isOptional: false),
            makeAttribute(name: "usedPostProcessing", type: .booleanAttributeType, isOptional: false),
            makeAttribute(name: "transcriptionLanguageCode", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "spokenLanguageCode", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "spokenLanguageResolution", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "meetingSummaryAttemptJSON", type: .binaryDataAttributeType, isOptional: true),
            makeAttribute(name: "localTranscriptionModelID", type: .stringAttributeType, isOptional: false, defaultValue: "mlx-community/whisper-large-v3-turbo"),
            makeAttribute(name: "transcriptFileName", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "contextAppName", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "contextBundleIdentifier", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "contextWindowTitle", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "customTitle", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "meetingSummaryJSON", type: .binaryDataAttributeType, isOptional: true),
            makeAttribute(name: "deletedAt", type: .dateAttributeType, isOptional: true),
            makeAttribute(name: "fieldClockJSON", type: .binaryDataAttributeType, isOptional: true),
            makeAttribute(name: "syncExtraFieldsJSON", type: .binaryDataAttributeType, isOptional: true),
            makeAttribute(name: "syncSystemFields", type: .binaryDataAttributeType, isOptional: true),
            makeAttribute(name: "audioSyncManifestJSON", type: .binaryDataAttributeType, isOptional: true),
            makeAttribute(name: "audioSyncUploadKey", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "audioLastUsedAt", type: .dateAttributeType, isOptional: true)
        ]

        model.entities = [entity]
        return model
    }

    private static func makeAttribute(
        name: String,
        type: NSAttributeType,
        isOptional: Bool,
        defaultValue: Any? = nil
    ) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = isOptional
        attribute.defaultValue = defaultValue
        return attribute
    }

    func clearFieldClockForTesting(id: UUID) {
        container.viewContext.performAndWait {
            let request = pipelineHistoryRequest()
            request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
            if let entity = try? container.viewContext.fetch(request).first {
                entity.fieldClockJSON = nil
                try? container.viewContext.save()
            }
        }
    }

    /// Writes a store with the model as it was before `deletedAt`,
    /// `fieldClockJSON`, and the sync attributes, holding one synthetic row.
    static func writeLegacyStoreForTesting(at url: URL, id: UUID, timestamp: Date) throws {
        let model = makeModel()
        let entity = model.entities[0]
        // A plain NSManagedObject, so this second model never claims the
        // PipelineHistoryEntry class that the shared model owns.
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        entity.properties = entity.properties.filter {
            !["deletedAt", "fieldClockJSON", "syncExtraFieldsJSON", "syncSystemFields", "audioSyncManifestJSON", "audioSyncUploadKey", "audioLastUsedAt"].contains($0.name)
        }
        let container = NSPersistentContainer(name: "PipelineHistory", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: url)
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        let row = NSEntityDescription.insertNewObject(
            forEntityName: "PipelineHistoryEntry",
            into: container.viewContext
        )
        row.setValue(id, forKey: "id")
        row.setValue(timestamp, forKey: "timestamp")
        row.setValue("synthetic raw", forKey: "rawTranscript")
        row.setValue("", forKey: "postProcessedTranscript")
        row.setValue("", forKey: "contextSummary")
        row.setValue("No screenshot", forKey: "contextScreenshotStatus")
        row.setValue("succeeded", forKey: "postProcessingStatus")
        row.setValue("", forKey: "debugStatus")
        row.setValue("", forKey: "customVocabulary")
        for flag in ["usedLocalTranscription", "usedContextCapture", "usedPostProcessing"] {
            row.setValue(false, forKey: flag)
        }
        try container.viewContext.save()
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
    }
}

@objc(PipelineHistoryEntry)
final class PipelineHistoryEntry: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var intent: String?
    @NSManaged var selectedText: String?
    @NSManaged var capturedSelection: String?
    @NSManaged var timestamp: Date?
    @NSManaged var recordingStartedAt: Date?
    @NSManaged var recordingEndedAt: Date?
    @NSManaged var calendarMatchJSON: String?
    @NSManaged var rawTranscript: String?
    @NSManaged var postProcessedTranscript: String?
    @NSManaged var postProcessingPrompt: String?
    @NSManaged var systemPrompt: String?
    @NSManaged var contextSummary: String?
    @NSManaged var contextSystemPrompt: String?
    @NSManaged var contextPrompt: String?
    @NSManaged var contextScreenshotDataURL: String?
    @NSManaged var contextScreenshotStatus: String?
    @NSManaged var postProcessingStatus: String?
    @NSManaged var aiProcessingOutcome: String?
    @NSManaged var debugStatus: String?
    @NSManaged var customVocabulary: String?
    @NSManaged var customSystemPrompt: String?
    @NSManaged var audioFileName: String?
    @NSManaged var usedLocalTranscription: Bool
    @NSManaged var usedContextCapture: Bool
    @NSManaged var usedPostProcessing: Bool
    @NSManaged var transcriptionLanguageCode: String?
    @NSManaged var spokenLanguageCode: String?
    @NSManaged var spokenLanguageResolution: String?
    @NSManaged var meetingSummaryAttemptJSON: Data?
    @NSManaged var localTranscriptionModelID: String?
    @NSManaged var transcriptFileName: String?
    @NSManaged var contextAppName: String?
    @NSManaged var contextBundleIdentifier: String?
    @NSManaged var contextWindowTitle: String?
    @NSManaged var customTitle: String?
    @NSManaged var meetingSummaryJSON: Data?
    @NSManaged var deletedAt: Date?
    @NSManaged var fieldClockJSON: Data?
    @NSManaged var syncExtraFieldsJSON: Data?
    @NSManaged var syncSystemFields: Data?
    @NSManaged var audioSyncManifestJSON: Data?
    @NSManaged var audioSyncUploadKey: String?
    @NSManaged var audioLastUsedAt: Date?
}

/// The synced notice state kept beside each note (#730, #742, #745).
struct NoteNoticeState: Equatable {
    /// Notices dismissed for good.
    var dismissed: [UUID: Set<String>] = [:]
    /// Live "same transcript" markers.
    var unchanged: [UUID: NoteUnchangedRetranscription] = [:]
    /// Notices dismissed while a condition holds.
    var conditionalDismissals: [UUID: NoteNoticeDismissals] = [:]
    /// Live "same summary" markers.
    var unchangedSummaries: [UUID: NoteUnchangedSummaryRegeneration] = [:]
}
