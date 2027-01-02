import Combine
import Foundation

/// A note whose recording is in the sync place and not on this device.
public struct NoteAudioOnlyInICloud: Equatable, Hashable, Sendable {
    public let id: UUID
    /// The marker's byte count.
    public let bytes: Int64

    public init(id: UUID, bytes: Int64) {
        self.id = id
        self.bytes = bytes
    }
}

/// What a failed Turn Off and Delete says when an app keeps its reason
/// elsewhere (the Mac's controller does).
public struct NoteAudioDeleteFailed: Equatable, Sendable {
    public init() {}
}

/// Turn Off and Delete, keeping every recording, for both apps (#836,
/// #1010): downloads the recordings that are only in the sync place, one
/// at a time, and runs the delete only once none is left. A fetch is the
/// cheap first step, but it may not reach the server (#562), so an empty
/// list read after it isn't enough: the place's own list is the gate
/// (`confirmWithICloud`, #839). The delete runs only when that answers
/// safe and the list read after it is still empty, with no await in
/// between. One runs at a time.
///
/// `run(asksBeforeDownloading: true)` is the same check for a press made
/// with nothing listed here: it deletes when the place answers safe, and
/// stops with `.foundRecordings` when a recording turned up, so the user
/// is asked before anything downloads.
///
/// `run(then: .turnOff)` is a plain Turn Off Sync keeping every recording
/// here (#1007): the same downloads, then sync turns off. Nothing is
/// deleted, so an empty list read after a fetch is enough: the place isn't asked.
///
/// `DeleteFailure` is what the app's delete says when it didn't finish.
@MainActor
public final class NoteAudioDownloadRun<DeleteFailure: Equatable & Sendable>: ObservableObject {
    public struct Work {
        /// False when recordings can't be fetched now: sync is paused with
        /// no engine to download with (#838).
        public var canDownload: @MainActor () -> Bool
        /// Read again before every download and before the delete. Nil: can't be read.
        public var recordingsOnlyInICloud: @MainActor () async -> [NoteAudioOnlyInICloud]?
        /// Asks sync to fetch and returns once what it fetched is applied
        /// here; false with sync not running or when the fetch failed.
        /// True doesn't mean the place was asked (#562): `confirmWithICloud`
        /// asks before the delete.
        public var refresh: @MainActor () async -> Bool
        /// Asks the place itself which recordings it holds and merges what
        /// this device lacked (#839). Called only when the list read after
        /// a fetch is empty.
        public var confirmWithICloud: @MainActor () async -> NoteAudioICloudDeleteCheck.Verdict
        public var freeBytes: @MainActor () -> Int64?
        public var download: @MainActor (UUID) async -> DownloadResult
        public var cancelDownload: @MainActor (UUID) -> Void
        /// The app's Turn Off and Delete; nil when it finished.
        public var deleteFromICloud: @MainActor () async -> DeleteFailure?
        /// The app's plain Turn Off Sync; false when it failed.
        public var turnOff: @MainActor () async -> Bool

        public init(
            canDownload: @escaping @MainActor () -> Bool,
            recordingsOnlyInICloud: @escaping @MainActor () async -> [NoteAudioOnlyInICloud]?,
            refresh: @escaping @MainActor () async -> Bool,
            confirmWithICloud: @escaping @MainActor () async -> NoteAudioICloudDeleteCheck.Verdict,
            freeBytes: @escaping @MainActor () -> Int64?,
            download: @escaping @MainActor (UUID) async -> DownloadResult,
            cancelDownload: @escaping @MainActor (UUID) -> Void,
            deleteFromICloud: @escaping @MainActor () async -> DeleteFailure?,
            turnOff: @escaping @MainActor () async -> Bool
        ) {
            self.canDownload = canDownload
            self.recordingsOnlyInICloud = recordingsOnlyInICloud
            self.refresh = refresh
            self.confirmWithICloud = confirmWithICloud
            self.freeBytes = freeBytes
            self.download = download
            self.cancelDownload = cancelDownload
            self.deleteFromICloud = deleteFromICloud
            self.turnOff = turnOff
        }
    }

    /// One recording's download.
    public enum DownloadResult: Equatable, Sendable {
        case downloaded
        /// Not downloaded, or stopped, because cellular data is off for
        /// recordings (the iPhone, #366). Not a failure.
        case waitingForWiFi
        case failed
    }

    /// What the run does once every recording is here.
    public enum Ending: Equatable, Sendable {
        case delete
        case turnOff
    }

    public enum Phase: Equatable, Sendable {
        case idle
        /// Fetching: first, and each time the list went empty.
        case checking
        /// `done` finished; `total` is `done` plus what is still only in the place.
        case downloading(done: Int, total: Int, current: UUID)
        case deleting
        /// The plain turn-off, after the downloads.
        case turningOff
    }

    public enum Outcome: Equatable, Sendable {
        case deleted
        /// The delete ran and didn't finish, for this reason.
        case deleteFailed(DeleteFailure)
        case turnedOff
        case turnOffFailed
        case notEnoughSpace(shortBy: Int64)
        case downloadFailed
        /// Downloads stopped to wait for Wi-Fi (#366); nothing was deleted,
        /// and recordings already downloaded stay.
        case waitingForWiFi
        case cannotCheck
        /// Sync is paused with nothing to download with; nothing was tried.
        case syncPaused
        case cancelled
        case alreadyRunning
        /// Only from `run(asksBeforeDownloading: true)`: recordings that
        /// are only in the place turned up; nothing was downloaded or deleted.
        case foundRecordings
    }

    /// How long the fetch that starts a run may take.
    public static var fetchTimeLimit: TimeInterval { 60 }

    @Published public private(set) var phase: Phase = .idle
    /// The last run's outcome when it needs saying: `.deleteFailed`,
    /// `.turnOffFailed`, `.notEnoughSpace`, `.downloadFailed`,
    /// `.waitingForWiFi`, `.cannotCheck`, `.syncPaused`, `.foundRecordings`.
    /// Stays until dismissed, so it shows even if Settings was closed meanwhile.
    @Published public private(set) var notice: Outcome?
    @Published public private(set) var isRunning = false
    /// What the running or last run ends with, for its copy.
    @Published public private(set) var ending: Ending = .delete

    private let work: Work
    private var cancelRequested = false

    public init(work: Work) {
        self.work = work
    }

    @discardableResult
    public func run(asksBeforeDownloading: Bool = false, then ending: Ending = .delete) async -> Outcome {
        guard !isRunning else { return .alreadyRunning }
        isRunning = true
        self.ending = ending
        // A turn-off deletes nothing, so it never stops to ask.
        let asksBeforeDownloading = asksBeforeDownloading && ending == .delete
        cancelRequested = false
        notice = nil
        guard work.canDownload() else { return finish(.syncPaused) }

        var tried = Set<UUID>()
        var done = 0
        // True when the next list read follows a fetch: what this device has
        // fetched may miss a recording another device just left only in the place.
        var fetchFirst = true
        gathering: while true {
            if fetchFirst {
                phase = .checking
                let fetched = await work.refresh()
                if cancelRequested { return finish(.cancelled) }
                // Nothing was being downloaded when only checking.
                if !fetched { return finish(asksBeforeDownloading ? .cannotCheck : .downloadFailed) }
            }
            let read = await work.recordingsOnlyInICloud()
            if cancelRequested { return finish(.cancelled) }
            guard var listed = read else { return finish(.cannotCheck) }
            if listed.isEmpty {
                // Only an empty list read straight after a fetch asks the place.
                guard fetchFirst else {
                    fetchFirst = true
                    continue
                }
                // Nothing is deleted: what this device fetched is enough.
                if ending == .turnOff { break gathering }
                // Still `.checking`, set for the fetch just done.
                let verdict = await work.confirmWithICloud()
                if cancelRequested { return finish(.cancelled) }
                let reread = await work.recordingsOnlyInICloud()
                if cancelRequested { return finish(.cancelled) }
                guard let after = reread else { return finish(.cannotCheck) }
                switch verdict {
                case .cannotBeSure:
                    return finish(.cannotCheck)
                case .safeToDelete:
                    // The only way out to the delete, which follows this
                    // read with no await in between.
                    if after.isEmpty { break gathering }
                case .download(let ids):
                    // Each recording the place names must be listed to be downloaded.
                    let listedIDs = Set(after.map(\.id))
                    guard !after.isEmpty, ids.isSubset(of: listedIDs) else {
                        return finish(.cannotCheck)
                    }
                }
                listed = after
            }
            if asksBeforeDownloading { return finish(.foundRecordings) }
            fetchFirst = false
            let summary = NoteAudioICloudOnlySummary(markerBytes: listed.map(\.bytes))
            if case .short(let by) = NoteAudioICloudDeletePolicy.space(
                neededBytes: summary.bytes, freeBytes: work.freeBytes()
            ) {
                return finish(.notEnoughSpace(shortBy: by))
            }
            // A recording already tried that is still listed won't get better.
            guard let next = listed.first(where: { !tried.contains($0.id) }) else {
                return finish(.downloadFailed)
            }
            tried.insert(next.id)
            phase = .downloading(done: done, total: done + listed.count, current: next.id)
            let downloaded = await work.download(next.id)
            if cancelRequested { return finish(.cancelled) }
            switch downloaded {
            case .downloaded: break
            case .waitingForWiFi: return finish(.waitingForWiFi)
            case .failed: return finish(.downloadFailed)
            }
            done += 1
        }

        // A backstop: every await above already checks for Cancel.
        if cancelRequested { return finish(.cancelled) }
        if ending == .turnOff {
            phase = .turningOff
            let turnedOff = await work.turnOff()
            return finish(turnedOff ? .turnedOff : .turnOffFailed)
        }
        phase = .deleting
        guard let failure = await work.deleteFromICloud() else { return finish(.deleted) }
        return finish(.deleteFailed(failure))
    }

    /// Stops the run: the current download stops, and a fetch running ends
    /// the run when it returns. Does nothing once the delete began.
    public func cancel() {
        switch phase {
        case .checking:
            cancelRequested = true
        case .downloading(_, _, let current):
            cancelRequested = true
            work.cancelDownload(current)
        case .idle, .deleting, .turningOff:
            return
        }
    }

    public func dismissNotice() {
        notice = nil
    }

    /// What is only in the place couldn't be read before the press: says
    /// so with nothing downloaded or deleted (left alone while a run runs).
    /// Only Turn Off and Delete calls it, so the notice reads as the delete's.
    public func reportCannotCheck() {
        guard !isRunning else { return }
        ending = .delete
        notice = .cannotCheck
    }

    private func finish(_ outcome: Outcome) -> Outcome {
        phase = .idle
        isRunning = false
        switch outcome {
        case .deleteFailed, .turnOffFailed, .notEnoughSpace, .downloadFailed, .waitingForWiFi, .cannotCheck,
             .syncPaused, .foundRecordings:
            notice = outcome
        case .deleted, .turnedOff, .cancelled, .alreadyRunning:
            break
        }
        return outcome
    }

    /// Free space for a user's own files on the volume holding `url`
    /// (`volumeAvailableCapacityForImportantUsage`); nil when it can't be read.
    public nonisolated static func freeBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}
