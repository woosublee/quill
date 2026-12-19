import Foundation
import QuillNoteCore

/// Speaker labels for the Note Browser (#190): runs the helper, keeps each
/// note's labels and corrections, and downloads the models. Everything here
/// is separate from the note store; a note's transcript is never changed by
/// labelling it.
@MainActor
final class SpeakerLabelController: ObservableObject {
    enum Notice: Equatable {
        case failed
        case singleSpeaker
        case modelDownloadFailed(SpeakerLabelModelInstallError)
    }

    enum Model: Equatable {
        case notInstalled
        case downloading(bytes: Int64)
        case installed
    }

    struct Work: Equatable {
        /// Nil while it waits for the model or another note.
        var progress: Double?
    }

    /// What the controller needs from the app.
    struct Host {
        /// The note's transcript as shown now, or nil when the note is gone.
        var transcript: @MainActor (UUID) -> String?
        /// The recording on this Mac, downloading it first if it's in iCloud.
        var audio: @MainActor (UUID) async -> URL?
        /// The recording is being downloaded, whoever asked for it.
        var isDownloadingAudio: @MainActor (UUID) -> Bool
        var cancelAudioDownload: @MainActor (UUID) -> Void
        var languageCode: @MainActor (UUID) -> String?
        /// Keeps the recording from being removed while it's read.
        var holdAudio: @MainActor (UUID, Bool) -> Void
        /// The note's labels were saved, so it can sync.
        var changed: @MainActor (UUID) -> Void = { _ in }
    }

    /// What undoing a correction puts back, for the labels of one run only:
    /// finding the speakers again ends earlier undo steps.
    struct Undo {
        fileprivate let labels: NoteSpeakerLabels
        fileprivate let run: Int
    }

    typealias Analyze = @Sendable (URL, String?, @escaping @Sendable (Double) -> Void) async throws -> SpeakerTimeline

    @Published private(set) var work: [UUID: Work] = [:]
    @Published private(set) var notices: [UUID: Notice] = [:]
    @Published private(set) var model: Model
    /// A failed download, shown in Settings until the next try.
    @Published private(set) var modelError: SpeakerLabelModelInstallError?
    /// A failed download left files that the next try continues from.
    @Published private(set) var hasPartialModel: Bool
    /// What is kept for each note, its labels as last corrected, and those
    /// fitted to its transcript.
    @Published private var stored: [UUID: NoteSpeakerRecord] = [:]
    @Published private var fitted: [UUID: NoteSpeakerLabels] = [:]
    private var ahead: [UUID: Ahead] = [:]

    nonisolated static let notesFolderName = "Notes"

    enum StorageFailure: Equatable {
        case save, delete
    }

    /// A change the person made that couldn't be kept (#966): what is on
    /// screen stays as it was. `count` tells two in a row apart.
    struct FailedChange: Equatable {
        let failure: StorageFailure
        let count: Int
    }

    @Published private(set) var failedChanges: [UUID: FailedChange] = [:]

    /// False on macOS 13, Intel Macs, and builds without the helper.
    let isSupported: Bool
    private let store: SpeakerLabelStore
    private let modelStore: SpeakerLabelModelStore
    private let installer: SpeakerLabelModelInstaller
    private let analyze: Analyze
    private let now: () -> Date
    var host: Host?

    /// Posted before labels are replaced or deleted: turns on screen save what
    /// was typed in them, which can't be placed afterwards. Its object is the
    /// note's ID: another note's turn may be empty only for a moment.
    static let saveTyping = Notification.Name("QuillSpeakerLabelsSaveTyping")

    static func askToSaveTyping(in noteID: UUID) {
        NotificationCenter.default.post(name: saveTyping, object: noteID)
    }

    private var loaded = Set<UUID>()
    /// Labels as they were before the note's text changed under them, until
    /// the next correction: undoing the change brings them all back. What is
    /// saved fits the text as it is now.
    private var bases: [UUID: NoteSpeakerRecord] = [:]
    /// Labels from another device are saved here and about to show.
    private var receiving = Set<UUID>()
    /// How many times each note's speakers were found since launch.
    @Published private(set) var runs: [UUID: Int] = [:]
    /// Notes whose recording is being downloaded for this only.
    private var downloadingAudio = Set<UUID>()
    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// The last run in line, so only one note uses the models at a time.
    private var lastRun: Task<Void, Never>?
    private var installTask: Task<Void, Never>?
    private var isStopping = false
    /// The download was started for a note, so it ends with the last one
    /// waiting. One started in Settings goes on.
    private var installIsForNotes = false
    private var waitingForModel = Set<UUID>()
    @Published private var fitting: [UUID: String] = [:]

    init(
        rootDirectory: URL,
        isSupported: Bool,
        files: [SpeakerLabelModelFile] = SpeakerLabelModel.files,
        download: @escaping SpeakerLabelModelInstaller.Download = SpeakerLabelModelInstaller.urlSessionDownload,
        now: @escaping () -> Date = Date.init,
        analyze: Analyze? = nil
    ) {
        self.now = now
        store = SpeakerLabelStore(directory: rootDirectory.appendingPathComponent(
            Self.notesFolderName, isDirectory: true))
        let modelStore = SpeakerLabelModelStore(
            rootDirectory: rootDirectory.appendingPathComponent("Models", isDirectory: true), files: files)
        self.modelStore = modelStore
        installer = SpeakerLabelModelInstaller(store: modelStore, download: download)
        self.isSupported = isSupported
        self.analyze = analyze ?? { audio, language, progress in
            guard let runtime = SpeakerLabelRuntime.bundled() else { throw SpeakerLabelRuntimeError.unavailable }
            return try await runtime.timeline(
                audioURL: audio, models: modelStore, languageCode: language, progress: progress)
        }
        model = isSupported && modelStore.isInstalled ? .installed : .notInstalled
        hasPartialModel = modelStore.hasPartial
    }

    // MARK: Reading

    /// The labels that fit `transcript`. Nil while there are none, or while
    /// they are being fitted to a transcript that just changed.
    func labels(for noteID: UUID, transcript: String) -> NoteSpeakerLabels? {
        fitted[noteID].flatMap { $0.fits(transcript) ? $0 : nil }
    }

    /// The labels are being moved to a transcript that just changed.
    func isFitting(_ noteID: UUID) -> Bool { fitting[noteID] != nil }

    /// The labels shown with `transcript`, read now for a note that may not be
    /// on screen (MCP `get_note`, #973): the saved labels, fitted to it when
    /// the text changed since they were saved. Nil when there are none, when
    /// they're hidden, or when they can't be fitted.
    func shownLabels(for noteID: UUID, transcript: String) -> NoteSpeakerLabels? {
        load(noteID)
        // What is saved is current, also while labels from another device
        // are still being put on screen.
        guard let saved = stored[noteID]?.labels, !saved.isHidden else { return nil }
        if saved.fits(transcript) { return saved }
        guard var labels = base(for: noteID)?.fitted(to: transcript) else { return nil }
        labels.isHidden = false
        return labels
    }

    func hasLabels(_ noteID: UUID) -> Bool { stored[noteID]?.labels != nil }

    /// The labels for a transcript that may have just changed, once they fit.
    func fittedLabels(for noteID: UUID, transcript: String) async -> NoteSpeakerLabels? {
        load(noteID)
        if let labels = labels(for: noteID, transcript: transcript) { return labels }
        guard let base = base(for: noteID) else { return nil }
        return await Task.detached(priority: .userInitiated) { base.fitted(to: transcript) }.value
    }

    /// Reads a note's saved labels once, so `hasLabels` is right from the
    /// first time the note shows.
    func load(_ noteID: UUID) {
        guard loaded.insert(noteID).inserted, let saved = store.load(noteID) else { return }
        stored[noteID] = saved
    }

    /// What labels are fitted from when the text changes.
    private func base(for noteID: UUID) -> NoteSpeakerLabels? { (bases[noteID] ?? stored[noteID])?.labels }

    /// The note was saved. When its text changed, the labels are saved again
    /// for the new text: they hold a copy of it, which must not keep or sync
    /// what the person deleted.
    func noteSaved(_ noteID: UUID) {
        Task {
            load(noteID)
            guard let record = stored[noteID], let base = bases[noteID] ?? stored[noteID], base.labels != nil,
                  let transcript = host?.transcript(noteID), record.labels?.fits(transcript) != true else { return }
            let date = now()
            let fitted = await Task.detached(priority: .utility) {
                var record = record
                record.fitLabels(to: transcript, from: base, at: date)
                return record
            }.value
            // A later save has a task of its own.
            guard stored[noteID] == record, host?.transcript(noteID) == transcript, fitted != record,
                  write(fitted, for: noteID) else { return }
            bases[noteID] = base
            stored[noteID] = fitted
        }
    }

    /// Loads a note's labels, or fits them to a changed transcript.
    func update(_ noteID: UUID, transcript: String) {
        load(noteID)
        guard let base = base(for: noteID) else { return }
        // Also ends fitting to a text that was there in between.
        guard fitted[noteID]?.fits(transcript) != true else { return fitting[noteID] = nil }
        if base.fits(transcript) {
            fitted[noteID] = base
            fitting[noteID] = nil
            return
        }
        func isWaiting() -> Bool { fitting[noteID].map { $0.utf16.elementsEqual(transcript.utf16) } ?? false }
        guard !isWaiting() else { return }
        fitting[noteID] = transcript
        Task {
            let result = await Task.detached(priority: .userInitiated) { base.fitted(to: transcript) }.value
            // Only the newest transcript's answer, for labels that are still
            // the ones it started from.
            guard isWaiting() else { return }
            fitting[noteID] = nil
            guard self.base(for: noteID) == base else { return update(noteID, transcript: transcript) }
            if let result { fitted[noteID] = result }
        }
    }

    /// Labels fitted to a transcript the note doesn't have yet, and the ones
    /// they were fitted from.
    private struct Ahead {
        let labels: NoteSpeakerLabels
        let base: NoteSpeakerLabels
    }

    /// The note's labels on a transcript waiting to be chosen (#985), kept
    /// for `showAhead`.
    func fitAhead(_ noteID: UUID, to transcript: String) async -> NoteSpeakerLabels? {
        load(noteID)
        guard let base = base(for: noteID) else { return nil }
        let labels = await Task.detached(priority: .userInitiated) { base.fitted(to: transcript) }.value
        // An older fitting that ends late doesn't replace the newest one.
        if !Task.isCancelled, self.base(for: noteID) == base {
            ahead[noteID] = labels.map { Ahead(labels: $0, base: base) }
        }
        return labels
    }

    /// Shows them once the note has that transcript, instead of plain text
    /// until it's fitted again. Nothing happens when the note's labels changed
    /// meanwhile: `update` then fits the new ones.
    func showAhead(_ noteID: UUID) {
        guard let ahead = ahead.removeValue(forKey: noteID), base(for: noteID) == ahead.base else { return }
        fitting[noteID] = nil
        fitted[noteID] = ahead.labels
    }

    func name(of speaker: NoteSpeakerLabels.Speaker?) -> String { Self.name(of: speaker) }

    nonisolated static func name(of speaker: NoteSpeakerLabels.Speaker?) -> String {
        NoteSpeakerLabels.name(of: speaker) { localizedCatalogString($0) }
    }

    /// Reads other notes' label files, so not on the main thread.
    func recentNames(excluding noteID: UUID) async -> [(name: String, noteID: UUID)] {
        let store = store
        return await Task.detached(priority: .userInitiated) {
            store.recentNames(excluding: noteID)
        }.value
    }

    // MARK: Correcting

    /// Applies a correction to the labels on screen and saves it. Returns
    /// the labels to put back to undo it, or nil when nothing changed, the
    /// labels don't fit `transcript`, or it couldn't be saved
    /// (`failedChanges`).
    @discardableResult
    func edit(_ noteID: UUID, transcript: String, _ change: (inout NoteSpeakerLabels) -> Void) -> Undo? {
        guard !receiving.contains(noteID), var current = stored[noteID], let saved = current.labels,
              var labels = labels(for: noteID, transcript: transcript) else { return nil }
        let before = Undo(labels: saved, run: runs[noteID, default: 0])
        change(&labels)
        guard labels != fitted[noteID] else { return nil }
        current.setLabels(labels, at: now())
        return set(current, for: noteID) ? before : nil
    }

    /// Saves what was typed in a turn. Returns the note's new transcript, or
    /// nil when there is none to save: nothing changed, or the transcript was
    /// replaced meanwhile and what was typed belongs to the old one.
    func type(_ text: String, in turn: UUID, of noteID: UUID, transcript: String) -> String? {
        guard var labels = labels(for: noteID, transcript: transcript) else { return nil }
        labels.replaceText(of: turn, with: text)
        guard labels.transcript != transcript else { return nil }
        if receiving.contains(noteID) {
            // The received labels are fitted to what was typed.
            fitted[noteID] = labels
        } else if labels.turns.isEmpty {
            // Every word is gone, and the labels with them: the note is an
            // empty one to type in or to transcribe again.
            removeLabels(noteID)
        } else if var current = stored[noteID] {
            current.setLabels(labels, at: now())
            if write(current, for: noteID) {
                show(current, for: noteID)
            } else {
                // The text is the note's, so it's kept either way. The saved
                // labels are fitted to it when the note opens next.
                fitted[noteID] = labels
            }
        }
        return labels.transcript
    }

    /// Puts labels back, fitted to the transcript as it is now. The ones on
    /// screen stay until then, and what the summary used stays recorded. It
    /// undoes a correction, so speakers hidden since stay hidden (#977).
    func restore(_ undo: Undo, for noteID: UUID, transcript: String) {
        guard undo.run == runs[noteID, default: 0] else { return }
        var previous = undo.labels
        let current = stored[noteID] ?? NoteSpeakerRecord()
        if let labels = current.labels { previous.isHidden = labels.isHidden }
        if previous.fits(transcript) {
            return replaceLabels(of: current, with: previous, for: noteID)
        }
        // The last turn was cleared, and the labels went with it.
        guard current.labels != nil else { return }
        Task {
            let result = await Task.detached(priority: .userInitiated) { [previous] in previous.fitted(to: transcript) }.value
            // Another correction since wins.
            guard let result, let latest = stored[noteID], latest.labels == current.labels else { return }
            replaceLabels(of: latest, with: result, for: noteID)
            if let transcript = host?.transcript(noteID) { update(noteID, transcript: transcript) }
        }
    }

    /// What `restore` puts back later.
    func undoPoint(_ noteID: UUID, transcript: String) -> Undo? {
        labels(for: noteID, transcript: transcript).map { Undo(labels: $0, run: runs[noteID, default: 0]) }
    }

    private func replaceLabels(of record: NoteSpeakerRecord, with labels: NoteSpeakerLabels, for noteID: UUID) {
        var record = record
        record.setLabels(labels, at: now())
        set(record, for: noteID)
    }

    /// How many speakers a note with hidden labels has. From the saved
    /// labels, so it doesn't come and go while the transcript is typed in.
    func hiddenSpeakerCount(_ noteID: UUID) -> Int? {
        stored[noteID]?.labels.flatMap { $0.isHidden ? $0.speakers.count : nil }
    }

    func setHidden(_ isHidden: Bool, for noteID: UUID) {
        guard var current = stored[noteID], var labels = current.labels, labels.isHidden != isHidden else { return }
        labels.isHidden = isHidden
        current.setLabels(labels, at: now())
        guard write(current, for: noteID) else { return failed(.save, noteID) }
        stored[noteID] = current
        fitted[noteID]?.isHidden = isHidden
        if var base = bases[noteID], var labels = base.labels {
            labels.isHidden = isHidden
            base.setLabels(labels, at: now())
            bases[noteID] = base
        }
    }

    /// The note goes back to its plain transcript, as before its speakers
    /// were found. False when they couldn't be deleted, and stay.
    @discardableResult
    func removeLabels(_ noteID: UUID) -> Bool {
        guard var current = stored[noteID], current.labels != nil else { return true }
        // What stays says when they were deleted, so a copy from another
        // device doesn't bring them back.
        current.setLabels(nil, at: now())
        guard write(current, for: noteID) else {
            failed(.delete, noteID)
            return false
        }
        show(current, for: noteID)
        return true
    }

    /// The note's labels as they sync.
    nonisolated func syncedData(_ noteID: UUID) -> Data? { store.data(noteID) }

    /// Saves labels that came from another device. The ones on screen change
    /// right after, once the note itself is saved too.
    func receive(_ data: Data, for noteID: UUID) throws {
        try store.save(data, for: noteID)
        guard loaded.contains(noteID), let record = NoteSpeakerRecord(data: data) else { return }
        // At once, so nothing saved from here on is made from the old ones.
        let before = stored.updateValue(record, forKey: noteID)
        guard record.labels != before?.labels else { return }
        bases[noteID] = nil
        receiving.insert(noteID)
        Task { showReceived(noteID) }
    }

    private func showReceived(_ noteID: UUID) {
        guard receiving.contains(noteID) else { return }
        // New turns would leave no place for what was typed just now.
        Self.askToSaveTyping(in: noteID)
        receiving.remove(noteID)
        // Earlier undo steps would take the other device's change away.
        runs[noteID, default: 0] += 1
        fitted[noteID] = nil
        fitting[noteID] = nil
        if let transcript = host?.transcript(noteID) { update(noteID, transcript: transcript) }
    }

    private func drop(_ noteID: UUID) {
        stored[noteID] = nil
        bases[noteID] = nil
        receiving.remove(noteID)
        fitted[noteID] = nil
        fitting[noteID] = nil
    }

    /// The speakers a summary that was just made used
    /// (`NoteSpeakerLabels.summarySpeakers`).
    func summaryMade(_ noteID: UUID, speakers: [String]?) {
        load(noteID)
        var current = stored[noteID] ?? NoteSpeakerRecord()
        // Deleted while the summary was made: only that some were used.
        let speakers = current.labels == nil ? speakers.map { _ in [] } : speakers
        current.setSummarySpeakers(speakers, at: now())
        guard current != stored[noteID] ?? NoteSpeakerRecord() else { return }
        stored[noteID] = current
        // Only decides a notice, so a failure isn't told.
        write(current, for: noteID)
    }

    /// The speakers were named or corrected after the summary used them.
    func summarySpeakersChanged(_ noteID: UUID, transcript: String) -> Bool {
        guard let record = stored[noteID], let labels = labels(for: noteID, transcript: transcript)
        else { return false }
        return record.summarySpeakersChanged(now: labels)
    }

    /// Dismisses the notice that they changed.
    func acceptSummarySpeakers(_ noteID: UUID, transcript: String) {
        guard let labels = labels(for: noteID, transcript: transcript) else { return }
        summaryMade(noteID, speakers: labels.summarySpeakers)
    }

    /// Saves labels, then shows them. When they can't be saved, the ones on
    /// screen stay, so nothing there is gone after a restart.
    @discardableResult
    private func set(_ value: NoteSpeakerRecord, for noteID: UUID) -> Bool {
        guard write(value, for: noteID) else {
            failed(.save, noteID)
            return false
        }
        show(value, for: noteID)
        return true
    }

    private func show(_ value: NoteSpeakerRecord, for noteID: UUID) {
        receiving.remove(noteID)
        stored[noteID] = value
        bases[noteID] = nil
        fitted[noteID] = value.labels
        fitting[noteID] = nil
    }

    @discardableResult
    private func write(_ value: NoteSpeakerRecord, for noteID: UUID) -> Bool {
        do {
            try store.save(value, for: noteID)
            host?.changed(noteID)
            return true
        } catch {
            print("Could not save speaker labels")
            return false
        }
    }

    private func failed(_ failure: StorageFailure, _ noteID: UUID) {
        failedChanges[noteID] = FailedChange(failure: failure, count: (failedChanges[noteID]?.count ?? 0) + 1)
    }

    // MARK: Labelling

    func isBusy(_ noteID: UUID) -> Bool { work[noteID] != nil }

    func isWaitingForModel(_ noteID: UUID) -> Bool { waitingForModel.contains(noteID) }

    func dismissNotice(_ noteID: UUID) { notices[noteID] = nil }

    /// Finds the note's speakers, downloading the models first when they
    /// aren't here.
    func start(_ noteID: UUID) {
        guard isSupported, work[noteID] == nil else { return }
        notices[noteID] = nil
        work[noteID] = Work(progress: nil)
        guard model == .installed else {
            waitingForModel.insert(noteID)
            if installTask == nil {
                installModel()
                installIsForNotes = true
            }
            return
        }
        let previous = lastRun
        let task = Task { [weak self] in
            await previous?.value
            await self?.run(noteID)
        }
        tasks[noteID] = task
        lastRun = task
    }

    func cancel(_ noteID: UUID) {
        if waitingForModel.remove(noteID) != nil, waitingForModel.isEmpty, installIsForNotes { cancelModelInstall() }
        tasks.removeValue(forKey: noteID)?.cancel()
        // The next note waits for this run to end, so its download does too.
        if downloadingAudio.remove(noteID) != nil { host?.cancelAudioDownload(noteID) }
        work[noteID] = nil
    }

    /// Speakers were turned off in Settings: notes waiting for the model
    /// don't start later.
    func cancelWaiting() {
        for id in waitingForModel { cancel(id) }
    }

    private func run(_ noteID: UUID) async {
        guard !Task.isCancelled, let host else { return }
        let task = tasks[noteID]
        // A cancelled run may end after the same note started again.
        var isCurrent: Bool { !Task.isCancelled && tasks[noteID] == task && work[noteID] != nil }
        host.holdAudio(noteID, true)
        defer {
            host.holdAudio(noteID, false)
            if tasks[noteID] == task {
                tasks[noteID] = nil
                work[noteID] = nil
            }
        }
        // A download someone else started isn't this run's to cancel.
        if !host.isDownloadingAudio(noteID) { downloadingAudio.insert(noteID) }
        // Someone else's download goes on after a cancel, but the next note
        // doesn't wait for it.
        let waiting = AsyncStream<URL?> { continuation in
            let request = Task {
                // Cancelled before it began: no download starts.
                if !Task.isCancelled { continuation.yield(await host.audio(noteID)) }
                continuation.finish()
            }
            continuation.onTermination = { if case .cancelled = $0 { request.cancel() } }
        }
        var audio: URL?
        for await url in waiting { audio = url }
        if isCurrent { downloadingAudio.remove(noteID) }
        guard let audio else {
            if isCurrent { notices[noteID] = .failed }
            return
        }
        guard isCurrent else { return }
        work[noteID]?.progress = 0
        let timeline: SpeakerTimeline
        do {
            timeline = try await analyze(audio, host.languageCode(noteID)) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self, tasks[noteID] == task, let shown = work[noteID]?.progress,
                          progress > shown else { return }
                    work[noteID]?.progress = progress
                }
            }
        } catch {
            if isCurrent { notices[noteID] = .failed }
            return
        }
        guard isCurrent else { return }
        // The transcript as it is now: it may have changed meanwhile.
        Self.askToSaveTyping(in: noteID)
        guard isCurrent, let transcript = host.transcript(noteID) else { return }
        let outcome = await Task.detached(priority: .userInitiated) {
            NoteSpeakerLabels.make(transcript: transcript, timeline: timeline)
        }.value
        guard isCurrent, host.transcript(noteID) != nil else { return }
        Self.askToSaveTyping(in: noteID)
        switch outcome {
        case .labels(let labels):
            load(noteID)
            var record = stored[noteID] ?? NoteSpeakerRecord()
            record.setLabels(labels, at: self.now())
            // A notice, not a toast: the person may be in another note by now.
            guard write(record, for: noteID) else { return notices[noteID] = .failed }
            show(record, for: noteID)
            runs[noteID, default: 0] += 1
            if let now = host.transcript(noteID) { update(noteID, transcript: now) }
        case .singleSpeaker:
            // Labels someone already has stay; nothing better was found.
            notices[noteID] = .singleSpeaker
        case .noMatch:
            notices[noteID] = .failed
        }
    }

    // MARK: The note's life

    func forget(_ noteID: UUID) {
        cancel(noteID)
        notices[noteID] = nil
        failedChanges[noteID] = nil
        loaded.remove(noteID)
        // The note is gone. A file that stays is removed at the next launch.
        try? store.delete(noteID)
        drop(noteID)
    }

    /// When the app quits: the helper mustn't keep running without it.
    func stopAll() {
        isStopping = true
        for id in Array(work.keys) { cancel(id) }
        installTask?.cancel()
    }

    // MARK: The models

    func installModel() {
        guard isSupported, installTask == nil else { return }
        guard model != .installed else { return }
        modelError = nil
        installIsForNotes = false
        model = .downloading(bytes: 0)
        installTask = Task { [weak self, installer] in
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
        let wasCancelled = installTask?.isCancelled ?? true
        installTask = nil
        let waiting = waitingForModel
        waitingForModel = []
        // Someone who cancels wants the space back.
        if wasCancelled, !isStopping { modelStore.deletePartial() }
        hasPartialModel = modelStore.hasPartial
        model = modelStore.isInstalled ? .installed : .notInstalled
        for id in waiting { work[id] = nil }
        // Notes still waiting after a cancel asked for it since.
        if model == .installed || (wasCancelled && !isStopping) {
            for id in waiting { start(id) }
        } else if !wasCancelled {
            let error = (result.failure as? SpeakerLabelModelInstallError) ?? .download
            modelError = error
            for id in waiting { notices[id] = .modelDownloadFailed(error) }
        }
    }

    func cancelModelInstall() {
        guard let installTask else { return }
        installTask.cancel()
        // Also those that asked again since an earlier cancel.
        for id in waitingForModel { work[id] = nil }
        waitingForModel = []
    }

    /// Also what a failed download left. Labels already made stay.
    func deleteModel() {
        guard installTask == nil, work.isEmpty else { return }
        try? modelStore.delete()
        hasPartialModel = modelStore.hasPartial
        modelError = nil
        model = modelStore.isInstalled ? .installed : .notInstalled
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
