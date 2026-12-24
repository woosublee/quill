import AppKit
import Foundation
import Network
import QuillNoteSyncCore

/// The Mac's side of the shared Drive engine (woosublee/quill#1009): it
/// stands where `NoteSyncCloudKitEngine` does for the controller and the
/// audio downloader.
extension NoteSyncDriveEngine: NoteSyncEngineHandle, NoteAudioPartFetching {
    /// The adapter is given when the engine is made
    /// (`NoteSyncDriveSetup.engine`); without it nothing would sync.
    func attach(_ coordinator: NoteSyncCoordinator) {
        guard let adapter = sink as? NoteSyncDriveCoordinatorSink else {
            assertionFailure("A Drive engine made without its coordinator adapter")
            print("[NoteSync] Drive engine has no coordinator adapter")
            return
        }
        adapter.attach(coordinator)
    }

    func notesWaitingToGoUp() -> (text: Set<UUID>, audio: Set<UUID>) {
        (Set(pendingNoteSaves()), Set(pendingAudioSaves().map(\.noteID)))
    }
}

/// Hands the engine's reports to the coordinator, and tells the
/// controller what changed, as the CloudKit engine does.
final class NoteSyncDriveCoordinatorSink: NoteSyncDriveEngineSink, @unchecked Sendable {
    private let events: NoteSyncEngineEvents
    private let lock = NSLock()
    nonisolated(unsafe) private weak var storedCoordinator: NoteSyncCoordinator?

    nonisolated init(events: NoteSyncEngineEvents) {
        self.events = events
    }

    nonisolated func attach(_ coordinator: NoteSyncCoordinator) {
        lock.withLock { storedCoordinator = coordinator }
    }

    private var coordinator: NoteSyncCoordinator? {
        lock.withLock { storedCoordinator }
    }

    /// No coordinator: what arrived is read again next time.
    func handleFetched(_ records: [NoteSyncFetched], deletions: [UUID]) -> NoteSyncDriveApplied {
        guard let change = coordinator?.handleFetched(records, deletions: deletions) else {
            return NoteSyncDriveApplied(notTaken: true)
        }
        if change != NoteSyncRemoteChange() { events.remoteChange(change) }
        return NoteSyncDriveApplied(changed: change.changed, skippedNotes: change.skippedNotes, notTaken: change.notTaken)
    }

    func handleNotesComing(_ ids: Set<UUID>) { coordinator?.handleNotesComing(ids) }
    func handleEngineBusy(_ isBusy: Bool) { coordinator?.handleEngineBusy(isBusy) }
    func handleFetchFinished(pending: Int) { coordinator?.handleFetchFinished(pending: pending) }
    func outgoing(for id: UUID) -> NoteSyncOutgoing? { coordinator?.outgoing(for: id) }
    func handleSaved(id: UUID, systemFields: Data) { coordinator?.handleSaved(id: id, systemFields: systemFields) }
    func handleDeleted(id: UUID) { coordinator?.handleDeleted(id: id) }
    func handleSendFailures(_ failures: [NoteSyncSendFailure]) { coordinator?.handleSendFailures(failures) }
    func handleChangesWentThrough() { coordinator?.handleChangesWentThrough() }
    func handleSendApplied() { coordinator?.handleSendApplied() }
    func handleZoneDeleted() { coordinator?.handleZoneDeleted() }
    func handleNetworkChange(isOnline: Bool) { coordinator?.handleNetworkChange(isOnline: isOnline) }
    func notesWithSyncTags() -> [UUID: Data]? { coordinator?.notesWithSyncTags() }
    func outgoingAudio(for part: NoteAudioPartID) -> NoteSyncOutgoingAudio? { coordinator?.outgoingAudio(for: part) }
    func handleAudioPartSaved(_ part: NoteAudioPartID) async { await coordinator?.handleAudioPartSaved(part) }
    func handleAudioSendFailures(_ failures: [NoteAudioSendFailure]) { coordinator?.handleAudioSendFailures(failures) }
    func handleAudioPartDeleted(_ part: NoteAudioPartID) { coordinator?.handleAudioPartDeleted(part) }
}

/// Runs the engine every 30 seconds while Quill is the active app and every
/// five minutes otherwise, as soon as it becomes active, after the Mac
/// wakes, and when the network comes back. Call on the main thread.
final class NoteSyncDriveMacWakeups: NoteSyncDriveWakeups {
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var activeObservers: [NSObjectProtocol] = []
    private var pathMonitor: NWPathMonitor?
    private var fire: (@Sendable () -> Void)?

    func start(_ fire: @escaping @Sendable () -> Void) {
        self.fire = fire
        schedule(isActive: NSApp?.isActive ?? false)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in fire() }
        activeObservers = [
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.schedule(isActive: true)
                    fire()
                }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule(isActive: false) }
            },
        ]
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            if path.status == .satisfied { fire() }
        }
        monitor.start(queue: DispatchQueue(label: "com.woosublee.quill.note-sync.drive-network"))
        pathMonitor = monitor
    }

    /// The repeating fetch at the interval for Quill in front or behind.
    private func schedule(isActive: Bool) {
        guard let fire else { return }
        let interval = NoteSyncDriveEngine.fetchInterval(isActive: isActive)
        if let timer, timer.isValid, timer.timeInterval == interval { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { _ in fire() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        fire = nil
        for observer in activeObservers { NotificationCenter.default.removeObserver(observer) }
        activeObservers = []
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }
}
