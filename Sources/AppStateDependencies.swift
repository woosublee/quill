import AppKit
import Foundation
import QuillNoteSyncCore

struct AppStateStorageLayout: Sendable {
    let rootDirectory: URL

    var audioDirectory: URL {
        rootDirectory.appendingPathComponent("audio", isDirectory: true)
    }

    var transcriptDirectory: URL {
        rootDirectory.appendingPathComponent("transcripts", isDirectory: true)
    }

    var historyStoreURL: URL {
        rootDirectory.appendingPathComponent("PipelineHistory.sqlite")
    }

    /// iCloud sync's engine state and the payload files waiting to upload.
    var noteSyncDirectory: URL {
        rootDirectory.appendingPathComponent("Sync", isDirectory: true)
    }

    /// Speaker labels and the models that make them (#190).
    var speakerLabelsDirectory: URL {
        rootDirectory.appendingPathComponent("SpeakerLabels", isDirectory: true)
    }

    var cloudTranscriptionJobsDirectory: URL {
        rootDirectory.appendingPathComponent(
            "cloud-transcription/jobs",
            isDirectory: true
        )
    }

    /// Where chunk files go, which the job store empties when AppState
    /// starts. The app's own layout uses the folder its transcriptions write
    /// to (`CloudTranscriptionTemporaryFolder`); any other layout (a test's,
    /// a design scene's) keeps one below its root, so an AppState starting
    /// up never empties a folder another one is writing to (#586).
    var cloudTranscriptionTemporaryDirectory: URL {
        guard rootDirectory.standardizedFileURL != AppName.applicationSupportDirectory.standardizedFileURL else {
            return CloudTranscriptionTemporaryFolder.url()
        }
        return rootDirectory.appendingPathComponent("cloud-transcription/temporary", isDirectory: true)
    }

    static var live: AppStateStorageLayout {
        AppStateStorageLayout(rootDirectory: AppName.applicationSupportDirectory)
    }
}

struct AppStateLocalAIDependencies {
    typealias InstallStarter = (
        LocalAIModel,
        @escaping (LocalAIDownloadProgress) -> Void,
        @escaping (Result<Void, LocalAIInstallerError>) -> Void
    ) -> LocalAIInstallTask

    var makeServerManager: () -> LocalAIServerManager
    var idleShutdownSleep: @Sendable (UInt64) async throws -> Void
    var installStatus: @Sendable (LocalAIModel) -> LocalAIInstallStatus
    var startInstall: InstallStarter
    var progressSchedule:
        LatestValueProgressCoalescer<LocalAIDownloadProgress>.Schedule
    var deleteModel: @Sendable (LocalAIModel) throws -> Void
    var deletePartialModel: @Sendable (LocalAIModel) throws -> Void
    var processingAvailability: () -> LocalAIProcessingAvailability

    static var live: AppStateLocalAIDependencies {
        let store = LocalAIModelStore()
        // One server for the app; an update swaps a model's files while the
        // server holds that model's requests (#913).
        let serverManager = LocalAIServerManager(store: store)
        return AppStateLocalAIDependencies(
            makeServerManager: { serverManager },
            idleShutdownSleep: { try await Task.sleep(nanoseconds: $0) },
            installStatus: { store.installStatus(for: $0) },
            startInstall: { model, progress, completion in
                LocalAIInstaller(
                    store: store,
                    exclusiveCommit: { model, commit in
                        try serverManager.blockingReplaceFiles(of: model, commit)
                    }
                ).install(
                    model: model,
                    progress: progress,
                    completion: completion
                )
            },
            progressSchedule:
                LatestValueProgressCoalescer<LocalAIDownloadProgress>
                    .mainQueueSchedule,
            deleteModel: { try store.deleteModel($0) },
            deletePartialModel: { try store.deletePartialModel($0) },
            processingAvailability: { .live() }
        )
    }
}

struct AppStateNativeWhisperDependencies {
    typealias InstallStarter = (
        NativeWhisperModel,
        @escaping (NativeWhisperDownloadProgress) -> Void,
        @escaping (Result<Void, NativeWhisperInstallerError>) -> Void
    ) -> NativeWhisperInstallTask

    var installStatus:
        @Sendable (NativeWhisperModel) -> NativeWhisperInstallStatus
    var startInstall: InstallStarter
    var progressSchedule:
        LatestValueProgressCoalescer<NativeWhisperDownloadProgress>.Schedule
    var deleteModel: @Sendable (NativeWhisperModel) throws -> Void
    var makeExecutionSnapshot:
        @Sendable () -> NativeWhisperExecutionSnapshot

    static var live: AppStateNativeWhisperDependencies {
        let store = NativeWhisperModelStore()
        return AppStateNativeWhisperDependencies(
            installStatus: { store.installStatus(for: $0) },
            startInstall: { model, progress, completion in
                NativeWhisperInstaller(store: store).install(
                    model: model,
                    progress: progress,
                    completion: completion
                )
            },
            progressSchedule:
                LatestValueProgressCoalescer<NativeWhisperDownloadProgress>
                    .mainQueueSchedule,
            deleteModel: { try store.deleteModel($0) },
            makeExecutionSnapshot: {
                .live(store: store)
            }
        )
    }
}

struct AppStateDependencies {
    var storageLayout: AppStateStorageLayout
    var credentialStorageLayout: CredentialStorageLayout
    var localAI: AppStateLocalAIDependencies
    var nativeWhisper: AppStateNativeWhisperDependencies
    var makePipelineHistoryStore:
        @Sendable (URL) -> PipelineHistoryStore
    var makeMeetingSummaryGenerator:
        @MainActor (MeetingSummaryGeneratorConfiguration)
            -> any MeetingSummaryGenerating
    var makeRetryCloudTranscriptionDependencies:
        @Sendable () -> CloudTranscriptionDependencies
    var makeNoteSyncController:
        @MainActor (AppStateStorageLayout) -> NoteSyncController
    /// Where dictation and retry results are copied for pasting.
    var pasteboard: NSPasteboard
    /// Whether Paste and Return are sent as key presses to the front app.
    var postsKeyEvents: Bool

    /// Test builds copy to a pasteboard of their own and send no key
    /// presses, so running the tests never replaces what the user copied
    /// or pastes into the app in front. The pasteboard is per process, so
    /// runs in other worktrees don't share it; the runner releases it.
    #if QUILL_GROUPED_TEST_RUNNER
    static let testPasteboardNamePrefix = "com.woosublee.quill.tests."
    static let livePasteboard = NSPasteboard(
        name: NSPasteboard.Name(testPasteboardNamePrefix + String(ProcessInfo.processInfo.processIdentifier))
    )
    static let livePostsKeyEvents = false
    #else
    static let livePasteboard = NSPasteboard.general
    static let livePostsKeyEvents = true
    #endif

    static var live: AppStateDependencies {
        // Before any model store looks at its folder.
        DevelopmentModelSharing.applyAtLaunch()
        return AppStateDependencies(
            storageLayout: .live,
            credentialStorageLayout: .live,
            localAI: .live,
            nativeWhisper: .live,
            makePipelineHistoryStore: { PipelineHistoryStore(storeURL: $0) },
            makeMeetingSummaryGenerator: { configuration in
                MeetingSummaryService(
                    backendExecutor: configuration.backendExecutor,
                    fallbackExecutor: configuration.fallbackExecutor
                )
            },
            makeRetryCloudTranscriptionDependencies: { .live },
            makeNoteSyncController: { layout in
                let stateURL = layout.noteSyncDirectory.appendingPathComponent("engine-state")
                let outbox = layout.noteSyncDirectory.appendingPathComponent("outbox", isDirectory: true)
                let failedChangesURL = layout.noteSyncDirectory.appendingPathComponent("failed-changes.json")
                // Google Drive's engine keeps its own state; which engine
                // runs follows the place chosen when sync was turned on.
                let driveStateURL = layout.noteSyncDirectory.appendingPathComponent("drive-engine-state.json")
                func usesDrive() -> Bool { NoteSyncDestinationPreference.current() == .googleDrive }
                return NoteSyncController(createZone: {
                    if usesDrive() { return try NoteSyncDriveSetup.checkSignedIn() }
                    guard #available(macOS 14.0, *) else { return }
                    try await NoteSyncCloudKitEngine.createZone()
                }, deleteLeftoverAudio: {
                    if usesDrive() { return await NoteSyncDriveSetup.deleteLeftoverAudio() }
                    guard #available(macOS 14.0, *) else { return .inUse }
                    return await NoteSyncCloudKitEngine.deleteLeftoverAudio()
                }, deleteAllWithoutEngine: {
                    if usesDrive() { return try await NoteSyncDriveSetup.deleteAllWithoutEngine(stateURL: driveStateURL) }
                    guard #available(macOS 14.0, *) else { throw NoteSyncEngineError.notRunning }
                    return try await NoteSyncCloudKitEngine.deleteAllWithoutEngine()
                }, removeEngineFiles: {
                    try? FileManager.default.removeItem(at: stateURL)
                    try? FileManager.default.removeItem(at: driveStateURL)
                    NoteSyncCloudRecord.removeAllOutboxFiles(in: outbox)
                    NoteAudioDownloader.removeDownloadFiles(
                        in: layout.noteSyncDirectory.appendingPathComponent("downloads", isDirectory: true)
                    )
                }, loadFailedChanges: {
                    guard let data = try? Data(contentsOf: failedChangesURL) else { return nil }
                    guard let changes = try? JSONDecoder().decode(NoteSyncFailedChanges.self, from: data) else {
                        print("[NoteSync] Couldn't read the failed changes kept from the last run")
                        try? FileManager.default.removeItem(at: failedChangesURL)
                        return nil
                    }
                    return changes
                }, saveFailedChanges: { changes in
                    do {
                        guard let changes else {
                            if FileManager.default.fileExists(atPath: failedChangesURL.path) {
                                try FileManager.default.removeItem(at: failedChangesURL)
                            }
                            return true
                        }
                        try FileManager.default.createDirectory(at: layout.noteSyncDirectory, withIntermediateDirectories: true)
                        try JSONEncoder().encode(changes).write(to: failedChangesURL, options: .atomic)
                        return true
                    } catch {
                        print("[NoteSync] Couldn't keep the failed changes for the next run")
                        return false
                    }
                }, accountID: {
                    if usesDrive() { return NoteSyncDriveSetup.accountID() }
                    guard #available(macOS 14.0, *) else { return nil }
                    return await NoteSyncCloudKitEngine.accountID()
                }, localAudioURL: { fileName in
                    guard let url = NoteAssetStore(storageLayout: layout).storedAudioURL(fileName: fileName),
                          FileManager.default.fileExists(atPath: url.path) else { return nil }
                    return url
                }, makeEngine: { events in
                    if usesDrive() { return NoteSyncDriveSetup.engine(stateURL: driveStateURL, events: events) }
                    guard #available(macOS 14.0, *) else { return nil }
                    return NoteSyncCloudKitEngine(
                        stateURL: stateURL,
                        outbox: outbox,
                        events: events
                    )
                })
            },
            pasteboard: livePasteboard,
            postsKeyEvents: livePostsKeyEvents
        )
    }
}
