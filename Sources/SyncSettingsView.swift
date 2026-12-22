import AppKit
import SwiftUI
import QuillDesignTokens
import QuillNoteSyncCore

/// Settings › Sync: one switch, the sync status, and what stays on this
/// Mac. Turning sync on asks where (iCloud or Google Drive, #1007), with
/// the number of notes to upload.
struct SyncSettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        SettingsPageScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let controller = appState.noteSyncController {
                    NoteSyncSettingsCard(
                        controller: controller,
                        downloadThenDelete: appState.noteAudioDownloadThenDelete
                    )
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            appState.noteSyncController?.fetchSoon()
        }
    }
}

private struct NoteSyncSettingsCard: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var controller: NoteSyncController
    @ObservedObject var downloadThenDelete: NoteAudioDownloadThenDelete
    @State private var isConfirmingTurnOff = false
    @State private var isTurningOff = false
    @State private var turnOffFailed = false
    @State private var turnOnFailure: NoteSyncTurnOnFailure?
    @State private var noteCount = 0
    @State private var audioBytes: Int64 = 0
    /// Read when the switch is flipped off, for the dialog's message, and
    /// again when Turn Off and Delete from iCloud is pressed, for the
    /// prompt. Nil when it can't be checked.
    @State private var audioOnlyInICloud: [NoteAudioOnlyInICloud]? = []
    @State private var isAskingAboutRecordings = false
    /// Turn Off Sync was pressed with recordings that aren't on this Mac.
    @State private var isAskingBeforeTurnOff = false
    @AppStorage(NoteAudioOffload.isOnKey) private var optimizesStorage = false
    /// Where sync goes while on; the last choice while off.
    @AppStorage(NoteSyncDestinationPreference.key) private var destinationRaw = NoteSyncDestination.iCloud.rawValue
    /// The switch was flipped on: the card asks where.
    @State private var isChoosingPlace = false
    @State private var chosenPlace: NoteSyncDestination = .iCloud
    /// Google's sign-in is open in the browser.
    @State private var signIn: Task<Void, Never>?
    /// Which sign-in may still turn sync on: Cancel or a new one replaces it.
    @State private var signInAttempt = UUID()
    @State private var signInFailed = false
    /// The place a failed turn-on tried, for its alert: the choice itself
    /// goes back to the last place at once.
    @State private var failedPlace: NoteSyncDestination?
    /// Recordings only in the last place, read when the switch is flipped
    /// on: moving to the other place would lose them (Optimize Storage).
    /// Nil when note history can't be opened, so they can't be counted.
    @State private var recordingsOnlyInPlace: Int? = 0
    /// The choice closed and the place is turning on: the switch stays on
    /// until it is on (or failed), with no blink to off in between.
    @State private var isStartingSync = false

    private var switchBinding: Binding<Bool> {
        Binding(
            // On while choosing the place, so turning it off cancels.
            get: { controller.isEnabled || isChoosingPlace || isStartingSync },
            set: { wantsOn in
                if wantsOn {
                    noteCount = controller.syncableNoteCount
                    audioBytes = controller.uploadAudioByteCount
                    recordingsOnlyInPlace = controller.recordingsOnlyInICloud?.count
                    chosenPlace = place
                    isChoosingPlace = true
                } else if isChoosingPlace {
                    cancelChoosing()
                } else {
                    audioOnlyInICloud = controller.recordingsOnlyInICloud
                    isConfirmingTurnOff = true
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard("Sync", icon: "arrow.triangle.2.circlepath") {
                HStack(alignment: .center, spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            title
                            statusLine
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            title
                            statusLine
                        }
                    }
                    Spacer(minLength: 0)
                    if showsSyncNow {
                        Button {
                            Task { @MainActor in await controller.syncNow() }
                        } label: {
                            if controller.isSyncingNow {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(controller.isSyncingNow)
                        .help("Sync Now")
                        .accessibilityLabel(Text("Sync Now"))
                    }
                    Toggle(isOn: switchBinding) {
                        Text("Sync this Mac's notes")
                    }
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(controller.unavailableReason != nil || isTurningOff || controller.isTurningOn
                        || downloadThenDelete.isRunning || isStartingSync)
                }

                statusDetail

                if controller.isEnabled {
                    placeRow
                }

                if isChoosingPlace, !controller.isEnabled {
                    choosePlace
                }

                downloadThenDeleteRow

                // What goes where is said once, when turning on.
                if !controller.isEnabled, !isChoosingPlace, controller.unavailableReason == nil {
                    Text("Keeps your notes the same on your devices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if controller.audioLeftOnlyInOtherAccounts {
                        (usesDrive
                            ? Text("Some audio is still in another Google account. Quill deletes it when you sign in to that account again.")
                            : Text("Some audio is still in another iCloud account. Quill deletes it when you sign in to that account again."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if controller.audioLeftInICloud {
                        (usesDrive
                            ? Text("Some audio couldn't be deleted from Google Drive yet. Quill tries again when it opens and when you open this page.")
                            : Text("Some audio couldn't be deleted from iCloud yet. Quill tries again when it opens and when you open this page."))
                            .font(.caption)
                            .foregroundStyle(QuillColor.issueWarning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Its own card on the same page, so it doesn't read as part of the
            // sync switch. Nothing to offer where sync can't be turned on at all.
            if controller.unavailableReason == nil {
                SettingsCard("Storage", icon: "internaldrive") {
                    optimizeStorageRow
                }
            }
        }
        .task {
            // Audio a Turn Off and Delete left in iCloud is deleted again.
            await controller.deleteLeftoverAudio()
            await signOutOfDriveIfDone()
        }
        .onDisappear { cancelChoosing() }
        .alert("Couldn't sign in to Google", isPresented: $signInFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check your internet connection and try again. Sync is still off.")
        }
        .confirmationDialog(usesDrive ? "Turn off Google Drive sync?" : "Turn off iCloud sync?", isPresented: $isConfirmingTurnOff, titleVisibility: .visible) {
            Button("Turn Off Sync") {
                turnOffPressed()
            }
            Button(usesDrive ? "Turn Off and Delete from Google Drive" : "Turn Off and Delete from iCloud", role: .destructive) {
                deleteFromICloudPressed()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            (usesDrive
                ? Text("Notes on this Mac stay. Turn Off Sync keeps notes in Google Drive for your other devices. Turn Off and Delete from Google Drive deletes all Quill data in Google Drive: sync stops on every device, and each device keeps its notes.")
                : Text("Notes on this Mac stay. Turn Off Sync keeps notes in iCloud for your other devices. Turn Off and Delete from iCloud deletes all Quill data in iCloud: sync stops on every device, and each device keeps its notes.")) + audioOnlyInICloudText
        }
        .alert(recordingsOnlyInICloudTitle, isPresented: $isAskingAboutRecordings) {
            Button(localizedCatalogString(NoteAudioICloudDeleteCopy.downloadThenDeleteKey)) {
                Task { @MainActor in await downloadThenDelete.run() }
            }
            .keyboardShortcut(.defaultAction)
            Button(localizedCatalogString(NoteAudioICloudDeleteCopy.deleteWithoutRecordingsKey), role: .destructive) {
                turnOff(deleteFromICloud: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(localizedCatalogString(deleteCopy.messageKey))
        }
        .alert(recordingsNotHereTitle, isPresented: $isAskingBeforeTurnOff) {
            Button(localizedCatalogString(NoteAudioTurnOffCopy.downloadThenTurnOffKey)) {
                Task { @MainActor in
                    if await downloadThenDelete.run(then: .turnOff) == .turnedOff {
                        await signOutOfDriveIfDone()
                    }
                }
            }
            .keyboardShortcut(.defaultAction)
            Button(localizedCatalogString(NoteAudioTurnOffCopy.turnOffWithoutDownloadingKey)) {
                turnOff(deleteFromICloud: false)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(localizedCatalogString(NoteAudioTurnOffCopy.messageKey))
        }
        .alert(downloadThenDeleteNoticeTitle, isPresented: isShowingDownloadThenDeleteNotice) {
            // The way on when the check keeps failing: the same choice the
            // question about recordings only in iCloud offers.
            if turnsOffAfterDownloads {
                // Sync stays on after a failed run: a way to turn it off anyway.
                Button(localizedCatalogString(NoteAudioTurnOffCopy.turnOffWithoutDownloadingKey)) {
                    downloadThenDelete.dismissNotice()
                    turnOff(deleteFromICloud: false)
                }
            } else if downloadThenDelete.notice == .cannotCheck {
                Button(localizedCatalogString(NoteAudioICloudDeleteCopy.deleteWithoutRecordingsKey), role: .destructive) {
                    downloadThenDelete.dismissNotice()
                    turnOff(deleteFromICloud: true)
                }
            }
            Button("OK", role: .cancel) {
                downloadThenDelete.dismissNotice()
            }
        } message: {
            Text(downloadThenDeleteNoticeMessage)
        }
        // A failed delete says why in the alert below, as a plain Turn Off
        // and Delete does, and recordings a check found are asked about; a
        // notice left while Settings was closed shows here.
        .onAppear { followUp(downloadThenDelete.notice) }
        .onChange(of: downloadThenDelete.notice) { followUp($0) }
        .alert(failedOnDrive ? "Couldn't turn on Google Drive sync" : "Couldn't turn on iCloud sync", isPresented: isShowingTurnOnFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            switch turnOnFailure {
            case .signedOut? where failedOnDrive:
                Text("Sign in to Google again, then try again.")
            case .signedOut?:
                Text("Check your iCloud account in System Settings, then try again.")
            case .notReady?:
                Text("Notes can't sync right now. If history recovery is running, try again after it finishes.")
            case .unreachable?, nil:
                Text("Check your internet connection and try again. Sync is still off.")
            }
        }
        .alert(usesDrive ? "Couldn't delete from Google Drive" : "Couldn't delete from iCloud", isPresented: $turnOffFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            switch controller.turnOffFailure {
            case .accountUnknown where usesDrive:
                Text("Quill couldn't confirm which Google account sync used, so nothing was deleted. Try again after sync runs again. Sync is still on.")
            case .accountUnknown:
                Text("Quill couldn't confirm which iCloud account sync used, so nothing was deleted. Try again after sync runs again. Sync is still on.")
            case .anotherAccount where usesDrive:
                Text("Another Google account is signed in, so nothing was deleted from the account sync used. Sync is off.")
            case .anotherAccount:
                Text("Another iCloud account is signed in, so nothing was deleted from the account sync used. Sync is off.")
            case .syncStopped where usesDrive:
                Text("Sync stopped before the delete finished, so some notes may still be in Google Drive. Sync is off.")
            case .syncStopped:
                Text("Sync stopped before the delete finished, so some notes may still be in iCloud. Sync is off.")
            case .alreadyTurnedOff where usesDrive:
                Text("Sync was already turning off, so nothing was deleted from Google Drive. Sync is off.")
            case .alreadyTurnedOff:
                Text("Sync was already turning off, so nothing was deleted from iCloud. Sync is off.")
            case .unreachable, nil:
                Text("Check your internet connection and try again. Sync is still on.")
            }
        }
    }

    /// Optimize Storage: off by default, needs sync on. Whenever sync turns
    /// off, by the user or by itself, it turns off too (`onSyncDisabled`); a
    /// pause only stops the pass. Turning it on runs one pass so
    /// the first effect doesn't wait for the hourly one.
    private var optimizeStorageRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                // Greyed with its switch while sync is off, so it reads as unavailable.
                Text(localizedCatalogString(NoteAudioOffloadCopy.toggleKey))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(controller.isEnabled ? .primary : .secondary)
                Text(localizedCatalogString(controller.isEnabled
                    ? (usesDrive ? Self.driveOffloadDetailKey : NoteAudioOffloadCopy.detailKey)
                    : Self.offloadNeedsSyncKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            // An option inside the iCloud card, so a small switch by the rule
            // in SettingsCard (#994). It is full size on purpose: it sits
            // under the sync switch as its own two-line row, the same row
            // the iPhone app shows.
            Toggle(isOn: optimizeStorageBinding) {
                Text(localizedCatalogString(NoteAudioOffloadCopy.toggleKey))
            }
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(!controller.isEnabled || isTurningOff || controller.isTurningOn
                || downloadThenDelete.isRunning)
        }
    }

    /// Download, Then Delete running: how far it got, and Cancel until the
    /// delete begins.
    @ViewBuilder
    private var downloadThenDeleteRow: some View {
        switch downloadThenDelete.phase {
        case .idle:
            EmptyView()
        case .downloading(let done, let total, let current):
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(localizedCatalogFormat(
                    turnsOffAfterDownloads ? NoteAudioTurnOffCopy.progressFormatKey : deleteCopy.progressFormatKey,
                    done + 1, total
                ))
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Spacer(minLength: 0)
                Button("Cancel") {
                    downloadThenDelete.cancel()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            DownloadThenDeleteProgressBar(
                feed: appState.noteAudioDownloader.progressFeed,
                done: done,
                total: total,
                current: current
            )
            Text(localizedCatalogString(
                turnsOffAfterDownloads ? NoteAudioTurnOffCopy.progressDetailKey : deleteCopy.progressDetailKey
            ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .checking:
            // Fetching from iCloud before the list is read; Cancel still works.
            HStack(alignment: .center, spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(runLabel)
                Spacer(minLength: 0)
                Button("Cancel") {
                    downloadThenDelete.cancel()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        case .deleting, .turningOff:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(runLabel)
        }
    }

    private var turnsOffAfterDownloads: Bool { downloadThenDelete.ending == .turnOff }

    /// Turn Off and Delete's recording copy for where sync goes.
    private var deleteCopy: NoteAudioPlaceDeleteCopy { usesDrive ? .googleDrive : .iCloud }

    private var runLabel: Text {
        if turnsOffAfterDownloads { return Text("Turn Off Sync") }
        return usesDrive ? Text("Turn Off and Delete from Google Drive") : Text("Turn Off and Delete from iCloud")
    }

    private var recordingsNotHereTitle: String {
        guard let recordings = audioOnlyInICloud, !recordings.isEmpty else { return "" }
        let summary = NoteAudioICloudOnlySummary(markerBytes: recordings.map(\.bytes))
        let size = sizeText(summary.bytes)
        let key = NoteAudioTurnOffCopy.titleFormatKey(count: summary.count)
        return summary.count == 1
            ? localizedCatalogFormat(key, size)
            : localizedCatalogFormat(key, summary.count, size)
    }

    private var recordingsOnlyInICloudTitle: String {
        guard let recordings = audioOnlyInICloud, !recordings.isEmpty else { return "" }
        let summary = NoteAudioICloudOnlySummary(markerBytes: recordings.map(\.bytes))
        let size = sizeText(summary.bytes)
        let key = deleteCopy.titleFormatKey(count: summary.count)
        return summary.count == 1
            ? localizedCatalogFormat(key, size)
            : localizedCatalogFormat(key, summary.count, size)
    }

    private var isShowingDownloadThenDeleteNotice: Binding<Bool> {
        Binding(
            get: {
                switch downloadThenDelete.notice {
                case .notEnoughSpace?, .downloadFailed?, .cannotCheck?, .syncPaused?:
                    return true
                default:
                    return false
                }
            },
            set: { if !$0 { downloadThenDelete.dismissNotice() } }
        )
    }

    private var downloadThenDeleteNoticeTitle: String {
        switch downloadThenDelete.notice {
        case .notEnoughSpace?:
            return localizedCatalogString(NoteAudioICloudDeleteCopy.notEnoughSpaceTitleKey)
        case .syncPaused?:
            return localizedCatalogString(NoteAudioICloudDeleteCopy.syncPausedTitleKey)
        case .cannotCheck?:
            return localizedCatalogString(
                turnsOffAfterDownloads ? NoteAudioTurnOffCopy.cannotCheckTitleKey : deleteCopy.cannotCheckTitleKey
            )
        default:
            return localizedCatalogString(NoteAudioICloudDeleteCopy.downloadFailedTitleKey)
        }
    }

    private var downloadThenDeleteNoticeMessage: String {
        let turnsOff = turnsOffAfterDownloads
        switch downloadThenDelete.notice {
        case .notEnoughSpace(let shortBy)?:
            return localizedCatalogFormat(
                turnsOff ? NoteAudioTurnOffCopy.notEnoughSpaceMessageFormatKey : deleteCopy.notEnoughSpaceMessageFormatKey,
                sizeText(shortBy)
            )
        case .cannotCheck?:
            return localizedCatalogString(turnsOff ? NoteAudioTurnOffCopy.cannotCheckMessageKey : deleteCopy.cannotCheckMessageKey)
        case .syncPaused?:
            return localizedCatalogString(turnsOff ? NoteAudioTurnOffCopy.syncPausedMessageKey : deleteCopy.syncPausedMessageKey)
        default:
            return localizedCatalogString(turnsOff ? NoteAudioTurnOffCopy.downloadFailedMessageKey : deleteCopy.downloadFailedMessageKey)
        }
    }

    private func followUp(_ notice: NoteAudioDownloadThenDelete.Outcome?) {
        switch notice {
        case .deleteFailed?:
            downloadThenDelete.dismissNotice()
            turnOffFailed = true
        case .turnOffFailed?:
            // Nothing was being deleted, so the delete's alert doesn't fit;
            // the switch and the status line show sync still on.
            downloadThenDelete.dismissNotice()
        case .foundRecordings?:
            // The check found recordings that are only in iCloud: ask, as
            // a press with some already listed does.
            downloadThenDelete.dismissNotice()
            askAboutRecordingsOnlyInICloud()
        default:
            break
        }
    }

    private func sizeText(_ bytes: Int64) -> String {
        NoteAudioICloudDeletePolicy.sizeText(
            bytes: bytes,
            locale: Locale(identifier: preferredLocalizedStringLanguage())
        )
    }

    private var optimizeStorageBinding: Binding<Bool> {
        Binding(
            get: { optimizesStorage },
            set: { wantsOn in
                optimizesStorage = wantsOn
                if wantsOn { appState.removeUnusedNoteAudio() }
            }
        )
    }

    private var isShowingTurnOnFailure: Binding<Bool> {
        Binding(
            get: { turnOnFailure != nil },
            set: {
                if !$0 {
                    turnOnFailure = nil
                    failedPlace = nil
                }
            }
        )
    }

    private var title: some View {
        Text("Sync this Mac's notes")
            .font(.body.weight(.semibold))
    }

    static let driveOffloadDetailKey = "Recordings you haven't used for a week are removed from this device and kept in Google Drive. You can download them again."
    static let offloadNeedsSyncKey = "Turn on sync to use this."

    /// Where sync goes: the place it runs in, or was last chosen.
    private var place: NoteSyncDestination {
        NoteSyncDestination(rawValue: destinationRaw) ?? .iCloud
    }

    private var usesDrive: Bool { place == .googleDrive }

    private var failedOnDrive: Bool { (failedPlace ?? place) == .googleDrive }

    /// Why the other place can't be chosen yet. Audio a Turn Off and Delete
    /// left is deleted again in the place it was left in, which is the
    /// last place as long as the place can't change while it is left; and
    /// recordings only in the last place would be lost by moving.
    private var switchBlockedReason: Text? {
        guard chosenPlace != place else { return nil }
        // Audio left only in another account waits for that account, which
        // may never sign in again here: it doesn't hold the place.
        if controller.audioLeftInICloud && !controller.audioLeftOnlyInOtherAccounts {
            return usesDrive
                ? Text("Some recordings couldn't be deleted from Google Drive yet, and Quill keeps trying. Choose Google Drive until they're gone.")
                : Text("Some recordings couldn't be deleted from iCloud yet, and Quill keeps trying. Choose iCloud until they're gone.")
        }
        guard let recordingsOnlyInPlace else {
            return usesDrive
                ? Text("Note history can't be opened, so Quill can't check which recordings are only in Google Drive. Choose Google Drive for now.")
                : Text("Note history can't be opened, so Quill can't check which recordings are only in iCloud. Choose iCloud for now.")
        }
        if recordingsOnlyInPlace > 0 {
            return usesDrive
                ? Text("Some recordings are only in Google Drive, not on this Mac. To move, turn sync on with Google Drive, then turn it off with Download, Then Turn Off.")
                : Text("Some recordings are only in iCloud, not on this Mac. To move, turn sync on with iCloud, then turn it off with Download, Then Turn Off.")
        }
        return nil
    }

    /// While on: the place, and for Google Drive the account.
    private var placeRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: usesDrive ? "externaldrive" : "icloud")
                    .foregroundStyle(.secondary)
                if usesDrive {
                    Text("Google Drive")
                        .font(.callout.weight(.medium))
                    if let email = NoteSyncDriveSetup.signedInEmail {
                        Text(verbatim: "· \(email)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("iCloud")
                        .font(.callout.weight(.medium))
                    Text("· this Mac's iCloud account")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The switch was flipped on: where to sync, in a list of its own with
    /// a checkmark on the chosen place, then what goes up and what is
    /// stored (turning on is the consent to it, #530), and one button that
    /// turns it on (signing in to Google first for Drive). Turning the
    /// switch off cancels, a sign-in under way too.
    @ViewBuilder
    private var choosePlace: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Where should notes sync?")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    placeChoice(.iCloud, icon: "icloud", title: Text("iCloud"))
                    Divider().padding(.leading, 40)
                    placeChoice(.googleDrive, icon: "externaldrive", title: Text("Google Drive"))
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .disabled(signIn != nil)
            }
            VStack(alignment: .leading, spacing: 6) {
                (turnOnSummary + Text(" ") + Text("Choose the same place on your other devices."))
                Text("Screenshots, window titles, selected text, and AI instructions aren't uploaded.")
                // Choosing a place and turning on is the consent to this (#530).
                calendarDisclosure
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            if let reason = switchBlockedReason {
                Label {
                    reason.foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(QuillColor.issueWarning)
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if signIn != nil {
                    ProgressView()
                        .controlSize(.small)
                    Text("Finish signing in to Google in your browser.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(chosenPlace == .googleDrive ? "Sign in with Google and Turn On" : "Turn On and Upload") {
                    turnOn(chosenPlace)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(signIn != nil || switchBlockedReason != nil
                    || (chosenPlace == .googleDrive && !NoteSyncDriveSetup.isConfigured))
            }
        }
    }

    static let driveCalendarDisclosure: LocalizedStringKey = "Calendar events matched to notes (title, times, calendar and event IDs (a Google calendar ID can be an email address), your calendar account's email, and each attendee's name, email, response, and whether they're optional or you) are stored in your Google Drive too, in a folder only Quill can open."

    /// What of the matched calendar events is stored, for the place
    /// chosen: every field the privacy policy lists, always, since notes
    /// matched while a Google calendar was connected keep those fields.
    private var calendarDisclosure: some View {
        Text(chosenPlace == .googleDrive ? Self.driveCalendarDisclosure : ConnectionsChoices.iCloudCalendarDisclosure)
    }

    private func placeChoice(_ destination: NoteSyncDestination, icon: String, title: Text) -> some View {
        Button {
            chosenPlace = destination
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                title.font(.body)
                Spacer(minLength: 0)
                if chosenPlace == destination {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(chosenPlace == destination ? Color.accentColor.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosenPlace == destination ? .isSelected : [])
    }

    /// What goes up, in one sentence.
    private var turnOnSummary: Text {
        guard audioBytes > 0 else {
            return noteCount == 1 ? Text("1 note will upload.") : Text("\(noteCount) notes will upload.")
        }
        let size = ByteCountFormatter.string(fromByteCount: audioBytes, countStyle: .file)
        return noteCount == 1
            ? Text("1 note and \(size) of audio will upload.")
            : Text("\(noteCount) notes and \(size) of audio will upload.")
    }

    private func cancelChoosing() {
        signIn?.cancel()
        signIn = nil
        signInAttempt = UUID()
        isChoosingPlace = false
    }

    /// iCloud turns on at once; Google Drive signs in first. The place is
    /// kept before turning on, which reads it to pick the engine. A sign-in
    /// cancelled or replaced keeps no account.
    private func turnOn(_ destination: NoteSyncDestination) {
        let previous = destinationRaw
        // Read again: a recording may have become only in the last place
        // while the choice was open. The warning shows if so.
        recordingsOnlyInPlace = controller.recordingsOnlyInICloud?.count
        guard switchBlockedReason == nil else { return }
        guard destination == .googleDrive else {
            destinationRaw = destination.rawValue
            isStartingSync = true
            isChoosingPlace = false
            Task { @MainActor in
                let failure = await controller.turnOn()
                isStartingSync = false
                if failure != nil {
                    failedPlace = destination
                    destinationRaw = previous
                }
                turnOnFailure = failure
            }
            return
        }
        let attempt = UUID()
        signInAttempt = attempt
        signIn = Task { @MainActor in
            let account: GoogleDriveAccount
            do {
                account = try await NoteSyncDriveSetup.signIn()
            } catch {
                guard signInAttempt == attempt else { return }
                signIn = nil
                if !(error is CancellationError) && !Task.isCancelled { signInFailed = true }
                return
            }
            guard signInAttempt == attempt, !Task.isCancelled, isChoosingPlace else { return }
            signIn = nil
            do {
                try NoteSyncDriveSetup.keep(account)
            } catch {
                signInFailed = true
                return
            }
            isStartingSync = true
            isChoosingPlace = false
            destinationRaw = destination.rawValue
            let failure = await controller.turnOn()
            isStartingSync = false
            if failure != nil {
                failedPlace = destination
                destinationRaw = previous
                NoteSyncDriveSetup.forgetAccount()
            }
            turnOnFailure = failure
        }
    }

    /// After sync is off, the Google account is forgotten, unless audio is
    /// still left in Drive to delete with it.
    private func signOutOfDriveIfDone() async {
        // Audio left only in other accounts isn't this account's to delete.
        guard usesDrive, !controller.isEnabled, !controller.isTurningOn,
              !controller.audioLeftInICloud || controller.audioLeftOnlyInOtherAccounts,
              signIn == nil, !isChoosingPlace, NoteSyncDriveSetup.accountID() != nil else { return }
        NoteSyncDriveSetup.forgetAccount()
    }

    private var audioOnlyInICloudText: Text {
        // Recordings only in iCloud are asked about after the button is pressed.
        guard audioOnlyInICloud == nil else { return Text("") }
        return Text("\n\n") + (usesDrive
            ? Text("Note history can't be opened, so Quill can't check which audio is only in Google Drive. Turn Off and Delete from Google Drive may delete audio that isn't on this Mac.")
            : Text("Note history can't be opened, so Quill can't check which audio is only in iCloud. Turn Off and Delete from iCloud may delete audio that isn't on this Mac."))
    }

    /// Sync Now shows while sync runs, not after it stopped.
    private var showsSyncNow: Bool {
        guard controller.isEnabled, controller.unavailableReason == nil else { return false }
        switch controller.status {
        case .paused(.accountChanged), .paused(.signedOut), .paused(.deletedElsewhere), .paused(.historyUnavailable), .off:
            return false
        default:
            return true
        }
    }

    /// With recordings only in iCloud, asks whether to download them first.
    /// Read again here: the storage pass may have made a recording
    /// iCloud-only while the dialog was open.
    ///
    /// With none listed here, iCloud is asked first when it can be (#839):
    /// another device may have made a recording iCloud-only that this Mac
    /// hasn't heard of. The run deletes when iCloud answers safe, and comes
    /// back to ask when it found one. Where iCloud can't be asked (sync
    /// paused for the account, or with nothing running), or the list can't
    /// be read, the delete runs as before.
    private func deleteFromICloudPressed() {
        audioOnlyInICloud = controller.recordingsOnlyInICloud
        if let recordings = audioOnlyInICloud, !recordings.isEmpty {
            // The dialog is still closing; an alert presented in the same
            // turn can be dropped.
            DispatchQueue.main.async {
                isAskingAboutRecordings = true
            }
        } else if audioOnlyInICloud != nil, controller.canCheckRecordingsInICloud {
            Task { @MainActor in await downloadThenDelete.run(asksBeforeDownloading: true) }
        } else {
            turnOff(deleteFromICloud: true)
        }
    }

    /// After a check found recordings only in iCloud. A list that is empty
    /// again (they were downloaded meanwhile) starts over from the press.
    private func askAboutRecordingsOnlyInICloud() {
        audioOnlyInICloud = controller.recordingsOnlyInICloud
        guard let recordings = audioOnlyInICloud, !recordings.isEmpty else {
            deleteFromICloudPressed()
            return
        }
        DispatchQueue.main.async {
            isAskingAboutRecordings = true
        }
    }

    /// Turn Off Sync keeps everything where it syncs, but recordings that
    /// aren't on this Mac can't be played or downloaded while sync is off:
    /// with any listed, and a running sync to download them with, it asks
    /// whether to download them first (#1007).
    private func turnOffPressed() {
        audioOnlyInICloud = controller.recordingsOnlyInICloud
        guard let recordings = audioOnlyInICloud, !recordings.isEmpty, controller.canConfirmAudioInICloud else {
            turnOff(deleteFromICloud: false)
            return
        }
        // The dialog is still closing; an alert presented in the same turn
        // can be dropped.
        DispatchQueue.main.async {
            isAskingBeforeTurnOff = true
        }
    }

    private func turnOff(deleteFromICloud: Bool) {
        isTurningOff = true
        Task { @MainActor in
            let succeeded = await controller.turnOff(deleteFromICloud: deleteFromICloud)
            isTurningOff = false
            // Only a delete says why it failed; a plain turn-off shows on the switch.
            if !succeeded && deleteFromICloud { turnOffFailed = true }
            await signOutOfDriveIfDone()
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch controller.unavailableReason {
        case .requiresMacOS14?:
            Text("iCloud sync needs macOS 14 or later")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .buildWithoutICloud?:
            Text("This build doesn't support iCloud sync")
                .font(.caption)
                .foregroundStyle(.secondary)
        case nil:
            availableStatusLine
        }
    }

    @ViewBuilder
    private var availableStatusLine: some View {
        switch controller.status {
        case .off:
            EmptyView()
        case .starting:
            (usesDrive ? Text("Checking Google Drive…") : Text("Checking iCloud…"))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .uploading(let done, let total):
            Text("Uploading · \(done) of \(total) notes")
                .font(.caption)
                .foregroundStyle(Color.accentColor)
        case .upToDate(let date):
            TimelineView(.periodic(from: .now, by: 30)) { context in
                // Without the note count, as on the iPhone (decision y3).
                Label {
                    Text("Up to date · \(NoteSyncStatusText.relativeTime(date, now: context.date))")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .font(.caption)
                .foregroundStyle(QuillColor.statusDone)
            }
        case .paused(.offline):
            Text("Paused · Syncs again when you're online")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .paused(.quotaExceeded):
            (usesDrive ? Text("Google Drive storage is full, so uploads are paused") : Text("iCloud storage is full, so uploads are paused"))
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
        case .paused(.accountNeedsAttention):
            (usesDrive ? Text("Google account needs attention") : Text("iCloud account needs attention"))
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
        case .paused(.accountChanged):
            (usesDrive ? Text("Sync stopped because the Google account changed") : Text("Sync stopped because the iCloud account changed"))
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
        case .paused(.signedOut):
            (usesDrive ? Text("Sync stopped because you signed out of Google") : Text("Sync stopped because you signed out of iCloud"))
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
        case .paused(.deletedElsewhere):
            (usesDrive ? Text("Google Drive data was deleted from another device, so sync stopped") : Text("iCloud data was deleted from another device, so sync stopped"))
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
        case .paused(.notesFailed(let count, _)):
            Text(count == 1 ? "1 note couldn't sync" : "\(count) notes couldn't sync")
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
        case .paused(.couldNotSaveHere):
            Text("Notes couldn't be saved on this Mac, so sync paused")
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
        case .paused(.historyUnavailable):
            Text("Note history couldn't be opened, so sync paused")
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
        }
    }

    @ViewBuilder
    private var statusDetail: some View {
        if controller.unavailableReason == nil {
            switch controller.status {
            case .uploading(let done, let total):
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text("You can keep using Quill while it uploads.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .paused(.offline):
                Text("Notes on this Mac still work as usual.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .paused(.quotaExceeded):
                Text("Some notes are still only on this Mac. Uploading continues when there's space.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(usesDrive ? "Manage Google Storage…" : "Manage iCloud Storage…") {
                    let address = usesDrive
                        ? "https://one.google.com/storage"
                        : "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings?iCloud"
                    if let url = URL(string: address) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
            case .paused(.accountNeedsAttention) where usesDrive:
                Text("Google refused Quill's access. Turn sync off and on again, signing in to Google, to continue.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .paused(.accountNeedsAttention):
                Text("Check the Apple Account notice in System Settings to continue syncing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
            case .paused(.accountChanged):
                Text("Your notes weren't deleted. Turn sync on again to continue with the new account.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .paused(.signedOut):
                (usesDrive ? Text("Your notes weren't deleted. Turn sync on again and sign in to Google.") : Text("Your notes weren't deleted. Sign in to iCloud, then turn sync on again."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .paused(.deletedElsewhere):
                Text("Notes on this Mac weren't deleted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .paused(.notesFailed(_, let willRetry)):
                Text(willRetry
                     ? "It will try again automatically. These notes are still on this Mac."
                     : "These notes are still on this Mac. Edit a note or click ↻ to try again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .paused(.couldNotSaveHere):
                Text("Check this Mac's free space, then click ↻ to try again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .paused(.historyUnavailable):
                Text("Syncing continues once note history opens again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .off, .starting, .upToDate:
                EmptyView()
            }
        }
    }
}

/// The download bar on its own, so the card doesn't redraw with every part.
private struct DownloadThenDeleteProgressBar: View {
    @ObservedObject var feed: NoteAudioDownloadProgress
    let done: Int
    let total: Int
    let current: UUID

    var body: some View {
        let fraction = (Double(done) + (feed.values[current] ?? 0)) / Double(max(total, 1))
        ProgressView(value: min(max(fraction, 0), 1))
    }
}
