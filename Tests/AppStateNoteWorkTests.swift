import Foundation
import QuillNoteCore
import QuillNoteUI

/// The events `AppState` sends its `NoteWorkBoard` (#768 step 3), driven
/// through AppState itself with synthetic notes: a retry starting and
/// ending, an audio-only note transcribed from the Note Browser, each note's
/// own cleanup split, a setting change, and a deleted note leaving the board.
enum AppStateNoteWorkTests {
    static func main() async throws {
        try await verifiesRetryStartsAndEnds()
        try await verifiesStageFollowsTheSetting()
        try await verifiesDeleteNowForgetsTheWork()
        try await verifiesFirstTranscriptionProgress()
        try await verifiesNativeWhisperFirstTranscriptionProgress()
        try verifiesJobNoteMoves()
        try await verifiesImportLetsGoOfItsNote()
        try await verifiesStartupResumeReadsAsResuming()
        try verifiesRetryQueuedBehindRecovery()
        try await verifiesRetryAroundRecoverAgain()
        try verifiesWorkEndsTheSameWayEverywhere()
        try await verifiesCancelledStartupResumeKeepsAudioOnly()
        print("AppStateNoteWorkTests passed")
    }

    /// A job that lets go of its note ends that note's first transcription
    /// (a cleanup-off import saving its note), and starts nothing on the
    /// job's own ID.
    private static func verifiesJobNoteMoves() throws {
        let job = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
        let got = AppState.noteWorkMove(before: job, after: noteA, hasLiveNote: true)
        try expect(got.ends == job && got.starts == noteA, "getting a note moves the work to it")
        let released = AppState.noteWorkMove(before: noteA, after: job, hasLiveNote: false)
        try expect(released.ends == noteA && released.starts == nil, "letting go of the note ends its first transcription")
        let same = AppState.noteWorkMove(before: noteA, after: noteA, hasLiveNote: true)
        try expect(same.ends == nil && same.starts == nil, "no move, no change")

        // What ending the released note's transcription leaves: its cleanup.
        var work = NoteWork(stage: .cloud)
        work.apply(.transcriptionStarted(.first, reportsProgress: false))
        work.apply(.transcriptionFinished(cleanupFollows: true))
        work.apply(.transcriptionEnded)
        try expect(work.isPostProcessing, "a running cleanup stays when the note is let go")
        var plain = NoteWork(stage: .off)
        plain.apply(.transcriptionStarted(.first, reportsProgress: false))
        plain.apply(.transcriptionEnded)
        try expect(!plain.isActive, "a cleanup-off import leaves no work once its note is saved")
    }

    /// A cleanup-off import whose job ID isn't its note's: saving the note
    /// clears the job's live note, and the note keeps no work. With cleanup
    /// running, letting go keeps the cleanup.
    private static func verifiesImportLetsGoOfItsNote() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(makeNote(id: noteA, status: "Post-processing succeeded"), maxCount: Int.max)
            _ = try store.append(makeNote(id: noteB, status: "Post-processing succeeded"), maxCount: Int.max)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            try await MainActor.run {
                let board = appState.noteWorkBoard
                let job = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
                appState.disablePostProcessing = true
                appState.registerImportJobForTesting(id: job)
                appState.setJobLiveNoteForTesting(noteA, job: job)
                try expect(board.work(for: noteA.uuidString).status == .transcribing(nil), "the import works on its note")
                try expect(board.works[job.uuidString] == nil, "not on the job's own ID")
                appState.setJobLiveNoteForTesting(nil, job: job)
                try expect(board.works[noteA.uuidString] == nil, "saving the note ends its first transcription")
                appState.finishTranscriptionJobForTesting(job)
                try expect(board.works.isEmpty, "nothing is left once the job finishes")

                let cleanupJob = UUID(uuidString: "00000000-0000-0000-0000-0000000000D2")!
                appState.disablePostProcessing = false
                appState.registerImportJobForTesting(id: cleanupJob)
                appState.setJobLiveNoteForTesting(noteB, job: cleanupJob)
                appState.startJobCleanupForTesting(cleanupJob)
                try expect(board.work(for: noteB.uuidString).isPostProcessing, "cleanup took over")
                appState.setJobLiveNoteForTesting(nil, job: cleanupJob)
                try expect(board.work(for: noteB.uuidString).isPostProcessing, "letting go of the note keeps its cleanup")
                appState.finishTranscriptionJobForTesting(cleanupJob)
                try expect(board.works[noteB.uuidString] == nil, "the job's finish ends its cleanup")
            }
        }
    }

    /// A first cloud transcription resumed at launch runs as a retry, but
    /// reads "Resuming cloud transcription…" until its next upload, as before
    /// #886 (#887). A saved retranscription resumed at launch, or a retry the
    /// user started on the same kind of note, stays a retry (rule 1).
    private static func verifiesStartupResumeReadsAsResuming() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(makeNote(id: noteA, status: NoteMachineStatus.cloudTranscribingStatus), maxCount: Int.max)
            _ = try store.append(makeNote(id: noteB, status: "Post-processing succeeded"), maxCount: Int.max)
            _ = try store.append(makeNote(id: noteC, status: NoteMachineStatus.cloudTranscribingStatus), maxCount: Int.max)
            _ = try store.append(makeNote(id: noteD, status: NoteMachineStatus.cloudTranscribingStatus), maxCount: Int.max)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            try await MainActor.run {
                let board = appState.noteWorkBoard
                func progress(_ done: Int, _ total: Int, attempt: Int? = nil) -> CloudTranscriptionDisplayProgress {
                    CloudTranscriptionDisplayProgress(completedChunkCount: done, totalChunkCount: total, activeAttempt: attempt)
                }
                @MainActor func transcription(_ id: UUID) -> NoteWork.Transcription? { board.work(for: id.uuidString).transcription }
                let half = NoteWorkProgress(completed: 2, total: 4)

                appState.setCloudTranscriptionProgressForTesting([noteA: progress(2, 4), noteB: progress(2, 4), noteC: progress(2, 4)])
                appState.setStartupResumeRetryNoteIDsForTesting([noteA, noteB])
                appState.retryingItemIDs.formUnion([noteA, noteB, noteC])
                appState.noteRetriesChanged(from: [], progressBefore: [:])
                try expect(transcription(noteA) == .resumingCloud(half), "a first cloud job resumed at launch reads as resuming")
                guard case .resumingCloudTranscription? = board.work(for: noteA.uuidString).status else {
                    throw Failure(description: "AppStateNoteWorkTests: the empty note reads \"Resuming cloud transcription…\"")
                }
                try expect(board.work(for: noteA.uuidString).toolbarWork == .transcribing, "its toolbar shows a first transcription")
                try expect(transcription(noteB) == .running(.retranscription, half), "a resumed retranscription stays a retry")
                try expect(transcription(noteC) == .running(.retranscription, half), "a retry the user started never resumes")


                let before = appState.cloudTranscriptionProgressByHistoryID
                appState.setCloudTranscriptionProgressForTesting([noteA: progress(2, 4, attempt: 1), noteB: progress(2, 4), noteC: progress(2, 4)])
                appState.noteRetriesChanged(from: appState.retryingItemIDs, progressBefore: before)
                try expect(transcription(noteA) == .running(.first, half), "the next upload transcribes, from the saved progress")

                let uploading = appState.cloudTranscriptionProgressByHistoryID
                appState.setCloudTranscriptionProgressForTesting([noteA: progress(3, 4), noteB: progress(2, 4), noteC: progress(2, 4)])
                appState.noteRetriesChanged(from: appState.retryingItemIDs, progressBefore: uploading)
                try expect(
                    transcription(noteA) == .resumingCloud(NoteWorkProgress(completed: 3, total: 4)),
                    "between uploads it reads as a first cloud transcription does"
                )

                let joined = appState.retryingItemIDs
                appState.retryingItemIDs.subtract([noteA])
                appState.setStartupResumeRetryNoteIDsForTesting([noteB])
                appState.noteRetriesChanged(from: joined, progressBefore: appState.cloudTranscriptionProgressByHistoryID)
                try expect(board.works[noteA.uuidString] == nil, "the resumed job's end leaves no work")

                // A note whose board still holds a cleanup doesn't take the
                // resume; it shows its first transcription running instead.
                board.send(.cleanupStarted(), for: noteD.uuidString)
                appState.setCloudTranscriptionProgressForTesting([noteD: progress(2, 4)])
                appState.setStartupResumeRetryNoteIDsForTesting([noteD])
                let beforeD = appState.retryingItemIDs
                appState.retryingItemIDs.insert(noteD)
                appState.noteRetriesChanged(from: beforeD, progressBefore: [:])
                try expect(transcription(noteD) == .running(.first, half), "a resume the board can't take still shows the work")
            }
        }
    }

    /// A retry started during Recover Again waits behind "Recovering…" (the
    /// board keeps `.recovering`). The Note Browser's toolbar shows it as the
    /// running retry, so ✨ and Retranscribe are off, as before #886 (#888).
    /// Recovering alone has no toolbar work.
    private static func verifiesRetryQueuedBehindRecovery() throws {
        var recovering = NoteWork(stage: .off)
        recovering.apply(.recoveringStarted)
        try expect(NoteBrowserToolbarWork.work(recovering, isRetrying: false, isAudioOnly: false) == .none, "recovering alone runs no transcription")
        try expect(NoteBrowserToolbarWork.work(recovering, isRetrying: true, isAudioOnly: false) == .retranscribing, "a queued retry is the running work")
        try expect(NoteBrowserToolbarWork.work(recovering, isRetrying: true, isAudioOnly: true) == .transcribing, "an audio-only note is transcribed")

        var running = NoteWork(stage: .off)
        running.apply(.transcriptionStarted(.retranscription))
        try expect(NoteBrowserToolbarWork.work(running, isRetrying: true, isAudioOnly: false) == .retranscribing, "a running retry reads from the board")
        try expect(NoteBrowserToolbarWork.work(NoteWork(stage: .off), isRetrying: false, isAudioOnly: false) == .none)
    }

    /// Through AppState (#888): a retry started during Recover Again waits
    /// behind "Recovering…", with the toolbar showing it as running work, and
    /// starts when the recovery ends. A retry that ended during the recovery
    /// leaves no cleanup behind.
    private static func verifiesRetryAroundRecoverAgain() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(makeNote(id: noteA, status: "Post-processing succeeded"), maxCount: Int.max)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            try await MainActor.run {
                let board = appState.noteWorkBoard
                @MainActor func toolbar() -> NoteToolbarWork {
                    NoteBrowserToolbarWork.work(
                        board.work(for: noteA.uuidString),
                        isRetrying: appState.retryingItemIDs.contains(noteA),
                        isAudioOnly: false
                    )
                }

                board.send(.recoveringStarted, for: noteA.uuidString)
                try expect(toolbar() == .none, "recovering alone")
                appState.retryingItemIDs.insert(noteA)
                appState.noteRetriesChanged(from: [], progressBefore: [:])
                try expect(board.work(for: noteA.uuidString).transcription == .recovering, "the retry waits behind the recovery")
                try expect(toolbar() == .retranscribing, "the toolbar shows the waiting retry")
                appState.noteRecoveryEnded(noteID: noteA)
                try expect(board.work(for: noteA.uuidString).transcription == .running(.retranscription, nil), "the retry starts when the recovery ends")

                // A retry that ran its cleanup and ended during the recovery.
                board.send(.recoveringStarted, for: noteA.uuidString)
                board.send(.cleanupStarted(), for: noteA.uuidString)
                let joined = appState.retryingItemIDs
                appState.retryingItemIDs.remove(noteA)
                appState.noteRetriesChanged(from: joined, progressBefore: [:])
                try expect(board.work(for: noteA.uuidString).transcription == .recovering, "Recovering… stays until the recovery ends")
                appState.noteRecoveryEnded(noteID: noteA)
                try expect(board.works[noteA.uuidString] == nil, "no cleanup is left once the recovery ends")
            }
        }
    }

    /// #889: AppState's own cloud job finishing a retrying note ends the
    /// retry as `noteRetriesChanged` does, its cleanup with it; and only the
    /// capsule animates, not the transcript a finished retry saves.
    private static func verifiesWorkEndsTheSameWayEverywhere() throws {
        let appState = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let finish = try sourceBlock(appState, from: "private func finishCloudTranscriptionJob(", to: "private func createLiveNote(")
        try expect(finish.contains("noteRetriesChanged(from: before, progressBefore: cloudTranscriptionProgressByHistoryID)"), "the job's retry end goes through noteRetriesChanged")
        try expect(!finish.contains("sendNoteWork(.transcriptionEnded"), "no retry end that leaves its cleanup")

        let browser = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        // The whole `contentArea` chain: its one animation sits inside the
        // overlay, on `workOverlay`, never on the chain itself.
        let chain = try sourceBlock(browser, from: "                contentArea\n", to: "\n            }")
        let overlay = try sourceBlock(chain, from: ".overlay {\n", to: "\n                    }")
        try expect(overlay.contains("workOverlay"), "the capsule sits in its own overlay view")
        try expect(overlay.contains(".animation(QuillCurve.reveal.animation, value: showsWorkOverText)"), "the animation is on the capsule")
        try expect(chain.components(separatedBy: ".animation(").count == 2, "the transcript doesn't animate with it")
    }

    private static func sourceBlock(_ source: String, from start: String, to end: String) throws -> String {
        guard let lower = source.range(of: start),
              let upper = source.range(of: end, range: lower.upperBound..<source.endIndex) else {
            throw Failure(description: "AppStateNoteWorkTests: missing source block \(start)")
        }
        return String(source[lower.lowerBound..<upper.lowerBound])
    }

    /// #885: a first cloud transcription resumed at launch, when cancelled,
    /// leaves the note as audio only, as any stopped first transcription
    /// does. Another cancelled cloud retry leaves a stopped transcription
    /// that offers Retry.
    private static func verifiesCancelledStartupResumeKeepsAudioOnly() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let audioDirectory = environment.storageLayout.audioDirectory
            try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
            func emptyCloudNote(_ id: UUID, audio: String) throws -> PipelineHistoryItem {
                try Data(repeating: 0, count: 64).write(to: audioDirectory.appendingPathComponent(audio))
                return PipelineHistoryItem(
                    id: id,
                    timestamp: Date(timeIntervalSince1970: 1_000),
                    rawTranscript: "",
                    postProcessedTranscript: "",
                    postProcessingPrompt: nil,
                    contextSummary: "",
                    contextScreenshotDataURL: nil,
                    contextScreenshotStatus: "No screenshot",
                    postProcessingStatus: NoteMachineStatus.cloudTranscribingStatus,
                    debugStatus: "Synthetic",
                    customVocabulary: "",
                    audioFileName: audio,
                    usedPostProcessing: false,
                    transcriptionLanguageCode: "en"
                )
            }
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(try emptyCloudNote(noteA, audio: "synthetic-a.wav"), maxCount: Int.max)
            _ = try store.append(try emptyCloudNote(noteB, audio: "synthetic-b.wav"), maxCount: Int.max)
            _ = try store.append(makeNote(id: noteC, status: NoteMachineStatus.cloudTranscribingStatus), maxCount: Int.max)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            try await MainActor.run {
                @MainActor func note(_ id: UUID) -> PipelineHistoryItem? { appState.pipelineHistory.first { $0.id == id } }

                // Which cancels end a first transcription.
                appState.setStartupResumeRetryNoteIDsForTesting([noteA])
                try expect(appState.cancelEndsFirstTranscription(noteID: noteA), "a resumed empty cloud note")
                try expect(!appState.cancelEndsFirstTranscription(noteID: noteB), "a retry the user started")
                appState.noteWorkBoard.send(.recoveringStarted, for: noteA.uuidString)
                try expect(!appState.cancelEndsFirstTranscription(noteID: noteA), "not while Recover Again reads the recording")
                appState.noteWorkBoard.send(.transcriptionEnded, for: noteA.uuidString)
                appState.setStartupResumeRetryNoteIDsForTesting([noteA, noteC])
                try expect(!appState.cancelEndsFirstTranscription(noteID: noteC), "a note with text keeps it")
                appState.setStartupResumeRetryNoteIDsForTesting([])

                appState.settleCancelledRetry(noteID: noteA, endsFirstTranscription: true)
                try expect(note(noteA)?.machineStatus == .audioOnly, "a cancelled first transcription keeps only the audio")
                try expect(note(noteA)?.audioFileName == "synthetic-a.wav", "the recording stays")
                try expect(!appState.isCloudTranscriptionStopped(try required(note(noteA))), "it offers no cloud Retry")
                let saved = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
                    .loadAllHistory().first { $0.id == noteA }
                try expect(saved?.machineStatus == .audioOnly, "the audio-only note is saved")

                appState.settleCancelledRetry(noteID: noteB, endsFirstTranscription: false)
                try expect(note(noteB)?.machineStatus == .cloudTranscribing, "another retry's note stays as it was")
                try expect(appState.isCloudTranscriptionStopped(try required(note(noteB))), "and offers Retry")
            }
        }
    }

    private static func required<T>(_ value: T?) throws -> T {
        guard let value else { throw Failure(description: "AppStateNoteWorkTests: missing value") }
        return value
    }

    private static func verifiesRetryStartsAndEnds() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let note = makeNote(id: noteA, status: "Post-processing succeeded")
            let audioOnly = makeNote(id: noteB, status: NoteMachineStatus.audioOnlyStatus)
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(note, maxCount: Int.max)
            _ = try store.append(audioOnly, maxCount: Int.max)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            try await MainActor.run {
                let board = appState.noteWorkBoard
                try expect(board.works.isEmpty, "nothing runs at launch")

                let before = appState.retryingItemIDs
                appState.retryingItemIDs.formUnion([noteA, noteB])
                appState.noteRetriesChanged(from: before, progressBefore: [:])
                try expect(board.work(for: noteA.uuidString).status == .retranscribing(nil), "a retry without progress: no bar")
                try expect(board.work(for: noteA.uuidString).toolbarWork == .retranscribing)
                try expect(
                    board.work(for: noteB.uuidString).status == .transcribing(nil),
                    "an audio-only note was never transcribed"
                )
                try expect(board.work(for: noteB.uuidString).toolbarWork == .transcribing)

                let joined = appState.retryingItemIDs
                appState.retryingItemIDs.subtract([noteA])
                appState.noteRetriesChanged(from: joined, progressBefore: [:])
                try expect(board.works[noteA.uuidString] == nil, "a retry that ends leaves no work")
                try expect(board.works[noteB.uuidString] != nil, "the other note keeps its own")
            }
        }
    }

    private static func verifiesStageFollowsTheSetting() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(makeNote(id: noteA, status: "Post-processing succeeded"), maxCount: Int.max)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            try await MainActor.run {
                appState.disablePostProcessing = false
                appState.retryingItemIDs.insert(noteA)
                appState.noteRetriesChanged(from: [], progressBefore: [:])
                let board = appState.noteWorkBoard
                try expect(
                    board.work(for: noteA.uuidString).stage == appState.noteCleanupStage(noteID: noteA),
                    "the note's work splits the bar as its cleanup does"
                )
                try expect(board.work(for: noteA.uuidString).stage != .off)
                appState.disablePostProcessing = true
                try expect(board.work(for: noteA.uuidString).stage == .off, "turning cleanup off reaches running work")
                appState.disablePostProcessing = false
                try expect(board.work(for: noteA.uuidString).stage == appState.noteCleanupStage(noteID: noteA))
            }
        }
    }

    private static func verifiesDeleteNowForgetsTheWork() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            for directory in [environment.storageLayout.audioDirectory, environment.storageLayout.transcriptDirectory] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(makeNote(id: noteA, status: "Post-processing succeeded"), maxCount: Int.max)
            try store.setDeletedAt(Date(), id: noteA)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            try await MainActor.run {
                appState.retryingItemIDs.insert(noteA)
                appState.noteRetriesChanged(from: [], progressBefore: [:])
                try expect(appState.noteWorkBoard.works[noteA.uuidString] != nil)
                appState.deleteRecentlyDeletedNoteNow(id: noteA)
                try expect(appState.noteWorkBoard.works[noteA.uuidString] == nil, "a deleted note leaves the board")
            }
        }
    }

    /// A first transcription's chunk progress, as AppState sends it (#768
    /// rule 2): resuming only for a cloud job with chunks done, none
    /// uploading, and some left; a late "every chunk in" starts nothing.
    private static func verifiesFirstTranscriptionProgress() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(makeNote(id: noteA, status: NoteMachineStatus.cloudTranscribingStatus), maxCount: Int.max)
            _ = try store.append(makeNote(id: noteB, status: NoteMachineStatus.liveRecordingStatus), maxCount: Int.max)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            try await MainActor.run {
                let board = appState.noteWorkBoard
                func progress(_ done: Int, _ total: Int, attempt: Int? = nil) -> CloudTranscriptionDisplayProgress {
                    CloudTranscriptionDisplayProgress(completedChunkCount: done, totalChunkCount: total, activeAttempt: attempt)
                }
                @MainActor func transcription(_ id: UUID) -> NoteWork.Transcription? { board.work(for: id.uuidString).transcription }

                appState.noteFirstTranscriptionProgressed(noteID: noteA, progress: progress(4, 4))
                try expect(board.works.isEmpty, "every chunk in on a note without work starts nothing")
                appState.noteFirstTranscriptionProgressed(noteID: noteA, progress: progress(0, 4))
                try expect(transcription(noteA) == .running(.first, NoteWorkProgress(completed: 0, total: 4)), "planned: starting, not resuming")
                appState.noteFirstTranscriptionProgressed(noteID: noteA, progress: progress(2, 4))
                try expect(transcription(noteA) == .resumingCloud(NoteWorkProgress(completed: 2, total: 4)), "chunks done, none uploading")
                appState.noteFirstTranscriptionProgressed(noteID: noteA, progress: progress(2, 4, attempt: 1))
                try expect(transcription(noteA) == .running(.first, NoteWorkProgress(completed: 2, total: 4)), "uploading again")
                appState.noteFirstTranscriptionProgressed(noteID: noteA, progress: progress(4, 4))
                try expect(transcription(noteA) == .running(.first, NoteWorkProgress(completed: 4, total: 4)), "all in: still transcribing")
                try expect(board.work(for: noteA.uuidString).toolbarWork == .transcribing)

                // Local AI reports chunks too, and is never resuming.
                appState.noteFirstTranscriptionProgressed(noteID: noteB, progress: progress(2, 4))
                try expect(transcription(noteB) == .running(.first, NoteWorkProgress(completed: 2, total: 4)))
                // The bar never moves back (accepted, #768).
                appState.noteFirstTranscriptionProgressed(noteID: noteB, progress: progress(1, 4, attempt: 1))
                try expect(transcription(noteB) == .running(.first, NoteWorkProgress(completed: 2, total: 4)))
            }
        }
    }

    /// A stopped recording or an import on native Whisper shows its bar
    /// from the start and its percent out of 100, like a retry (#799).
    /// Other engines run unchanged, and a report after the transcript is in
    /// is late.
    private static func verifiesNativeWhisperFirstTranscriptionProgress() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            _ = try store.append(makeNote(id: noteA, status: NoteMachineStatus.liveRecordingStatus), maxCount: Int.max)
            _ = try store.append(makeNote(id: noteB, status: NoteMachineStatus.liveRecordingStatus), maxCount: Int.max)
            let appState = await MainActor.run { AppState(dependencies: environment.dependencies) }
            let transcription: @MainActor @Sendable (UUID) -> NoteWork.Transcription? = { id in
                appState.noteWorkBoard.work(for: id.uuidString).transcription
            }
            let jobA = UUID(uuidString: "00000000-0000-0000-0000-0000000000E1")!
            let jobB = UUID(uuidString: "00000000-0000-0000-0000-0000000000E2")!
            await MainActor.run {
                appState.registerImportJobForTesting(id: jobA)
                appState.setJobLiveNoteForTesting(noteA, job: jobA)
                appState.registerImportJobForTesting(id: jobB)
                appState.setJobLiveNoteForTesting(noteB, job: jobB)
            }
            let fortyPercent = NoteWork.Transcription.running(.first, NoteWorkProgress(completed: 40, total: 100))

            var started: NoteWork.Transcription?
            var late: (@Sendable (Int) -> Void)?
            let text = try await appState.withNativeWhisperFirstTranscriptionProgress(
                noteID: noteA,
                usesNativeWhisper: true
            ) { () async throws -> String in
                started = await MainActor.run { transcription(noteA) }
                NativeWhisperProgress.report?(40)
                try await waitUntil("the percent arrives") { await MainActor.run { transcription(noteA) == fortyPercent } }
                NativeWhisperProgress.report?(25)
                late = NativeWhisperProgress.report
                return "synthetic"
            }
            try expect(text == "synthetic", "the body result")
            try expect(started == .running(.first, .starting), "the bar shows from the start")

            late?(90)
            await settle()
            try await MainActor.run {
                try expect(transcription(noteA) == fortyPercent, "the bar never moves back, and a report after the transcript changes nothing")
            }

            // A retry took the note over and ended while the first run was
            // still going: the first run's reports stay late.
            _ = try await appState.withNativeWhisperFirstTranscriptionProgress(noteID: noteA, usesNativeWhisper: true) {
                let report = NativeWhisperProgress.report
                await MainActor.run {
                    appState.retryingItemIDs = [noteA]
                    appState.noteRetriesChanged(from: [], progressBefore: [:])
                    appState.retryingItemIDs = []
                    appState.noteRetriesChanged(from: [noteA], progressBefore: [:])
                }
                report?(90)
                await settle()
                try await MainActor.run {
                    try expect(transcription(noteA) == nil, "a report after a retry ended starts no work")
                }
                return 0
            }

            // Cancelled meanwhile: the job finishes and ends the note's work;
            // a report still on its way doesn't bring the bar back.
            _ = try await appState.withNativeWhisperFirstTranscriptionProgress(noteID: noteB, usesNativeWhisper: true) {
                let report = NativeWhisperProgress.report
                await MainActor.run { appState.finishTranscriptionJobForTesting(jobB) }
                report?(55)
                await settle()
                try await MainActor.run {
                    try expect(transcription(noteB) == nil, "a late report starts no work after a cancel")
                }
                return 0
            }

            // Other engines, and a job already gone, run plainly.
            _ = try await appState.withNativeWhisperFirstTranscriptionProgress(noteID: noteB, usesNativeWhisper: false) {
                try expect(NativeWhisperProgress.report == nil, "other engines get no reporter")
                return 0
            }
            _ = try await appState.withNativeWhisperFirstTranscriptionProgress(noteID: noteB, usesNativeWhisper: true) {
                try expect(NativeWhisperProgress.report == nil, "no job left for the note: no bar")
                return 0
            }
            try await MainActor.run { try expect(transcription(noteB) == nil, "noteB end: \(String(describing: transcription(noteB)))") }
        }
    }

    /// Lets queued main-actor work run.
    private static func settle() async {
        for _ in 0 ..< 20 { await MainActor.run {} ; await Task.yield() }
    }

    private static func waitUntil(_ what: String, _ condition: () async -> Bool) async throws {
        for _ in 0 ..< 5_000 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        try expect(false, "timed out: \(what)")
    }

    private static let noteA = UUID(uuidString: "00000000-0000-0000-0000-0000000007A1")!
    private static let noteB = UUID(uuidString: "00000000-0000-0000-0000-0000000007B1")!
    private static let noteC = UUID(uuidString: "00000000-0000-0000-0000-0000000007C1")!
    private static let noteD = UUID(uuidString: "00000000-0000-0000-0000-0000000007D1")!

    private static func makeNote(id: UUID, status: String) -> PipelineHistoryItem {
        let isAudioOnly = status == NoteMachineStatus.audioOnlyStatus
        return PipelineHistoryItem(
            id: id,
            timestamp: Date(timeIntervalSince1970: 1_000),
            rawTranscript: isAudioOnly ? "" : "Synthetic decision: ship Friday.",
            postProcessedTranscript: isAudioOnly ? "" : "Synthetic decision: ship Friday.",
            postProcessingPrompt: nil,
            contextSummary: "",
            contextScreenshotDataURL: nil,
            contextScreenshotStatus: "No screenshot",
            postProcessingStatus: status,
            debugStatus: "Done",
            customVocabulary: "",
            usedPostProcessing: false,
            transcriptionLanguageCode: "en"
        )
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func expect(_ condition: Bool, _ message: @autoclosure () -> String = "") throws {
        guard condition else { throw Failure(description: "AppStateNoteWorkTests: \(message())") }
    }
}
