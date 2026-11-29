import Foundation
import QuillAITextCore
import QuillProviderCore
import QuillUserIssueCore

enum TranscriptionRetryOrigin: Equatable, Sendable {
    case manual
    case startupResume
}

enum TranscriptionRetryDeliveryPolicy: Equatable, Sendable {
    case interactive
    case historyOnly
}

struct TranscriptionRetrySourceIdentity: Equatable, Sendable {
    let noteID: UUID
    let noteTimestamp: Date
    let audioFileName: String
}

enum TranscriptionRetryProcessingDisposition: Equatable, Sendable {
    case succeeded
    case fallback
}

struct TranscriptionRetryProcessingResult: Sendable {
    let rawTranscript: String
    let finalTranscript: String
    let prompt: String?
    let postProcessingStatus: String
    let aiProcessingOutcome: AIProcessingOutcome
    let spokenLanguage: SpokenLanguageResolution
    let disposition: TranscriptionRetryProcessingDisposition
    /// The person stopped the cleanup step (#699): the note records no
    /// post-processing.
    var postProcessingStopped = false
}

struct TranscriptionRetryProcessingBehavior {
    var process:
        @MainActor (TranscriptionResult) async
            -> TranscriptionRetryProcessingResult
}

struct TranscriptionRetryHistoryMetadata: Sendable {
    let customVocabulary: String
    let customSystemPrompt: String
    let usedLocalTranscription: Bool
    let usedPostProcessing: Bool
    let transcriptionLanguageCode: String
    let localTranscriptionModelID: String
    let successDebugStatus: String
}

struct TranscriptionRetryFailureContext: Sendable {
    let fallbackCode: QuillUserIssueCode
    let providerHost: String?
    let modelID: String
    let localBackend: String?
}

struct TranscriptionRetryWorkflowRequest {
    let origin: TranscriptionRetryOrigin
    let deliveryPolicy: TranscriptionRetryDeliveryPolicy
    let initialItem: PipelineHistoryItem
    let sourceIdentity: TranscriptionRetrySourceIdentity
    let audioURL: URL
    let execution: TranscriptionExecutionSnapshot
    let cloudDependencies: CloudTranscriptionDependencies
    let processing: TranscriptionRetryProcessingBehavior
    let historyMetadata: TranscriptionRetryHistoryMetadata
    let failureContext: TranscriptionRetryFailureContext
    /// Keeps a successful result as a candidate instead of saving it, so the
    /// person can compare it with the current transcript first (#457).
    var deliversCandidate = false
    /// The model picked for this note only (settings unchanged), saved with
    /// the job so a resume after a relaunch uses it (#784). Nil when the
    /// retry runs the selected model.
    var pickedModelID: String? = nil
}

/// A new transcript waiting for the person to keep it or not.
private struct TranscriptionRetryCandidate {
    let request: TranscriptionRetryWorkflowRequest
    let processing: TranscriptionRetryProcessingResult
    /// A failed sidecar cleanup, reported when the candidate is saved.
    let cleanupFailureDescription: String?
}

struct TranscriptionRetryStartupInput {
    let reconciliation: CloudTranscriptionReconciliation
    let runtime: CloudTranscriptionExecutionSnapshot
    let history: [PipelineHistoryItem]
    let audioDirectory: URL
    let cloudDependenciesFactory:
        @Sendable () -> CloudTranscriptionDependencies
    let makeProcessingBehavior:
        @MainActor (
            PipelineHistoryItem,
            TranscriptionCompletionSnapshot
        ) -> TranscriptionRetryProcessingBehavior
    /// The current Local AI transcription setup, when one is selected. Local AI
    /// jobs resume only when it matches the stored job.
    var localAIExecution: LocalTranscriptionExecutionSnapshot? = nil
    var localAIResumeIdentity: LocalAITranscriptionResumeIdentity? = nil
    /// The cloud setup for a job that saved a model picked for its note
    /// (#784): the current provider with that model and the note's stored
    /// language (what the retry that saved it used), or nil when it can't
    /// run now. Takes the model ID and the note's language code.
    var pickedCloudRuntime:
        @MainActor (String, String) -> CloudTranscriptionExecutionSnapshot? = { _, _ in nil }
    /// The Local AI setup for a job that saved a Local AI model picked for
    /// its note (#784), with the note's stored language, or nil when that
    /// model can't run now.
    var pickedLocalAI:
        @MainActor (String, String) -> TranscriptionRetryStartupLocalAI? = { _, _ in nil }
}

/// A Local AI setup a saved job can resume on at startup.
struct TranscriptionRetryStartupLocalAI {
    let execution: LocalTranscriptionExecutionSnapshot
    let resumeIdentity: LocalAITranscriptionResumeIdentity
}

struct TranscriptionRetryHistoryAccess {
    var durability:
        @MainActor @Sendable () -> PipelineHistoryDurability
    var item:
        @MainActor @Sendable (UUID) throws -> PipelineHistoryItem?
    var persist:
        @MainActor @Sendable (PipelineHistoryItem, Bool) throws -> Void
}

struct TranscriptionRetryAssetAccess: Sendable {
    var saveTranscript:
        @Sendable (String, String) throws -> String
    var deleteTranscript:
        @Sendable (String) throws -> Void
}

struct TranscriptionRetryCloudAccess {
    let jobStore: CloudTranscriptionJobStore
    var cancelExistingExecution:
        @MainActor @Sendable (UUID) -> Void
}

struct TranscriptionRetryWorkflowRuntime {
    let history: TranscriptionRetryHistoryAccess
    let assets: TranscriptionRetryAssetAccess
    let cloud: TranscriptionRetryCloudAccess
}

struct TranscriptionRetryWorkflowState: Equatable, Sendable {
    var retryingNoteIDs: Set<UUID>
    var progressByNoteID: [UUID: CloudTranscriptionDisplayProgress]
    /// Notes whose new transcript waits to be chosen.
    var candidateNoteIDs: Set<UUID> = []
    /// Retrying notes whose saved job resumed at launch, not a retry the
    /// user started (#887).
    var startupResumeNoteIDs: Set<UUID> = []

    static let initial = TranscriptionRetryWorkflowState(
        retryingNoteIDs: [],
        progressByNoteID: [:]
    )
}

struct TranscriptionRetryPersistedEffects: Equatable, Sendable {
    let advancesWarningGeneration: Bool
    let invalidatesMeetingSummary: Bool
}

struct TranscriptionRetryCompletion: Equatable, Sendable {
    let interactiveTranscript: String?
    let transcriptAssetPersisted: Bool
    let cleanupFailureDescription: String?
    /// A retry meant for comparison gave the same transcript, so it was
    /// saved without asking, and without making the summary stale.
    var transcriptUnchanged = false
}

struct TranscriptionRetryFailure: Equatable, Sendable {
    let issue: QuillUserIssueRecord
    let historyPersisted: Bool
}

enum TranscriptionRetryWorkflowOutcome: Equatable, Sendable {
    case succeeded(TranscriptionRetryCompletion)
    case fallback(TranscriptionRetryCompletion)
    case failed(TranscriptionRetryFailure)
    case cancelled
    case stale
    case persistenceFailed(QuillUserIssueRecord)
    /// The new transcript waits to be compared; nothing was saved.
    case candidateReady
}

enum TranscriptionRetryWorkflowEvent {
    case stateChanged(TranscriptionRetryWorkflowState)
    case itemPersisted(
        PipelineHistoryItem,
        TranscriptionRetryPersistedEffects
    )
    case completed(UUID, TranscriptionRetryWorkflowOutcome)
}

struct TranscriptionRetryWorkflowDependencies {
    var transcribe:
        @Sendable (
            TranscriptionExecutionSnapshot,
            URL,
            CloudTranscriptionDependencies,
            CloudTranscriptionExecutionContext?
        ) async throws -> TranscriptionResult
    var makeAttemptToken: @Sendable () -> UUID

    static let live = TranscriptionRetryWorkflowDependencies(
        transcribe: { execution, audioURL, cloudDependencies, cloudContext in
            let service = try execution.makeTranscriptionService(
                cloudDependencies: cloudDependencies,
                cloudExecutionContext: cloudContext
            )
            return try await service.transcribe(fileURL: audioURL)
        },
        makeAttemptToken: { UUID() }
    )
}

private struct TranscriptionRetryActiveAttempt {
    let token: UUID
    let revision: UInt64
    var task: Task<Void, Never>?
    let jobStore: CloudTranscriptionJobStore
    let session: CloudTranscriptionJobSession
}

final class TranscriptionRetryWorkflow: @unchecked Sendable {
    private let dependencies: TranscriptionRetryWorkflowDependencies
    @MainActor private var activeAttempts: [UUID: TranscriptionRetryActiveAttempt] = [:]
    @MainActor private var attemptRevisionByNoteID: [UUID: UInt64] = [:]
    @MainActor private(set) var state = TranscriptionRetryWorkflowState.initial
    @MainActor private var candidates: [UUID: TranscriptionRetryCandidate] = [:]
    nonisolated(unsafe) var onEvent:
        (@MainActor (TranscriptionRetryWorkflowEvent) -> Void)?

    init(dependencies: TranscriptionRetryWorkflowDependencies = .live) {
        self.dependencies = dependencies
    }

    @MainActor
    @discardableResult
    func startManual(
        request: TranscriptionRetryWorkflowRequest,
        runtime: TranscriptionRetryWorkflowRuntime
    ) -> Bool {
        guard request.origin == .manual,
              request.deliveryPolicy == .interactive else {
            return false
        }
        return start(
            request: request,
            runtime: runtime,
            seededProgress: request.execution.reportsProgressFromStart ? .preparing : nil
        )
    }

    @MainActor
    @discardableResult
    private func start(
        request: TranscriptionRetryWorkflowRequest,
        runtime: TranscriptionRetryWorkflowRuntime,
        seededProgress: CloudTranscriptionDisplayProgress?
    ) -> Bool {
        let noteID = request.sourceIdentity.noteID
        guard runtime.history.durability() == .durable else {
            onEvent?(
                .completed(
                    noteID,
                    .persistenceFailed(
                        QuillUserIssueRecord(
                            code: .historyPersistenceUnavailable
                        )
                    )
                )
            )
            return false
        }

        cancelCurrentAttempt(noteID: noteID)
        runtime.cloud.cancelExistingExecution(noteID)

        let token = dependencies.makeAttemptToken()
        let revision = nextRevision(noteID: noteID)
        let existingRecord = try? runtime.cloud.jobStore.load(
            historyID: noteID
        )
        let session = runtime.cloud.jobStore.beginSession(historyID: noteID)
        prepareSidecarForAttempt(
            existingRecord: existingRecord,
            request: request,
            store: runtime.cloud.jobStore,
            session: session
        )
        let cloudContext = makeCloudContext(
            request: request,
            store: runtime.cloud.jobStore,
            session: session,
            token: token,
            revision: revision
        )
        activeAttempts[noteID] = TranscriptionRetryActiveAttempt(
            token: token,
            revision: revision,
            task: nil,
            jobStore: runtime.cloud.jobStore,
            session: session
        )
        state.retryingNoteIDs.insert(noteID)
        // Only a cloud job can read as resuming; a Local AI job resumed at
        // launch on a cloud-transcribing note stays a retry.
        if request.origin == .startupResume, case .cloud = request.execution {
            state.startupResumeNoteIDs.insert(noteID)
        } else {
            state.startupResumeNoteIDs.remove(noteID)
        }
        if let seededProgress {
            state.progressByNoteID[noteID] = seededProgress
        } else {
            state.progressByNoteID.removeValue(forKey: noteID)
        }
        emitState()

        let dependencies = dependencies
        // Native Whisper has no job store. Its percent uses the same bar as
        // chunk counts, out of 100 (#798).
        let recordNativeProgress: @Sendable (Int) -> Void = { [weak self] percent in
            Task { @MainActor [weak self] in
                self?.recordNativeProgress(percent, noteID: noteID, token: token, revision: revision)
            }
        }
        let reportNativeProgress = request.execution.usesNativeWhisper ? recordNativeProgress : nil
        let task = Task { [weak self] in
            do {
                let transcription = try await NativeWhisperProgress.$report.withValue(reportNativeProgress) {
                    try await dependencies.transcribe(
                        request.execution,
                        request.audioURL,
                        request.cloudDependencies,
                        cloudContext
                    )
                }
                try Task.checkCancellation()
                let processing = await request.processing.process(transcription)
                self?.finishProcessedAttempt(
                    request: request,
                    runtime: runtime,
                    token: token,
                    revision: revision,
                    processing: processing
                )
            } catch is CancellationError {
                self?.finishAttempt(
                    noteID: noteID,
                    token: token,
                    revision: revision,
                    outcome: .cancelled
                )
            } catch {
                self?.finishFailedAttempt(
                    error,
                    request: request,
                    runtime: runtime,
                    token: token,
                    revision: revision
                )
            }
        }
        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ) else {
            task.cancel()
            return false
        }
        activeAttempts[noteID]?.task = task
        return true
    }

    @MainActor
    func resumeAtStartup(
        input: TranscriptionRetryStartupInput,
        runtime: TranscriptionRetryWorkflowRuntime
    ) {
        // A job that saved a model picked for its note resumes on that
        // model, not the selected one (#784).
        let languageCodeByID = Dictionary(
            input.history.map { ($0.id, $0.transcriptionLanguageCode) },
            uniquingKeysWith: { first, _ in first }
        )
        var pickedCloud: [UUID: CloudTranscriptionExecutionSnapshot] = [:]
        var pickedLocalAI: [UUID: TranscriptionRetryStartupLocalAI] = [:]
        for record in input.reconciliation.resumable {
            guard let modelID = record.resumeModel.pickedModelID,
                  let languageCode = languageCodeByID[record.historyID] else { continue }
            switch record.identity.backend {
            case .cloud:
                pickedCloud[record.historyID] = input.pickedCloudRuntime(modelID, languageCode)
            case .localAI:
                pickedLocalAI[record.historyID] = input.pickedLocalAI(modelID, languageCode)
            }
        }
        let reconciliation = CloudTranscriptionStartupReconciler(
            store: runtime.cloud.jobStore,
            audioRoot: input.audioDirectory
        ).reconcile(
            input.reconciliation,
            runtime: input.runtime,
            localAI: input.localAIResumeIdentity,
            picked: { record in
                switch record.identity.backend {
                case .cloud:
                    return .cloud(pickedCloud[record.historyID])
                case .localAI:
                    return .localAI(pickedLocalAI[record.historyID]?.resumeIdentity)
                }
            }
        )
        let historyByID = Dictionary(
            input.history.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for record in reconciliation.resumable {
            guard let item = historyByID[record.historyID],
                  let audioFileName = item.audioFileName,
                  audioFileName == record.identity.source.storedAudioFileName,
                  Self.isSafeAudioBasename(audioFileName) else {
                continue
            }
            let completion = TranscriptionCompletionSnapshot(
                postProcessingEnabled:
                    record.completionPolicy.postProcessingEnabled,
                outputLanguage: record.completionPolicy.outputLanguage,
                pressEnterCommandEnabled:
                    record.completionPolicy.pressEnterCommandEnabled
            )
            let execution: TranscriptionExecutionSnapshot
            let failureContext: TranscriptionRetryFailureContext
            let usedLocalTranscription: Bool
            let localTranscriptionModelID: String
            let isPicked = record.resumeModel.pickedModelID != nil
            switch record.identity.backend {
            case .cloud:
                let cloud: CloudTranscriptionExecutionSnapshot
                if isPicked {
                    guard let picked = pickedCloud[record.historyID] else { continue }
                    cloud = picked
                } else {
                    cloud = input.runtime
                }
                execution = .cloud(cloud, completion)
                failureContext = TranscriptionRetryFailureContext(
                    fallbackCode: .providerConfigurationInvalid,
                    providerHost: cloud.baseURL.host,
                    modelID: cloud.model,
                    localBackend: nil
                )
                usedLocalTranscription = false
                localTranscriptionModelID = item.localTranscriptionModelID
            case .localAI(let modelID):
                let resumeLocal = isPicked
                    ? pickedLocalAI[record.historyID]?.execution
                    : input.localAIExecution
                guard let local = resumeLocal,
                      local.localAIExecution != nil else {
                    continue
                }
                execution = .local(local, completion)
                failureContext = TranscriptionRetryFailureContext(
                    fallbackCode: .localTranscriptionFailed,
                    providerHost: nil,
                    modelID: modelID,
                    localBackend: LocalAITranscriptionExecutionSnapshot.backendLabel
                )
                usedLocalTranscription = true
                localTranscriptionModelID = modelID
            }
            let processing = input.makeProcessingBehavior(
                item,
                completion
            )
            var request = TranscriptionRetryWorkflowRequest(
                origin: .startupResume,
                deliveryPolicy: .historyOnly,
                initialItem: item,
                sourceIdentity: TranscriptionRetrySourceIdentity(
                    noteID: item.id,
                    noteTimestamp: item.timestamp,
                    audioFileName: audioFileName
                ),
                audioURL: input.audioDirectory.appendingPathComponent(
                    audioFileName,
                    isDirectory: false
                ),
                execution: execution,
                cloudDependencies: input.cloudDependenciesFactory(),
                processing: processing,
                historyMetadata: TranscriptionRetryHistoryMetadata(
                    customVocabulary: item.customVocabulary,
                    customSystemPrompt: item.customSystemPrompt,
                    usedLocalTranscription: usedLocalTranscription,
                    usedPostProcessing: completion.postProcessingEnabled,
                    transcriptionLanguageCode:
                        item.transcriptionLanguageCode,
                    localTranscriptionModelID: localTranscriptionModelID,
                    successDebugStatus: "Resumed after relaunch"
                ),
                failureContext: failureContext
            )
            // A note that already has a transcript was being retranscribed:
            // the resumed result waits to be compared, never replacing that
            // transcript unasked (#457). A first transcript is just saved.
            request.deliversCandidate = Self.hasTranscriptText(item)
            request.pickedModelID = record.resumeModel.pickedModelID
            _ = start(
                request: request,
                runtime: runtime,
                seededProgress: CloudTranscriptionDisplayProgress(
                    completedChunkCount: record.completedChunks.count,
                    totalChunkCount: record.plan.chunks.count,
                    activeAttempt: nil
                )
            )
        }
    }

    /// Whether `transcript` is the transcript the note shows now, apart
    /// from surrounding whitespace. An empty one is never the same.
    static func isSameTranscript(_ transcript: String, as item: PipelineHistoryItem) -> Bool {
        let shown = item.displayedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        return !shown.isEmpty
            && transcript.trimmingCharacters(in: .whitespacesAndNewlines) == shown
    }

    static func hasTranscriptText(_ item: PipelineHistoryItem) -> Bool {
        !item.postProcessedTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !item.rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func isSafeAudioBasename(_ value: String) -> Bool {
        guard !value.isEmpty,
              value != ".",
              value != "..",
              !value.hasPrefix("/"),
              !value.contains("/"),
              !value.contains("\\") else {
            return false
        }
        return URL(fileURLWithPath: value).lastPathComponent == value
    }

    static func classifyFailure(
        _ error: Error,
        context: TranscriptionRetryFailureContext
    ) -> QuillUserIssueError {
        if let issue = error as? QuillUserIssueError {
            return issue
        }
        if let code = urlErrorCode(in: error) {
            return QuillUserIssueError.cloudTransport(
                URLError(code),
                providerHost: context.providerHost,
                modelID: context.modelID
            )
        }
        let nsError = error as NSError
        return QuillUserIssueError(
            record: QuillUserIssueRecord(
                code: context.fallbackCode,
                context: QuillUserIssueContext(
                    providerHost: context.localBackend == nil
                        ? context.providerHost
                        : nil,
                    modelID: context.modelID,
                    localBackend: context.localBackend
                )
            ),
            privateDiagnostic: "\(nsError.domain) \(nsError.code)"
        )
    }

    private static func urlErrorCode(in error: Error) -> URLError.Code? {
        var current: Error? = error
        var depth = 0
        while let candidate = current, depth < 8 {
            if let urlError = candidate as? URLError {
                return urlError.code
            }
            let nsError = candidate as NSError
            if nsError.domain == NSURLErrorDomain {
                return URLError.Code(rawValue: nsError.code)
            }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? Error
            depth += 1
        }
        return nil
    }

    @MainActor
    private func prepareSidecarForAttempt(
        existingRecord: CloudTranscriptionJobRecord?,
        request: TranscriptionRetryWorkflowRequest,
        store: CloudTranscriptionJobStore,
        session: CloudTranscriptionJobSession
    ) {
        guard let existingRecord else { return }
        let isCompatible: Bool
        switch request.execution {
        case .cloud(let cloud, let completion):
            isCompatible = Self.isCompatibleRetry(
                existingRecord,
                cloud: cloud,
                completion: completion
            )
        case .local(let local, let completion):
            guard let localAI = local.localAIExecution else { return }
            isCompatible = Self.isCompatibleLocalAIRetry(
                existingRecord,
                localAI: localAI,
                language: local.language.whisperArgument,
                completion: completion
            )
        }
        guard !isCompatible else { return }
        let staleSession = CloudTranscriptionJobSession(
            historyID: request.sourceIdentity.noteID,
            token: UUID()
        )
        try? store.replaceForIncompatibleRetry(
            historyID: request.sourceIdentity.noteID,
            oldSession: staleSession,
            newSession: session
        )
    }

    static func isCompatibleRetry(
        _ record: CloudTranscriptionJobRecord,
        cloud: CloudTranscriptionExecutionSnapshot,
        completion: TranscriptionCompletionSnapshot
    ) -> Bool {
        record.resumeDecision(
            current: cloud.retryResumeIdentity(
                completion: completion.cloudJobPolicy
            ),
            origin: .userRetry
        ) == .resume
    }

    static func isCompatibleLocalAIRetry(
        _ record: CloudTranscriptionJobRecord,
        localAI: LocalAITranscriptionExecutionSnapshot,
        language: String?,
        completion: TranscriptionCompletionSnapshot
    ) -> Bool {
        record.resumeDecision(
            current: localAI.retryResumeIdentity(
                language: language,
                completion: completion.cloudJobPolicy
            ),
            origin: .userRetry
        ) == .resume
    }

    @MainActor
    private func makeCloudContext(
        request: TranscriptionRetryWorkflowRequest,
        store: CloudTranscriptionJobStore,
        session: CloudTranscriptionJobSession,
        token: UUID,
        revision: UInt64
    ) -> CloudTranscriptionExecutionContext? {
        let completion: TranscriptionCompletionSnapshot
        switch request.execution {
        case .cloud(_, let value):
            completion = value
        case .local(let local, let value) where local.localAIExecution != nil:
            completion = value
        case .local:
            return nil
        }
        let noteID = request.sourceIdentity.noteID
        return CloudTranscriptionExecutionContext(
            historyID: noteID,
            session: session,
            checkpointStore: store.checkpointStore(
                session: session,
                completionPolicy: completion.cloudJobPolicy,
                pickedModelID: request.pickedModelID
            ),
            progress: { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.recordProgress(
                        progress,
                        noteID: noteID,
                        token: token,
                        revision: revision
                    )
                }
            }
        )
    }

    @MainActor
    private func recordProgress(
        _ progress: CloudTranscriptionProgress,
        noteID: UUID,
        token: UUID,
        revision: UInt64
    ) {
        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ) else { return }
        // A resumed job's seeded counts stay until its plan reports.
        if progress == .preparing, state.progressByNoteID[noteID] != nil { return }
        state.progressByNoteID[noteID] = Self.displayProgress(progress)
        emitState()
    }

    /// The helper's percent, shown as a running attempt so a note last left
    /// on a cloud job doesn't read as "Resuming cloud transcription…". Reports
    /// arrive in separate tasks, so the bar only moves forward.
    @MainActor
    private func recordNativeProgress(
        _ percent: Int,
        noteID: UUID,
        token: UUID,
        revision: UInt64
    ) {
        if let shown = state.progressByNoteID[noteID], percent < shown.completedChunkCount { return }
        recordProgress(
            .uploading(index: percent, total: 100, attempt: 1),
            noteID: noteID,
            token: token,
            revision: revision
        )
    }

    private static func displayProgress(
        _ progress: CloudTranscriptionProgress
    ) -> CloudTranscriptionDisplayProgress {
        switch progress {
        case .preparing:
            return .preparing
        case .planned(let completed, let total):
            return CloudTranscriptionDisplayProgress(
                completedChunkCount: completed,
                totalChunkCount: total,
                activeAttempt: nil
            )
        case .uploading(let index, let total, let attempt):
            return CloudTranscriptionDisplayProgress(
                completedChunkCount: index,
                totalChunkCount: total,
                activeAttempt: attempt
            )
        case .completed(let total):
            return CloudTranscriptionDisplayProgress(
                completedChunkCount: total,
                totalChunkCount: total,
                activeAttempt: nil
            )
        }
    }

    @MainActor
    private func finishProcessedAttempt(
        request: TranscriptionRetryWorkflowRequest,
        runtime: TranscriptionRetryWorkflowRuntime,
        token: UUID,
        revision: UInt64,
        processing: TranscriptionRetryProcessingResult
    ) {
        let noteID = request.sourceIdentity.noteID
        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ) else {
            return
        }

        let currentItem: PipelineHistoryItem
        do {
            guard let item = try runtime.history.item(noteID) else {
                finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .stale
            )
                return
            }
            currentItem = item
        } catch {
            finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .persistenceFailed(
                    QuillUserIssueRecord(code: .historyPersistenceUnavailable)
                )
            )
            return
        }
        guard currentItem.timestamp == request.sourceIdentity.noteTimestamp,
              currentItem.audioFileName == request.sourceIdentity.audioFileName else {
            finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .stale
            )
            return
        }

        // The same text leaves nothing to choose: it is saved directly, so
        // the run's model, raw transcript and status are kept, and a summary
        // made from that text stays current.
        // Only when the note is still what the retry started from; a change
        // made meanwhile goes through the comparison, which drops it as stale.
        let transcriptUnchanged = request.deliversCandidate
            && currentItem.rawTranscript == request.initialItem.rawTranscript
            && currentItem.postProcessedTranscript == request.initialItem.postProcessedTranscript
            && Self.isSameTranscript(processing.finalTranscript, as: currentItem)
        if request.deliversCandidate, !transcriptUnchanged {
            // Nothing is saved until the person chooses the new transcript.
            let cleanupFailureDescription = deleteCompletedSidecarIfPresent(
                noteID: noteID,
                token: token,
                revision: revision
            )
            candidates[noteID] = TranscriptionRetryCandidate(
                request: request,
                processing: processing,
                cleanupFailureDescription: cleanupFailureDescription
            )
            state.candidateNoteIDs.insert(noteID)
            finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .candidateReady
            )
            return
        }

        // The new transcript always goes to a new file, and history points
        // at it; the old file goes only once history no longer does (#460).
        // A failed write still saves history, just without a file.
        let createdTranscriptFileName = try? runtime.assets.saveTranscript(
            processing.rawTranscript,
            processing.finalTranscript
        )
        let transcriptFileName = createdTranscriptFileName
        let replacedTranscriptFileName = currentItem.transcriptFileName

        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ) else {
            if let createdTranscriptFileName {
                try? runtime.assets.deleteTranscript(createdTranscriptFileName)
            }
            return
        }

        let updatedItem = Self.replacingTranscription(
            of: currentItem,
            request: request,
            processing: processing,
            transcriptFileName: transcriptFileName
        )

        do {
            try runtime.history.persist(updatedItem, true)
        } catch {
            if let createdTranscriptFileName {
                try? runtime.assets.deleteTranscript(createdTranscriptFileName)
            }
            finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .persistenceFailed(
                    QuillUserIssueRecord(code: .historyPersistenceUnavailable)
                )
            )
            return
        }
        Self.deleteReplacedTranscript(
            replacedTranscriptFileName,
            keeping: transcriptFileName,
            assets: runtime.assets
        )

        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ) else {
            return
        }
        onEvent?(
            .itemPersisted(
                updatedItem,
                TranscriptionRetryPersistedEffects(
                    advancesWarningGeneration: true,
                    invalidatesMeetingSummary: request.origin == .manual
                        && !transcriptUnchanged
                )
            )
        )

        let cleanupFailureDescription = deleteCompletedSidecarIfPresent(
            noteID: noteID,
            token: token,
            revision: revision
        )
        let completion = TranscriptionRetryCompletion(
            // Nothing was chosen, so the clipboard is left alone, as when
            // the person keeps the current transcript.
            interactiveTranscript: request.deliveryPolicy == .interactive && !transcriptUnchanged
                ? processing.finalTranscript
                : nil,
            transcriptAssetPersisted: transcriptFileName != nil,
            cleanupFailureDescription: cleanupFailureDescription,
            transcriptUnchanged: transcriptUnchanged
        )
        let outcome: TranscriptionRetryWorkflowOutcome
        switch processing.disposition {
        case .succeeded:
            outcome = .succeeded(completion)
        case .fallback:
            outcome = .fallback(completion)
        }
        finishAttempt(
            noteID: noteID,
            token: token,
            revision: revision,
            outcome: outcome
        )
    }

    private static func replacingTranscription(
        of item: PipelineHistoryItem,
        request: TranscriptionRetryWorkflowRequest,
        processing: TranscriptionRetryProcessingResult,
        transcriptFileName: String?
    ) -> PipelineHistoryItem {
        item.replacingTranscription(
            with: PipelineHistoryTranscriptionReplacement(
                rawTranscript: processing.rawTranscript,
                postProcessedTranscript: processing.finalTranscript,
                postProcessingPrompt: processing.prompt,
                postProcessingStatus: processing.postProcessingStatus,
                aiProcessingOutcome: processing.aiProcessingOutcome.pipelineHistoryStatus,
                debugStatus: request.historyMetadata.successDebugStatus,
                customVocabulary: request.historyMetadata.customVocabulary,
                customSystemPrompt: request.historyMetadata.customSystemPrompt,
                usedLocalTranscription: request.historyMetadata.usedLocalTranscription,
                usedPostProcessing: request.historyMetadata.usedPostProcessing
                    && !processing.postProcessingStopped,
                transcriptionLanguageCode:
                    request.historyMetadata.transcriptionLanguageCode,
                spokenLanguage: processing.spokenLanguage,
                localTranscriptionModelID:
                    request.historyMetadata.localTranscriptionModelID,
                transcriptFileName: transcriptFileName
            )
        )
    }

    /// Removes the file history pointed at before a retry, once the saved
    /// history points elsewhere. Best effort: a leftover file is harmless.
    private static func deleteReplacedTranscript(
        _ replaced: String?,
        keeping current: String?,
        assets: TranscriptionRetryAssetAccess
    ) {
        guard let replaced, replaced != current else { return }
        try? assets.deleteTranscript(replaced)
    }

    /// The waiting new transcript, for showing it next to the current one.
    @MainActor
    func candidateTranscript(noteID: UUID) -> String? {
        candidates[noteID]?.processing.finalTranscript
    }

    /// Saves the waiting new transcript in place of the current one, with the
    /// same effects as a retry that saves directly. On a failed save the
    /// candidate stays, so the person can choose again.
    @MainActor
    @discardableResult
    func acceptCandidate(
        noteID: UUID,
        runtime: TranscriptionRetryWorkflowRuntime
    ) -> TranscriptionRetryWorkflowOutcome {
        guard let candidate = candidates[noteID] else { return .stale }
        let request = candidate.request
        let processing = candidate.processing
        let currentItem: PipelineHistoryItem
        do {
            // The transcript must still be the one the retry started from:
            // a change saved meanwhile (for example a post-processing retry)
            // is never overwritten by an older candidate.
            guard let item = try runtime.history.item(noteID),
                  item.timestamp == request.sourceIdentity.noteTimestamp,
                  item.audioFileName == request.sourceIdentity.audioFileName,
                  item.rawTranscript == request.initialItem.rawTranscript,
                  item.postProcessedTranscript
                    == request.initialItem.postProcessedTranscript else {
                discardCandidate(noteID: noteID)
                return .stale
            }
            currentItem = item
        } catch {
            return .persistenceFailed(
                QuillUserIssueRecord(code: .historyPersistenceUnavailable)
            )
        }

        // The new transcript always goes to a new file, and history points
        // at it; the old file goes only once history no longer does (#460).
        // A failed write still saves history, just without a file.
        let createdTranscriptFileName = try? runtime.assets.saveTranscript(
            processing.rawTranscript,
            processing.finalTranscript
        )
        let transcriptFileName = createdTranscriptFileName
        let replacedTranscriptFileName = currentItem.transcriptFileName
        let updatedItem = Self.replacingTranscription(
            of: currentItem,
            request: request,
            processing: processing,
            transcriptFileName: transcriptFileName
        )
        do {
            try runtime.history.persist(updatedItem, true)
        } catch {
            if let createdTranscriptFileName {
                try? runtime.assets.deleteTranscript(createdTranscriptFileName)
            }
            return .persistenceFailed(
                QuillUserIssueRecord(code: .historyPersistenceUnavailable)
            )
        }
        Self.deleteReplacedTranscript(
            replacedTranscriptFileName,
            keeping: transcriptFileName,
            assets: runtime.assets
        )
        discardCandidate(noteID: noteID)
        onEvent?(
            .itemPersisted(
                updatedItem,
                TranscriptionRetryPersistedEffects(
                    advancesWarningGeneration: true,
                    invalidatesMeetingSummary: request.origin == .manual
                )
            )
        )
        let completion = TranscriptionRetryCompletion(
            interactiveTranscript: request.deliveryPolicy == .interactive
                ? processing.finalTranscript
                : nil,
            transcriptAssetPersisted: transcriptFileName != nil,
            cleanupFailureDescription: candidate.cleanupFailureDescription
        )
        let outcome: TranscriptionRetryWorkflowOutcome
        switch processing.disposition {
        case .succeeded:
            outcome = .succeeded(completion)
        case .fallback:
            outcome = .fallback(completion)
        }
        onEvent?(.completed(noteID, outcome))
        return outcome
    }

    /// Keeps the current transcript and drops the waiting new one.
    @MainActor
    func discardCandidate(noteID: UUID) {
        guard candidates.removeValue(forKey: noteID) != nil else { return }
        state.candidateNoteIDs.remove(noteID)
        emitState()
    }

    @MainActor
    private func deleteCompletedSidecarIfPresent(
        noteID: UUID,
        token: UUID,
        revision: UInt64
    ) -> String? {
        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ), let attempt = activeAttempts[noteID] else {
            return nil
        }
        do {
            guard try attempt.jobStore.load(historyID: noteID) != nil else {
                return nil
            }
            try attempt.jobStore.deleteCompletedJob(
                historyID: noteID,
                session: attempt.session
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @MainActor
    private func finishFailedAttempt(
        _ error: Error,
        request: TranscriptionRetryWorkflowRequest,
        runtime: TranscriptionRetryWorkflowRuntime,
        token: UUID,
        revision: UInt64
    ) {
        let noteID = request.sourceIdentity.noteID
        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ) else {
            return
        }
        let issue = Self.classifyFailure(
            error,
            context: request.failureContext
        )

        let currentItem: PipelineHistoryItem
        do {
            guard let item = try runtime.history.item(noteID) else {
                finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .stale
            )
                return
            }
            currentItem = item
        } catch {
            finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .persistenceFailed(
                    QuillUserIssueRecord(code: .historyPersistenceUnavailable)
                )
            )
            return
        }
        guard currentItem.timestamp == request.sourceIdentity.noteTimestamp,
              currentItem.audioFileName == request.sourceIdentity.audioFileName else {
            finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .stale
            )
            return
        }

        guard request.origin == .manual else {
            finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .failed(
                    TranscriptionRetryFailure(
                        issue: issue.record,
                        historyPersisted: false
                    )
                )
            )
            return
        }

        let replacement = PipelineHistoryTranscriptionReplacement(
            rawTranscript: currentItem.rawTranscript,
            postProcessedTranscript: currentItem.postProcessedTranscript,
            postProcessingPrompt: currentItem.postProcessingPrompt,
            // Marked as a transcription retry, so both apps can tell this
            // failure (the transcript stays) from another error the note's
            // status may hold (quill-universal-private#429).
            postProcessingStatus: issue.record.with(operation: .transcriptionRetry).persistedStatus,
            aiProcessingOutcome: currentItem.aiProcessingOutcome,
            debugStatus: "Retry failed",
            customVocabulary: request.historyMetadata.customVocabulary,
            customSystemPrompt: request.historyMetadata.customSystemPrompt,
            usedLocalTranscription: request.historyMetadata.usedLocalTranscription,
            usedPostProcessing: request.historyMetadata.usedPostProcessing,
            transcriptionLanguageCode:
                request.historyMetadata.transcriptionLanguageCode,
            spokenLanguage: currentItem.spokenLanguage,
            localTranscriptionModelID:
                request.historyMetadata.localTranscriptionModelID,
            transcriptFileName: currentItem.transcriptFileName
        )
        let updatedItem = currentItem.replacingTranscription(
            with: replacement
        )
        do {
            try runtime.history.persist(updatedItem, true)
        } catch {
            finishAttempt(
                noteID: noteID,
                token: token,
                revision: revision,
                outcome: .persistenceFailed(
                    QuillUserIssueRecord(code: .historyPersistenceUnavailable)
                )
            )
            return
        }

        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ) else {
            return
        }
        onEvent?(
            .itemPersisted(
                updatedItem,
                TranscriptionRetryPersistedEffects(
                    advancesWarningGeneration: true,
                    invalidatesMeetingSummary: false
                )
            )
        )
        finishAttempt(
            noteID: noteID,
            token: token,
            revision: revision,
            outcome: .failed(
                TranscriptionRetryFailure(
                    issue: issue.record,
                    historyPersisted: true
                )
            )
        )
    }

    @MainActor
    func invalidate(noteID: UUID) {
        cancelActiveAttempt(
            noteID: noteID,
            incrementRevision: true,
            emitCancellation: true
        )
    }

    @MainActor
    func cancel(noteID: UUID) {
        cancelActiveAttempt(
            noteID: noteID,
            incrementRevision: true,
            emitCancellation: true
        )
    }

    @MainActor
    func forget(noteID: UUID) {
        cancelActiveAttempt(
            noteID: noteID,
            incrementRevision: true,
            emitCancellation: true
        )
        attemptRevisionByNoteID.removeValue(forKey: noteID)
    }

    @MainActor
    func forgetAll() {
        for noteID in Array(activeAttempts.keys) {
            cancelActiveAttempt(
                noteID: noteID,
                incrementRevision: true,
                emitCancellation: true
            )
        }
        attemptRevisionByNoteID.removeAll()
        candidates.removeAll()
        guard state != .initial else { return }
        state = .initial
        emitState()
    }

    @MainActor
    private func cancelCurrentAttempt(noteID: UUID) {
        cancelActiveAttempt(
            noteID: noteID,
            incrementRevision: false,
            emitCancellation: true
        )
    }

    @MainActor
    private func cancelActiveAttempt(
        noteID: UUID,
        incrementRevision: Bool,
        emitCancellation: Bool
    ) {
        if incrementRevision {
            _ = nextRevision(noteID: noteID)
        }
        let attempt = activeAttempts.removeValue(forKey: noteID)
        attempt?.task?.cancel()
        attempt?.jobStore.invalidateSession(historyID: noteID)
        let removedRetry = state.retryingNoteIDs.remove(noteID) != nil
        state.startupResumeNoteIDs.remove(noteID)
        let removedProgress = state.progressByNoteID.removeValue(
            forKey: noteID
        ) != nil
        // A new attempt, an invalidation, or forgetting the note drops a
        // transcript that was waiting to be chosen.
        candidates.removeValue(forKey: noteID)
        let removedCandidate = state.candidateNoteIDs.remove(noteID) != nil
        if removedRetry || removedProgress || removedCandidate {
            emitState()
        }
        if emitCancellation, attempt != nil {
            onEvent?(.completed(noteID, .cancelled))
        }
    }

    @MainActor
    private func nextRevision(noteID: UUID) -> UInt64 {
        let next = (attemptRevisionByNoteID[noteID] ?? 0) &+ 1
        attemptRevisionByNoteID[noteID] = next
        return next
    }

    @MainActor
    private func isCurrentAttempt(
        noteID: UUID,
        token: UUID,
        revision: UInt64
    ) -> Bool {
        guard let attempt = activeAttempts[noteID] else { return false }
        return attempt.token == token
            && attempt.revision == revision
            && attemptRevisionByNoteID[noteID] == revision
    }

    @MainActor
    private func finishAttempt(
        noteID: UUID,
        token: UUID,
        revision: UInt64,
        outcome: TranscriptionRetryWorkflowOutcome
    ) {
        guard isCurrentAttempt(
            noteID: noteID,
            token: token,
            revision: revision
        ), let attempt = activeAttempts[noteID] else {
            return
        }
        activeAttempts.removeValue(forKey: noteID)
        attempt.jobStore.invalidateSession(historyID: noteID)
        state.retryingNoteIDs.remove(noteID)
        state.startupResumeNoteIDs.remove(noteID)
        state.progressByNoteID.removeValue(forKey: noteID)
        emitState()
        onEvent?(.completed(noteID, outcome))
    }

    @MainActor
    private func emitState() {
        onEvent?(.stateChanged(state))
    }
}
