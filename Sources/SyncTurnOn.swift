import Combine
import SwiftUI
import QuillDesignTokens
import QuillNoteSyncCore

/// Turning sync on after choosing a place (iCloud or Google Drive, #1007),
/// for Settings › Sync and setup (#1029): both take the same path, with the
/// same guard against moving away from recordings and the same sign-in.
@MainActor
final class SyncTurnOnModel: ObservableObject {
    @Published var chosenPlace: NoteSyncDestination = .iCloud
    /// The choice is on screen.
    @Published private(set) var isChoosingPlace = false
    /// The choice closed and the place is turning on: the switch stays on
    /// until it is on (or failed), with no blink to off in between.
    @Published private(set) var isStartingSync = false
    /// Google's sign-in is open in the browser.
    @Published private var signIn: Task<Void, Never>?
    @Published var signInFailed = false
    @Published private(set) var turnOnFailure: NoteSyncTurnOnFailure?
    /// The place a failed turn-on tried, for its alert: the choice itself
    /// goes back to the last place at once.
    @Published private(set) var failedPlace: NoteSyncDestination?
    @Published private(set) var noteCount = 0
    @Published private(set) var audioBytes: Int64 = 0
    /// Recordings only in the last place, read when the choice opens: moving
    /// to the other place would lose them (Optimize Storage). Nil when note
    /// history can't be opened, so they can't be counted.
    @Published private var recordingsOnlyInPlace: Int? = 0
    /// Which sign-in may still turn sync on: Cancel or a new one replaces it.
    private var signInAttempt = UUID()

    let controller: NoteSyncController
    private let defaults: UserDefaults
    private var controllerChanges: AnyCancellable?
    private var controllerTurnedOn: AnyCancellable?
    private let signInToDrive: @MainActor () async throws -> GoogleDriveAccount
    private let savedAccount: @MainActor () -> GoogleDriveAccount?
    private let keepAccount: @MainActor (GoogleDriveAccount) throws -> Void
    private let forgetAccount: @MainActor () -> Void

    init(
        controller: NoteSyncController,
        defaults: UserDefaults = .standard,
        signInToDrive: @escaping @MainActor () async throws -> GoogleDriveAccount = {
            try await NoteSyncDriveSetup.signIn()
        },
        savedAccount: @escaping @MainActor () -> GoogleDriveAccount? = { GoogleDriveTokenStore.load() },
        keepAccount: @escaping @MainActor (GoogleDriveAccount) throws -> Void = { try NoteSyncDriveSetup.keep($0) },
        forgetAccount: @escaping @MainActor () -> Void = { NoteSyncDriveSetup.forgetAccount() }
    ) {
        self.savedAccount = savedAccount
        self.keepAccount = keepAccount
        self.forgetAccount = forgetAccount
        self.controller = controller
        self.defaults = defaults
        self.signInToDrive = signInToDrive
        // The blocked reason and the button read the controller too.
        controllerChanges = controller.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        // Turned on in the other window (Settings or setup): this choice is
        // over, with a sign-in that still waits.
        controllerTurnedOn = controller.$isEnabled.dropFirst().filter { $0 }.sink { [weak self] _ in
            guard let self, isChoosingPlace else { return }
            cancelChoosing()
        }
    }

    #if QUILL_DESIGN_SHOTS
    /// The longest text, for a design screenshot (`DesignSceneFixture`).
    func showForPicture(noteCount: Int, audioBytes: Int64, recordingsOnlyInPlace: Int) {
        self.noteCount = noteCount
        self.audioBytes = audioBytes
        self.recordingsOnlyInPlace = recordingsOnlyInPlace
    }
    #endif

    var isSigningIn: Bool { signIn != nil }

    /// Where sync goes while on; the last choice while off.
    private var place: NoteSyncDestination { NoteSyncDestinationPreference.current(defaults) }

    var failedOnDrive: Bool { (failedPlace ?? place) == .googleDrive }

    var canTurnOn: Bool {
        signIn == nil && !isStartingSync && controller.canStartTurningOn && switchBlockedReasonKey == nil
            && (chosenPlace == .iCloud || NoteSyncDriveSetup.isConfigured)
    }

    /// Why the other place can't be chosen yet (the shared `NoteSyncPlaceMove`).
    var switchBlockedReasonKey: String? {
        NoteSyncPlaceMove.blocked(
            moving: place,
            to: chosenPlace,
            audioLeft: controller.audioLeftInICloud,
            audioLeftOnlyInOtherAccounts: controller.audioLeftOnlyInOtherAccounts,
            recordingsOnlyInLast: recordingsOnlyInPlace
        ).map { NoteSyncPlaceMove.copyKey($0, last: place) }
    }

    /// Opens the choice, on the last place unless another is given, with
    /// what would go up.
    func startChoosing(on destination: NoteSyncDestination? = nil) {
        noteCount = controller.syncableNoteCount
        audioBytes = controller.uploadAudioByteCount
        recordingsOnlyInPlace = controller.recordingsOnlyInICloud?.count
        chosenPlace = destination ?? place
        isChoosingPlace = true
    }

    func cancelChoosing() {
        signIn?.cancel()
        signIn = nil
        signInAttempt = UUID()
        isChoosingPlace = false
    }

    func dismissTurnOnFailure() {
        turnOnFailure = nil
        failedPlace = nil
    }

    /// Turns on the chosen place: iCloud at once; Google Drive signs in
    /// first. The place is kept before turning on, which reads it to pick
    /// the engine. A sign-in cancelled or replaced keeps no account.
    func turnOn() {
        let destination = chosenPlace
        // Read again: a recording may have become only in the last place
        // while the choice was open. The warning shows if so.
        recordingsOnlyInPlace = controller.recordingsOnlyInICloud?.count
        guard switchBlockedReasonKey == nil else { return }
        guard destination == .googleDrive else {
            start(destination, account: nil)
            return
        }
        let attempt = UUID()
        signInAttempt = attempt
        signIn = Task { @MainActor in
            let account: GoogleDriveAccount
            do {
                account = try await signInToDrive()
            } catch {
                guard signInAttempt == attempt else { return }
                signIn = nil
                if !(error is CancellationError) && !Task.isCancelled { signInFailed = true }
                return
            }
            guard signInAttempt == attempt, !Task.isCancelled, isChoosingPlace else { return }
            signIn = nil
            // Sync may have run in between, in the other window.
            recordingsOnlyInPlace = controller.recordingsOnlyInICloud?.count
            guard switchBlockedReasonKey == nil else { return }
            start(destination, account: account)
        }
    }

    /// The place and the Google account are set in one step with taking the
    /// turn on the controller, which the other window shares: where sync
    /// already runs, or starts, they stay as they are.
    private func start(_ destination: NoteSyncDestination, account: GoogleDriveAccount?) {
        isStartingSync = true
        isChoosingPlace = false
        Task { @MainActor in
            var previous = place
            var previousAccount: GoogleDriveAccount?
            let outcome = await controller.turnOn(prepare: {
                previous = place
                if let account {
                    previousAccount = savedAccount()
                    try keepAccount(account)
                }
                NoteSyncDestinationPreference.set(destination, defaults)
            }, undo: {
                NoteSyncDestinationPreference.set(previous, defaults)
                guard account != nil else { return }
                // One kept while sync is off still deletes what was left there.
                if let previousAccount, (try? keepAccount(previousAccount)) != nil { return }
                forgetAccount()
            })
            isStartingSync = false
            switch outcome {
            case .turnedOn, .superseded:
                break
            case .notPrepared:
                signInFailed = true
            case .failed(let failure):
                failedPlace = destination
                turnOnFailure = failure
            }
        }
    }
}

/// What goes up, where, and what of the matched calendar events is stored,
/// shown before turning on: choosing a place and turning on is the consent
/// to it (#530).
struct SyncTurnOnDisclosure: View {
    @ObservedObject var model: SyncTurnOnModel
    let place: NoteSyncDestination
    /// Setup usually runs before the first note: it doesn't say that no
    /// notes will upload.
    var hidesEmptyUpload = false

    static let driveCalendarDisclosure: LocalizedStringKey = "Calendar events matched to notes (title, times, calendar and event IDs (a Google calendar ID can be an email address), your calendar account's email, and each attendee's name, email, response, and whether they're optional or you) are stored in your Google Drive too, in a folder only Quill can open."

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hidesEmptyUpload, model.noteCount == 0 {
                Text("Choose the same place on your other devices.")
            } else {
                (turnOnSummary + Text(verbatim: " ") + Text("Choose the same place on your other devices."))
            }
            Text("Screenshots, window titles, selected text, and AI instructions aren't uploaded.")
            calendarDisclosure
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// What of the matched calendar events is stored, for the place
    /// chosen: every field the privacy policy lists, always, since notes
    /// matched while a Google calendar was connected keep those fields.
    private var calendarDisclosure: some View {
        Text(place == .googleDrive ? Self.driveCalendarDisclosure : ConnectionsChoices.iCloudCalendarDisclosure)
    }

    /// What goes up, in one sentence.
    private var turnOnSummary: Text {
        let noteCount = model.noteCount
        guard model.audioBytes > 0 else {
            return noteCount == 1 ? Text("1 note will upload.") : Text("\(noteCount) notes will upload.")
        }
        let size = ByteCountFormatter.string(fromByteCount: model.audioBytes, countStyle: .file)
        return noteCount == 1
            ? Text("1 note and \(size) of audio will upload.")
            : Text("\(noteCount) notes and \(size) of audio will upload.")
    }
}

/// Why the chosen place can't be turned on yet, when it can't.
struct SyncTurnOnBlockedNotice: View {
    @ObservedObject var model: SyncTurnOnModel

    var body: some View {
        if let reason = model.switchBlockedReasonKey {
            Label {
                Text(localizedCatalogString(reason)).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(QuillColor.issueWarning)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SyncTurnOnAlerts: ViewModifier {
    @ObservedObject var model: SyncTurnOnModel

    func body(content: Content) -> some View {
        content
            .alert("Couldn't sign in to Google", isPresented: $model.signInFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Check your internet connection and try again. Sync is still off.")
            }
            .alert(model.failedOnDrive ? "Couldn't turn on Google Drive sync" : "Couldn't turn on iCloud sync", isPresented: isShowingTurnOnFailure) {
                Button("OK", role: .cancel) {}
            } message: {
                switch model.turnOnFailure {
                case .signedOut? where model.failedOnDrive:
                    Text("Sign in to Google again, then try again.")
                case .signedOut?:
                    Text("Check your iCloud account in System Settings, then try again.")
                case .notReady?:
                    Text("Notes can't sync right now. If history recovery is running, try again after it finishes.")
                case .unreachable?, nil:
                    Text("Check your internet connection and try again. Sync is still off.")
                }
            }
    }

    private var isShowingTurnOnFailure: Binding<Bool> {
        Binding(
            get: { model.turnOnFailure != nil },
            set: { if !$0 { model.dismissTurnOnFailure() } }
        )
    }
}

extension View {
    /// Says why signing in to Google, or turning sync on, failed.
    func syncTurnOnAlerts(_ model: SyncTurnOnModel) -> some View {
        modifier(SyncTurnOnAlerts(model: model))
    }
}
