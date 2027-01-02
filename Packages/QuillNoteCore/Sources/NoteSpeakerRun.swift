import Combine
import Foundation

/// What a note says above its transcript after its speakers were looked for.
public enum NoteSpeakerRunNotice: Equatable, Sendable {
    case failed
    /// The system stopped the run after the person left the app.
    case interrupted
    case singleSpeaker
    case modelDownloadFailed(SpeakerLabelModelInstallError)
}

public enum SpeakerLabelModelState: Equatable, Sendable {
    case notInstalled
    case downloading(bytes: Int64)
    case installed
}

public struct NoteSpeakerRunWork: Equatable, Sendable {
    /// Nil while it waits for the model, another note, or its recording.
    public var progress: Double?

    public init(progress: Double?) { self.progress = progress }
}

/// Finds notes' speakers (#190), the same on the Mac and the iPhone: one note
/// at a time, downloading the models first when they aren't here. It keeps
/// each note's progress and notice, and the models' download. The app reads
/// the recording and the transcript, runs the models, and saves the labels
/// (`Steps`).
@MainActor
public final class NoteSpeakerRun<NoteID: Hashable & Sendable>: ObservableObject {
    public enum Transcript: Equatable, Sendable {
        case text(String)
        /// The note is gone: the run ends without a word.
        case gone
        /// It couldn't be read, which the note says.
        case unreadable
    }

    public typealias Analyze = @Sendable (
        _ audio: URL, _ languageCode: String?, _ progress: @escaping @Sendable (Double) -> Void
    ) async throws -> SpeakerTimeline

    /// Makes one download. `allowsCostlyNetwork`: the person agreed to use
    /// cellular data or Low Data Mode for it.
    public typealias MakeDownload = @Sendable (_ allowsCostlyNetwork: Bool) -> SpeakerLabelModelInstaller.Download

    /// What the app does in a run.
    public struct Steps {
        /// The note's turn came: its recording is read from here on.
        var began: @MainActor (NoteID) -> Void
        /// Every run that began ends once, also one cancelled long before.
        /// The flag is false for that one: the same note may have started
        /// again since.
        var ended: @MainActor (NoteID, _ isCurrent: Bool) -> Void
        /// The note was cancelled, whether or not its turn had come.
        var cancelled: @MainActor (NoteID) -> Void
        /// The recording on this device, downloading it first if it isn't.
        /// The next note waits for this to return, also after a cancel, which
        /// cancels the task it's called in.
        var audio: @MainActor (NoteID) async -> URL?
        var languageCode: @MainActor (NoteID) async -> String?
        var analyze: Analyze
        /// The transcript as it is now: it may have changed while the models
        /// ran.
        var transcript: @MainActor (NoteID) async -> Transcript
        /// Right before the outcome is saved or told. False when the note is
        /// gone, which ends the run without a word.
        var willFinish: @MainActor (NoteID) -> Bool
        /// False when the labels couldn't be saved. It isn't cut short by a
        /// cancel.
        var save: @MainActor (NoteID, NoteSpeakerLabels) async -> Bool

        public init(
            began: @escaping @MainActor (NoteID) -> Void = { _ in },
            ended: @escaping @MainActor (NoteID, _ isCurrent: Bool) -> Void = { _, _ in },
            cancelled: @escaping @MainActor (NoteID) -> Void = { _ in },
            audio: @escaping @MainActor (NoteID) async -> URL?,
            languageCode: @escaping @MainActor (NoteID) async -> String?,
            analyze: @escaping Analyze,
            transcript: @escaping @MainActor (NoteID) async -> Transcript,
            willFinish: @escaping @MainActor (NoteID) -> Bool = { _ in true },
            save: @escaping @MainActor (NoteID, NoteSpeakerLabels) async -> Bool
        ) {
            self.began = began
            self.ended = ended
            self.cancelled = cancelled
            self.audio = audio
            self.languageCode = languageCode
            self.analyze = analyze
            self.transcript = transcript
            self.willFinish = willFinish
            self.save = save
        }
    }

    @Published public private(set) var work: [NoteID: NoteSpeakerRunWork] = [:]
    @Published public private(set) var notices: [NoteID: NoteSpeakerRunNotice] = [:]
    @Published public private(set) var model: SpeakerLabelModelState
    /// A failed download, shown in Settings until the next try.
    @Published public private(set) var modelError: SpeakerLabelModelInstallError?
    /// A failed download left files that the next try continues from.
    @Published public private(set) var hasPartialModel: Bool

    public var steps: Steps?
    /// Called right before a download of the models starts (true), and once
    /// it ended (false), before another one can start.
    public var downloadChanged: (@MainActor (_ isRunning: Bool) -> Void)?

    /// False where speakers can't be found: nothing starts or downloads.
    public let isAvailable: Bool
    public let modelStore: SpeakerLabelModelStore
    private let makeDownload: MakeDownload

    private var tasks: [NoteID: Task<Void, Never>] = [:]
    /// The last run in line, so only one note uses the models at a time.
    private var lastRun: Task<Void, Never>?
    /// Notes whose labels are being saved.
    private var saving = Set<NoteID>()
    private var installTask: Task<Void, Never>?
    /// The download was started for a note, so it ends with the last one
    /// waiting. One started in Settings goes on.
    private var installIsForNotes = false
    /// The system ended the running download, not the person.
    private var installWasInterrupted = false
    private var isQuitting = false
    private var waitingForModel = Set<NoteID>()

    public init(modelStore: SpeakerLabelModelStore, isAvailable: Bool = true, makeDownload: @escaping MakeDownload) {
        self.modelStore = modelStore
        self.isAvailable = isAvailable
        self.makeDownload = makeDownload
        model = isAvailable && modelStore.isInstalled ? .installed : .notInstalled
        hasPartialModel = modelStore.hasPartial
    }

    // MARK: Notes

    public func isBusy(_ id: NoteID) -> Bool { work[id] != nil }

    public func isWaitingForModel(_ id: NoteID) -> Bool { waitingForModel.contains(id) }

    public func dismissNotice(_ id: NoteID) { notices[id] = nil }

    /// Finds the note's speakers, downloading the models first when they
    /// aren't here. It joins a download already running, so
    /// `allowingCostlyNetwork` counts only for one this starts.
    public func start(_ id: NoteID, allowingCostlyNetwork: Bool = false) {
        guard isAvailable, work[id] == nil else { return }
        notices[id] = nil
        work[id] = NoteSpeakerRunWork(progress: nil)
        guard model == .installed else {
            waitingForModel.insert(id)
            if installTask == nil { install(allowingCostlyNetwork: allowingCostlyNetwork, forNotes: true) }
            return
        }
        let previous = lastRun
        let task = Task { [weak self] in
            await previous?.value
            await self?.run(id)
        }
        tasks[id] = task
        lastRun = task
    }

    public func cancel(_ id: NoteID) {
        if waitingForModel.remove(id) != nil, waitingForModel.isEmpty, installIsForNotes { installTask?.cancel() }
        tasks.removeValue(forKey: id)?.cancel()
        steps?.cancelled(id)
        work[id] = nil
    }

    /// Speakers were turned off in Settings: notes waiting for the models
    /// don't start later.
    public func cancelWaiting() {
        for id in waitingForModel { cancel(id) }
    }

    /// The note is gone.
    public func forget(_ id: NoteID) {
        cancel(id)
        notices[id] = nil
    }

    /// The system gives the note's run no more time: it stops, and the note
    /// says it was stopped. Labels already being saved are saved.
    public func interrupt(_ id: NoteID) {
        guard !saving.contains(id), work[id] != nil, tasks[id] != nil else { return }
        cancel(id)
        notices[id] = .interrupted
    }

    /// The app quits: nothing keeps running or starts again, and what was
    /// downloaded stays for the next launch.
    public func stopForQuit() {
        isQuitting = true
        for id in Array(work.keys) { cancel(id) }
        installTask?.cancel()
    }

    private func run(_ id: NoteID) async {
        guard !Task.isCancelled, let steps else { return }
        let task = tasks[id]
        // A cancelled run may end after the same note started again.
        var isCurrent: Bool { !Task.isCancelled && tasks[id] == task && work[id] != nil }
        steps.began(id)
        defer {
            let isCurrent = tasks[id] == task
            steps.ended(id, isCurrent)
            if isCurrent {
                tasks[id] = nil
                work[id] = nil
            }
        }
        let audio = await steps.audio(id)
        guard isCurrent else { return }
        guard let audio else { return notices[id] = .failed }
        work[id]?.progress = 0
        let languageCode = await steps.languageCode(id)
        guard isCurrent else { return }
        let timeline: SpeakerTimeline
        do {
            timeline = try await steps.analyze(audio, languageCode) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self, tasks[id] == task, let shown = work[id]?.progress, progress > shown else { return }
                    work[id]?.progress = progress
                }
            }
        } catch {
            if isCurrent { notices[id] = .failed }
            return
        }
        guard isCurrent else { return }
        let answer = await steps.transcript(id)
        guard isCurrent else { return }
        let transcript: String
        switch answer {
        case .text(let text): transcript = text
        case .gone: return
        case .unreadable: return notices[id] = .failed
        }
        let outcome = await Task.detached(priority: .userInitiated) {
            NoteSpeakerLabels.make(transcript: transcript, timeline: timeline)
        }.value
        guard isCurrent, steps.willFinish(id) else { return }
        switch outcome {
        case .labels(let labels):
            saving.insert(id)
            let isSaved = await steps.save(id, labels)
            saving.remove(id)
            // A notice, not a toast: the person may be in another note by now.
            if !isSaved, tasks[id] == task { notices[id] = .failed }
        case .singleSpeaker:
            // Labels someone already has stay; nothing better was found.
            notices[id] = .singleSpeaker
        case .noMatch:
            notices[id] = .failed
        }
    }

    // MARK: The models

    /// Downloads the models from Settings, whether or not a note waits for
    /// them. `takingOver`: a download running for notes becomes this one, so
    /// it goes on when they're cancelled.
    public func installModel(allowingCostlyNetwork: Bool = false, takingOver: Bool = false) {
        guard installTask == nil else {
            if takingOver { installIsForNotes = false }
            return
        }
        install(allowingCostlyNetwork: allowingCostlyNetwork, forNotes: false)
    }

    private func install(allowingCostlyNetwork: Bool, forNotes: Bool) {
        guard isAvailable, installTask == nil, model != .installed else { return }
        modelError = nil
        installIsForNotes = forNotes
        installWasInterrupted = false
        model = .downloading(bytes: 0)
        downloadChanged?(true)
        let installer = SpeakerLabelModelInstaller(store: modelStore, download: makeDownload(allowingCostlyNetwork))
        installTask = Task { [weak self] in
            let result: Result<Void, Error>
            do {
                try await installer.install { [weak self] bytes in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading(let shown) = model, bytes > shown else { return }
                        model = .downloading(bytes: bytes)
                    }
                }
                result = .success(())
            } catch { result = .failure(error) }
            self?.installEnded(result)
        }
    }

    private func installEnded(_ result: Result<Void, Error>) {
        let wasInterrupted = installWasInterrupted
        let wasCancelled = (installTask?.isCancelled ?? true) && !wasInterrupted
        installTask = nil
        installWasInterrupted = false
        downloadChanged?(false)
        let waiting = waitingForModel
        waitingForModel = []
        // Someone who cancels wants the space back.
        if wasCancelled, !isQuitting { modelStore.deletePartial() }
        hasPartialModel = modelStore.hasPartial
        model = modelStore.isInstalled ? .installed : .notInstalled
        for id in waiting { work[id] = nil }
        // Notes still waiting after a cancel asked for it since.
        if model == .installed || (wasCancelled && !isQuitting) {
            for id in waiting { start(id) }
        } else if !wasCancelled {
            var error = SpeakerLabelModelInstallError.download
            if !wasInterrupted, case .failure(let failure as SpeakerLabelModelInstallError) = result { error = failure }
            modelError = error
            for id in waiting { notices[id] = .modelDownloadFailed(error) }
        }
    }

    public func cancelModelInstall() {
        guard let installTask else { return }
        installTask.cancel()
        // Also those that asked again since an earlier cancel.
        for id in waitingForModel { work[id] = nil }
        waitingForModel = []
    }

    /// The system gives the download no more time. It ends like a failed one:
    /// notes waiting for it say so, and the next try continues from its files.
    public func interruptModelInstall() {
        guard let installTask else { return }
        installWasInterrupted = true
        installTask.cancel()
    }

    /// Not while they download or any note's speakers are being found.
    public var canDeleteModel: Bool { installTask == nil && work.isEmpty }

    /// Also what a failed download left. Labels already made stay.
    public func deleteModel() {
        guard canDeleteModel else { return }
        try? modelStore.delete()
        hasPartialModel = modelStore.hasPartial
        modelError = nil
        model = modelStore.isInstalled ? .installed : .notInstalled
    }
}
