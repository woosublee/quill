import AppKit
import AVFoundation
import Combine
import QuillNoteSyncCore
import QuillProviderCore
import SwiftUI
import UserNotifications

/// What setup reads from this Mac and asks it for, apart from the flow
/// itself, so a design screenshot draws every step without asking for a
/// permission, the Keychain, iCloud, or Google.
@MainActor
struct SetupSystem {
    enum PermissionStatus {
        case notAsked, granted, refused
    }

    var microphone: () -> PermissionStatus
    var speechRecognition: () -> PermissionStatus
    var hasScreenRecording: () -> Bool
    var hasAccessibility: () -> Bool
    /// Reads the statuses macOS doesn't report by itself.
    var refresh: () -> Void
    var requestMicrophone: (@escaping () -> Void) -> Void
    var requestSpeechRecognition: () -> Void
    var requestScreenRecording: () -> Void
    var requestAccessibility: () -> Void
    var notificationStatus: () async -> UNAuthorizationStatus
    var requestNotifications: () async -> Bool
    var openNotificationSettings: () -> Void

    var isPasteOn: () -> Bool
    var turnOnPaste: () -> Void

    /// The Mac Calendar app's connection.
    var calendar: () -> AppleCalendarRowState
    /// Whether any calendar is read, Google's too.
    var isCalendarInUse: () -> Bool
    var refreshCalendar: () -> Void
    /// Asks for access, then connects if it is still wanted by then.
    var connectCalendar: (_ isWanted: @escaping @MainActor () -> Bool) -> Void
    /// Resets the refusal, then asks again if it is still wanted by then.
    var askForCalendarAgain: (_ isWanted: @escaping @MainActor () -> Bool) -> Void
    var chooseCalendars: () -> Void
    var areRemindersOn: () -> Bool
    var turnOnReminders: () -> Void

    var download: (SetupFlow.LocalModel) -> SetupModelDownload
    var startDownload: (SetupFlow.LocalModel) -> Void
    var stopDownload: (SetupFlow.LocalModel) -> Void
    /// Asks the provider whether the key works.
    var checkAPIKey: (_ key: String, _ baseURL: String) async -> CloudAPIKeyValidationResult
    var applyPreset: (SetupFlow.ProcessingPreset) -> Void
    /// Keeps a model chosen before from taking over when its download
    /// finishes; the download itself continues.
    var forgetPendingModel: () -> Void
    /// The model that takes over when its download finishes.
    var pendingModel: () -> SetupFlow.LocalModel?
    /// Transcribes with a downloaded model, leaving everything else alone.
    var switchToModel: (SetupFlow.LocalModel) -> Void
    /// Quitting, which ends the downloads: not the person stopping them.
    var isTerminating: () -> Bool
    /// How the app transcribes now.
    var presetInUse: () -> SetupFlow.ProcessingPreset
    var audioSourceInUse: () -> AudioRecordingSource
    var selectAudioSource: (AudioRecordingSource) -> Void

    /// Nil where sync can't be turned on.
    var sync: SyncTurnOnModel?
    var signedInDriveEmail: () -> String?
    var progressDefaults: UserDefaults

    static func live(_ appState: AppState) -> SetupSystem {
        SetupSystem(
            microphone: {
                switch AVCaptureDevice.authorizationStatus(for: .audio) {
                case .authorized: return .granted
                case .notDetermined: return .notAsked
                case .denied, .restricted: return .refused
                @unknown default: return .refused
                }
            },
            speechRecognition: {
                switch appState.speechRecognitionAuthorizationStatus {
                case .authorized: return .granted
                case .notDetermined: return .notAsked
                case .denied, .restricted: return .refused
                @unknown default: return .refused
                }
            },
            hasScreenRecording: { appState.hasScreenRecordingPermission },
            hasAccessibility: { AXIsProcessTrusted() },
            refresh: {
                appState.refreshSpeechRecognitionAuthorizationStatus()
                let screenGranted = CGPreflightScreenCaptureAccess()
                if appState.hasScreenRecordingPermission != screenGranted {
                    appState.hasScreenRecordingPermission = screenGranted
                }
            },
            // A refused one opens its System Settings page instead of asking.
            requestMicrophone: { done in appState.requestMicrophoneAccess { _ in done() } },
            requestSpeechRecognition: { appState.requestSpeechRecognitionAccess() },
            requestScreenRecording: { appState.requestScreenCapturePermission() },
            requestAccessibility: { appState.openAccessibilitySettings() },
            notificationStatus: { await AppNotificationManager.shared.notificationSettings().authorizationStatus },
            requestNotifications: { await AppNotificationManager.shared.requestAuthorization() },
            openNotificationSettings: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
                    NSWorkspace.shared.open(url)
                }
            },
            isPasteOn: { !appState.disableAutoPaste },
            turnOnPaste: { appState.disableAutoPaste = false },
            calendar: { appState.appleCalendarRowState },
            isCalendarInUse: { appState.hasSelectedCalendarSource },
            refreshCalendar: { appState.refreshAppleCalendarAuthorization() },
            connectCalendar: { appState.connectAppleCalendar(isWanted: $0) },
            askForCalendarAgain: { appState.askForAppleCalendarAccessAgain(isWanted: $0) },
            chooseCalendars: { appState.calendarSelectionSheetProvider = .apple },
            areRemindersOn: { appState.calendarRecordingRemindersEnabled },
            turnOnReminders: { appState.calendarRecordingRemindersEnabled = true },
            download: { SetupModelDownload(of: $0, in: appState) },
            startDownload: { model in
                // The last model chosen is the one that takes over when ready.
                appState.cancelNativeWhisperAutoSelection()
                appState.cancelLocalAITranscriptionAutoSelection()
                switch model {
                case .appleSpeech, .legacyMlxWhisper: break
                case .nativeWhisper: appState.installNativeWhisperModel()
                case .localAIModel(let id): appState.selectLocalAITranscriptionModel(id)
                }
            },
            stopDownload: { model in
                switch model {
                case .appleSpeech, .legacyMlxWhisper:
                    break
                case .nativeWhisper:
                    appState.cancelNativeWhisperInstall()
                case .localAIModel(let id):
                    if let model = LocalAIModelCatalog.model(id: id) { appState.cancelLocalAIInstall(model) }
                    // A cancel that comes too late must not switch later.
                    appState.cancelLocalAITranscriptionAutoSelection()
                }
            },
            checkAPIKey: { await TranscriptionService.checkAPIKey($0, baseURL: $1) },
            applyPreset: { appState.applySetupProcessingPreset($0) },
            forgetPendingModel: {
                appState.cancelNativeWhisperAutoSelection()
                appState.cancelLocalAITranscriptionAutoSelection()
            },
            pendingModel: {
                if let id = appState.pendingLocalAITranscriptionModelID { return .localAIModel(id: id) }
                return appState.willAutoSelectNativeWhisperWhenReady ? .nativeWhisper : nil
            },
            switchToModel: { model in
                switch model {
                case .appleSpeech, .legacyMlxWhisper: break
                case .nativeWhisper:
                    appState.setNoteBrowserTranscriptionChoice(
                        .nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id)
                    )
                case .localAIModel(let id):
                    appState.setNoteBrowserTranscriptionChoice(.localAI(modelID: id))
                }
            },
            isTerminating: { appState.isModelTerminationCleanupPending },
            presetInUse: {
                guard appState.transcriptionEnabled else { return .recordOnly }
                switch appState.currentNoteBrowserTranscriptionChoice {
                case .apiStandard, .apiRealtime: return .apiStandard
                case .nativeWhisper: return .localNativeWhisper
                case .localAI(let id): return .localAIModel(id: id)
                case .appleLive: return .localAppleSpeech
                case .legacyMlxWhisper(let model): return .legacyMlxWhisper(modelID: model.id)
                }
            },
            audioSourceInUse: { AudioRecordingSource(inputID: appState.selectedMicrophoneID) },
            selectAudioSource: { appState.selectAudioSource($0) },
            sync: appState.noteSyncController.flatMap {
                $0.unavailableReason == nil ? SyncTurnOnModel(controller: $0) : nil
            },
            signedInDriveEmail: { NoteSyncDriveSetup.signedInEmail },
            progressDefaults: .standard
        )
    }
}

/// How far a model setup offers is on this Mac.
struct SetupModelDownload: Equatable {
    enum State: Equatable {
        case notDownloaded, downloading, failed(String), ready
    }

    var state: State
    var downloadedBytes: Int64 = 0
    var totalBytes: Int64 = 0

    var fraction: Double {
        totalBytes > 0 ? min(max(Double(downloadedBytes) / Double(totalBytes), 0), 1) : 0
    }
}

extension SetupModelDownload {
    @MainActor
    init(of model: SetupFlow.LocalModel, in appState: AppState) {
        switch model {
        case .appleSpeech, .legacyMlxWhisper:
            self.init(state: .ready)
        case .nativeWhisper:
            let total = NativeWhisperModelCatalog.recommended.approximateBytes
            let progress = appState.nativeWhisperInstallProgress
            if appState.isInstallingNativeWhisper {
                self.init(state: .downloading, downloadedBytes: progress.downloadedBytes, totalBytes: progress.totalBytes ?? total)
            } else if appState.nativeWhisperInstallStatus == .ready {
                self.init(state: .ready, totalBytes: total)
            } else if !progress.isCancelled,
                      let failure = appState.nativeWhisperInstallIssue?.presentation().title ?? appState.nativeWhisperInstallError {
                self.init(state: .failed(failure), totalBytes: total)
            } else {
                self.init(state: .notDownloaded, totalBytes: total)
            }
        case .localAIModel(let id):
            guard let model = LocalAIModelCatalog.model(id: id) else {
                self.init(state: .notDownloaded)
                return
            }
            let install = appState.localAIInstallState(for: model)
            let total = model.approximateBytes
            if install.isInstalling {
                self.init(
                    state: .downloading, downloadedBytes: install.progress.downloadedBytes,
                    totalBytes: install.progress.totalBytes ?? total
                )
            } else if appState.isLocalAITranscriptionModelUsable(id) {
                // Also while the files are still being checked after launch.
                self.init(state: .ready, totalBytes: total)
            } else if let issue = install.issue {
                self.init(state: .failed(issue.presentation().title), totalBytes: total)
            } else {
                self.init(state: .notDownloaded, totalBytes: total)
            }
        }
    }
}

/// Setup's state and what its buttons do. The rules (which steps show, what
/// each needs, where a relaunch resumes) are `SetupFlow`'s.
@MainActor
final class SetupController: ObservableObject {
    @Published private(set) var step = SetupFlow.Step.welcome
    @Published var processingLocation: SetupFlow.ProcessingLocation? = .onThisMac
    @Published var localModel = SetupFlow.LocalModel.default
    /// Picked by the person, never assumed: it decides which permission is
    /// required.
    @Published var recordOnlyAudioSource: AudioRecordingSource?
    @Published var apiKeyInput = "" {
        didSet {
            guard apiKeyInput != oldValue else { return }
            validatedAPIKey = nil
            keyValidationError = nil
        }
    }
    @Published private var validatedAPIKey: String?
    @Published private(set) var isValidatingKey = false
    @Published private(set) var keyValidationError: String?
    @Published var cloudConsentRequest: CloudConsentRequest?
    @Published private(set) var microphone = SetupSystem.PermissionStatus.notAsked
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var notificationStatus = UNAuthorizationStatus.notDetermined
    @Published private var waivedPermissions: Set<SetupFlow.Permission> = []
    @Published private(set) var permissionsChangedBeforeCompletion = false
    @Published private(set) var showsDownload = false
    @Published var isCapturingHoldShortcut = false
    @Published var isCapturingToggleShortcut = false
    /// The person asked for pasting and Accessibility isn't granted yet.
    /// Being granted some other way doesn't turn pasting on.
    private(set) var wantsPaste = false
    private var permissionTimer: Timer?
    /// From `start()` to `stop()`. Work that finishes after the window
    /// closed changes nothing.
    private(set) var isActive = false
    private var hasStopped = false
    /// The way to transcribe that was in use when setup was run again, or
    /// resumed: continuing with it changes nothing at all. Nil once another
    /// was applied.
    private var unchangedChoice: SetupFlow.Choice?
    /// Someone who had finished setup, or resumed it: another choice that
    /// ends up on what is in use leaves cleanup and Context alone.
    private var keepsChoiceInUse = false
    /// The model that will take over from the unchanged choice by itself.
    private var awaitedModel: SetupFlow.LocalModel?
    /// The legacy model in use, which stays offered while the window is open.
    let legacyModel: SetupFlow.LocalModel?
    private var savedDownload: SetupFlow.LocalModel?
    /// A resumed download that waits for the model's files to be checked.
    private var resumingDownload: SetupFlow.LocalModel?
    private var downloadToKeep: SetupFlow.LocalModel? { system.pendingModel() ?? resumingDownload }
    private var changes: Set<AnyCancellable> = []
    private var isCheckingAppState = false

    let appState: AppState
    let system: SetupSystem
    var sync: SyncTurnOnModel? { system.sync }

    init(appState: AppState, isRerun: Bool, system: SetupSystem? = nil) {
        let system = system ?? .live(appState)
        self.appState = appState
        self.system = system
        let isRerun = isRerun || system.progressDefaults.bool(forKey: SetupFlow.rerunKey)
        let inUse = system.presetInUse()
        if isRerun, case .legacyMlxWhisper(let modelID) = inUse {
            legacyModel = .legacyMlxWhisper(modelID: modelID)
        } else {
            legacyModel = nil
        }
        // The steps read the app's state and the sync model through this
        // object, so it is what tells every setup view to draw again.
        appState.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
            self?.checkAppStateSoon()
        }
        .store(in: &changes)
        system.sync?.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &changes)
        guard isRerun else { return }
        system.progressDefaults.set(true, forKey: SetupFlow.rerunKey)
        let choice = SetupFlow.choice(for: inUse)
        processingLocation = choice.location
        localModel = choice.localModel
        if inUse == .recordOnly { recordOnlyAudioSource = system.audioSourceInUse() }
        unchangedChoice = choice
        keepsChoiceInUse = true
        awaitedModel = system.pendingModel()
    }

    #if QUILL_DESIGN_SHOTS
    /// A design screenshot of one step (`DesignSceneFixture`).
    func showForPicture(_ step: SetupFlow.Step, notificationStatus: UNAuthorizationStatus = .notDetermined) {
        self.step = step
        self.notificationStatus = notificationStatus
        microphone = system.microphone()
        accessibilityGranted = system.hasAccessibility()
        showsDownload = step == .download
    }
    #endif

    // MARK: State

    var isCapturingShortcut: Bool { isCapturingHoldShortcut || isCapturingToggleShortcut }

    var trimmedAPIKey: String { apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isAPIKeyValidated: Bool { !trimmedAPIKey.isEmpty && validatedAPIKey == trimmedAPIKey }

    var hasRecordingShortcut: Bool { appState.hasEnabledHoldShortcut || appState.hasEnabledToggleShortcut }

    /// Any calendar is read, whichever it comes from.
    var isCalendarConnected: Bool { system.isCalendarInUse() }

    /// Pasting works: it is on, and Accessibility is granted.
    var isPasteReady: Bool { accessibilityGranted && system.isPasteOn() }

    private var choice: SetupFlow.Choice {
        SetupFlow.Choice(location: processingLocation, localModel: localModel)
    }

    /// A model whose download finished took over from the choice setup
    /// opened with: that is the app's doing, so it becomes the choice in use,
    /// and the one shown unless the person picked another meanwhile.
    private func followAutomaticSwitch() {
        guard let unchangedChoice else { return }
        if let pending = system.pendingModel() { awaitedModel = pending }
        let inUse = system.presetInUse()
        guard let awaitedModel, inUse != unchangedChoice.preset,
              inUse == SetupFlow.processingPreset(location: .onThisMac, localModel: awaitedModel) else { return }
        let isShown = choice == unchangedChoice
        let next = SetupFlow.choice(for: inUse)
        self.unchangedChoice = next
        self.awaitedModel = nil
        guard isShown else { return }
        processingLocation = next.location
        localModel = next.localModel
        // Progress saved so far names the choice it replaced.
        guard isActive, var saved = SetupFlow.loadSavedProgress(from: system.progressDefaults) else { return }
        saved.processingLocation = next.location
        saved.localModel = next.localModel
        SetupFlow.saveProgress(saved, to: system.progressDefaults)
    }

    /// The model that takes over when its download finishes, for the summary.
    var modelTakingOver: SetupFlow.LocalModel? {
        processingLocation == .recordOnly ? nil : downloadToKeep
    }

    private var isChoiceUnchanged: Bool {
        unchangedChoice == choice && system.presetInUse() == choice.preset
    }

    /// The provider and the key in use stay as they are: nothing to check.
    var isAPIKeyUnchanged: Bool {
        isChoiceUnchanged && processingLocation == .apiProvider
            && trimmedAPIKey == appState.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var notificationsAllowed: Bool { SetupFlow.isNotificationAuthorizationGranted(notificationStatus) }

    var areRemindersOn: Bool { system.areRemindersOn() && notificationsAllowed }

    var isSyncOn: Bool { sync?.controller.isEnabled == true }

    var download: SetupModelDownload { system.download(localModel) }

    var situation: SetupFlow.Situation {
        var situation = SetupFlow.Situation()
        situation.processingLocation = processingLocation
        situation.localModel = localModel
        situation.recordOnlySource = recordOnlyAudioSource
        situation.isModelReady = download.state == .ready || isChoiceUnchanged
        situation.showsDownload = showsDownload && processingLocation == .onThisMac
        situation.isAPIKeyValidated = isAPIKeyValidated || isAPIKeyUnchanged
        situation.isValidatingKey = isValidatingKey
        if microphone == .granted { situation.granted.insert(.microphone) }
        if microphone == .refused { situation.refused.insert(.microphone) }
        switch system.speechRecognition() {
        case .granted: situation.granted.insert(.speechRecognition)
        case .refused: situation.refused.insert(.speechRecognition)
        case .notAsked: break
        }
        if system.hasScreenRecording() { situation.granted.insert(.screenRecording) }
        if accessibilityGranted { situation.granted.insert(.accessibility) }
        situation.waived = waivedPermissions
        situation.isCalendarConnected = isCalendarConnected
        situation.isSyncAvailable = sync != nil
        situation.isTurningOnSync = sync.map { $0.isStartingSync || $0.controller.isTurningOn } ?? false
        situation.hasRecordingShortcut = hasRecordingShortcut
        situation.isCapturingShortcut = isCapturingShortcut
        return situation
    }

    // MARK: Moving

    func start() {
        guard !isActive, !hasStopped else { return }
        isActive = true
        apiKeyInput = appState.apiKey
        appState.refreshNativeWhisperInstallStatus()
        refreshPermissionStatuses()
        restoreSavedProgress()
    }

    /// Stops when `window` closes, by its own observer: nothing depends on
    /// what else hears of it, or first.
    func stop(whenClosing window: AnyObject) {
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
            .store(in: &changes)
    }

    /// The window closed. Called again when its view goes away.
    func stop() {
        guard !hasStopped else { return }
        hasStopped = true
        isActive = false
        permissionTimer?.invalidate()
        sync?.cancelChoosing()
        appState.resumeHotkeyMonitoringAfterShortcutCapture()
    }

    func goForward() {
        guard SetupFlow.canContinue(from: step, in: situation),
              let next = SetupFlow.step(after: step, in: situation) else { return }
        permissionsChangedBeforeCompletion = false
        show(next)
    }

    func goBack() {
        guard !isValidatingKey, let previous = SetupFlow.step(before: step, in: situation) else { return }
        keyValidationError = nil
        show(previous)
    }

    /// "Later". Leaving the sync step also stops waiting for Google.
    func skip() {
        guard SetupFlow.canSkip(step, in: situation),
              let next = SetupFlow.step(after: step, in: situation) else { return }
        // Later takes back a yes that still waits for Accessibility.
        if step == .paste { wantsPaste = false }
        show(next)
    }

    /// Leaves the key screen for the list of ways to transcribe.
    func chooseAnotherWay() {
        guard !isValidatingKey else { return }
        show(.transcribe)
    }

    func continueWithoutPermission() {
        guard SetupFlow.canContinueWithoutPermission(in: situation) else { return }
        waivedPermissions.formUnion(situation.microphoneStepPermissions.subtracting(situation.granted))
        goForward()
    }

    private func show(_ next: SetupFlow.Step) {
        guard isActive else { return }
        if step == .sync, next != .sync { sync?.cancelChoosing() }
        step = next
        permissionTimer?.invalidate()
        switch next {
        case .microphone, .macAudio, .paste, .reminders:
            refreshPermissionStatuses()
            startPermissionPolling()
        case .calendar:
            system.refreshCalendar()
        case .sync:
            if !isSyncOn { sync?.startChoosing() }
        default:
            break
        }
        // Screen Recording can be granted from its step, or straight in
        // System Settings at any later one, and either relaunches Quill
        // (#516).
        switch next {
        case .welcome, .transcribe, .apiKey: break
        default: saveProgress()
        }
    }

    // MARK: How to transcribe

    /// Continue on the list. Nothing was applied before it; My API key is
    /// applied after its key is checked and its consent given.
    func confirmTranscription() {
        followAutomaticSwitch()
        guard isActive, SetupFlow.canContinue(from: .transcribe, in: situation),
              let preset = situation.preset else { return }
        waivedPermissions = []
        showsDownload = false
        // What is in use stays, with a model that waits to take over.
        if preset != .apiStandard, !isChoiceUnchanged {
            apply(preset)
            if processingLocation == .onThisMac, !situation.isModelReady {
                system.startDownload(localModel)
                showsDownload = true
            }
        }
        goForward()
    }

    private func apply(_ preset: SetupFlow.ProcessingPreset) {
        unchangedChoice = nil
        awaitedModel = nil
        resumingDownload = nil
        system.forgetPendingModel()
        if keepsChoiceInUse, system.presetInUse() == preset { return }
        system.applyPreset(preset)
    }

    func retryDownload() {
        system.startDownload(localModel)
    }

    /// Apple Speech, which is already in use, stays the choice.
    func stopDownload() {
        system.stopDownload(localModel)
        downloadDidStop()
    }

    /// Stopped here or in Settings: it doesn't start again by itself, after
    /// a relaunch either.
    private func downloadDidStop() {
        localModel = .appleSpeech
        showsDownload = false
        resumingDownload = nil
        updateSavedDownload()
        // Nor is it the choice again after a relaunch.
        if isActive, var saved = SetupFlow.loadSavedProgress(from: system.progressDefaults) {
            saved.localModel = localModel
            SetupFlow.saveProgress(saved, to: system.progressDefaults)
        }
        if step == .download { show(.transcribe) }
    }

    /// Looks at the app's state once it has changed; `objectWillChange`
    /// comes before, and often.
    private func checkAppStateSoon() {
        guard isActive, !isCheckingAppState else { return }
        isCheckingAppState = true
        DispatchQueue.main.async { [weak self] in
            self?.isCheckingAppState = false
            self?.appStateDidChange()
        }
    }

    private func appStateDidChange() {
        guard isActive, !system.isTerminating() else { return }
        followAutomaticSwitch()
        if showsDownload, localModel != .appleSpeech, system.pendingModel() == nil, download.state == .notDownloaded {
            downloadDidStop()
        } else {
            updateSavedDownload()
        }
    }

    /// Progress that is already saved follows what still downloads.
    private func updateSavedDownload() {
        guard isActive, downloadToKeep != savedDownload,
              var saved = SetupFlow.loadSavedProgress(from: system.progressDefaults) else { return }
        saved.downloadingModel = downloadToKeep
        savedDownload = saved.downloadingModel
        SetupFlow.saveProgress(saved, to: system.progressDefaults)
    }

    /// Continue on the key screen: checks the key, asks for consent where
    /// its provider has none, then saves it and goes on.
    func confirmAPIKey() {
        guard isActive, step == .apiKey, !isValidatingKey else { return }
        followAutomaticSwitch()
        guard !isAPIKeyValidated, !isAPIKeyUnchanged else {
            if !isChoiceUnchanged { apply(.apiStandard) }
            goForward()
            return
        }
        validateAPIKey()
    }

    private func validateAPIKey() {
        let key = trimmedAPIKey
        guard !key.isEmpty else { return }

        isValidatingKey = true
        validatedAPIKey = nil
        keyValidationError = nil
        let baseURL = appState.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBaseURL = baseURL.isEmpty ? AppState.defaultAPIBaseURL : baseURL

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await system.checkAPIKey(key, resolvedBaseURL)
            guard isActive else { return }
            isValidatingKey = false
            guard result == .valid else {
                keyValidationError = APIKeyCheckCopy.reason(for: result) ?? String(
                    localized: "Validation failed. Please check your API key and try again."
                )
                return
            }
            // Asks before the key is saved for a provider without
            // consent; cancelling a new key doesn't save it and clears the
            // field (#693). A sheet that's already up keeps its own request.
            guard cloudConsentRequest == nil else { return }
            let savedKey = appState.apiKey
            cloudConsentRequest = CloudConsentRequest.applying(
                {
                    // Settings can change the URL while the sheet is up, so
                    // this reads it when consent is checked.
                    if $0.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        $0.apiBaseURL = AppState.defaultAPIBaseURL
                    }
                    $0.apiKey = key
                },
                appState: appState,
                cancelNoteKey: key == savedKey
                    ? CloudConsentCopy.cancelChangesNothingKey
                    : CloudConsentCopy.cancelClearsKeyKey,
                apply: { [weak self] in
                    guard let self, isActive else { return }
                    appState.apiKey = key
                    validatedAPIKey = key
                    confirmAPIKey()
                },
                cancel: { [weak self] in self?.apiKeyInput = key == savedKey ? savedKey : "" }
            )
        }
    }

    // MARK: Permissions

    func requestMicrophone() {
        system.requestMicrophone { [weak self] in self?.refreshPermissionStatuses() }
    }

    func requestScreenRecording() {
        // Granting it makes macOS quit and reopen Quill (#516).
        saveProgress()
        system.requestScreenRecording()
    }

    /// The paste step's button: the yes to pasting. It turns on at once, or
    /// as soon as Accessibility is granted.
    func requestPaste() {
        guard isActive else { return }
        guard !accessibilityGranted else {
            system.turnOnPaste()
            goForward()
            return
        }
        wantsPaste = true
        saveProgress()
        system.requestAccessibility()
    }

    func refreshPermissionStatuses() {
        guard isActive else { return }
        refreshPolledPermissionStatuses()
        Task { @MainActor in
            let status = await system.notificationStatus()
            guard isActive else { return }
            if status != notificationStatus { notificationStatus = status }
        }
    }

    func appDidBecomeActive() {
        refreshPermissionStatuses()
        if step == .calendar { system.refreshCalendar() }
    }

    private func refreshPolledPermissionStatuses() {
        guard isActive else { return }
        let microphone = system.microphone()
        if microphone != self.microphone { self.microphone = microphone }
        let accessibility = system.hasAccessibility()
        if accessibility != accessibilityGranted { accessibilityGranted = accessibility }
        if wantsPaste, accessibility {
            wantsPaste = false
            system.turnOnPaste()
            saveProgress()
        }
        system.refresh()
    }

    private func startPermissionPolling() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.refreshPolledPermissionStatuses() }
            }
        }
    }

    // MARK: Calendar and reminders

    /// Allowing it opens the app's own list of calendars, where at least one
    /// is chosen; `calendarSheetDidClose` then goes on.
    func connectCalendar() {
        guard isActive else { return }
        guard !isCalendarConnected else {
            goForward()
            return
        }
        // Not once the step was left with Later, or the window closed.
        let isWanted: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return isActive && step == .calendar
        }
        switch system.calendar() {
        case .notConnected: system.connectCalendar(isWanted)
        case .needsAccess: system.askForCalendarAgain(isWanted)
        case .connected(needsSelection: true): system.chooseCalendars()
        case .connected(needsSelection: false): goForward()
        }
    }

    /// Choosing a calendar is the answer to this step.
    func calendarSheetDidClose() {
        if step == .calendar, isCalendarConnected { goForward() }
    }

    func turnOnReminders() {
        guard notificationStatus != .denied else {
            system.openNotificationSettings()
            return
        }
        Task { @MainActor in
            let granted = await system.requestNotifications()
            let status = await system.notificationStatus()
            guard isActive else { return }
            notificationStatus = status
            guard granted else { return }
            system.turnOnReminders()
            if step == .reminders { goForward() }
        }
    }

    // MARK: Sync

    /// Turns on right here, as Settings › Sync does, so a failure is said
    /// where it can be tried again.
    func turnOnSync() {
        guard let sync, !isSyncOn else { return }
        // A failed try closed the choice.
        if !sync.isChoosingPlace { sync.startChoosing(on: sync.chosenPlace) }
        sync.turnOn()
    }

    /// Goes on by itself once sync is on.
    func syncDidTurnOn() {
        if step == .sync { goForward() }
    }

    // MARK: Finishing

    /// Whether setup is done. A permission taken back meanwhile goes back
    /// to its step instead.
    func finish() -> Bool {
        guard isActive else { return false }
        refreshPolledPermissionStatuses()
        if let blocked = SetupFlow.blockedStep(in: situation) {
            permissionsChangedBeforeCompletion = blocked != .transcribe
            show(blocked)
            return false
        }
        if processingLocation == .recordOnly, let recordOnlyAudioSource,
           recordOnlyAudioSource != system.audioSourceInUse() {
            system.selectAudioSource(recordOnlyAudioSource)
        }
        SetupFlow.clearSavedProgress(in: system.progressDefaults)
        system.progressDefaults.removeObject(forKey: SetupFlow.rerunKey)
        // Nothing is saved or applied from here on.
        isActive = false
        return true
    }

    // MARK: Resuming (#516)

    private func saveProgress() {
        guard isActive else { return }
        savedDownload = downloadToKeep
        SetupFlow.saveProgress(
            SetupFlow.SavedProgress(
                step: step,
                processingLocation: processingLocation,
                localModel: localModel,
                recordOnlyAudioSourceID: recordOnlyAudioSource?.id,
                waivedPermissions: waivedPermissions.sorted { $0.rawValue < $1.rawValue },
                downloadingModel: savedDownload,
                wantsPaste: wantsPaste,
                savedAt: Date()
            ),
            to: system.progressDefaults
        )
    }

    /// Fills in the saved choices once, then reopens at the saved step, or
    /// at the first step that can't be passed any more, such as a
    /// permission taken back.
    private func restoreSavedProgress() {
        let saved = SetupFlow.loadSavedProgress(from: system.progressDefaults)
        SetupFlow.clearSavedProgress(in: system.progressDefaults)
        guard let saved, saved.isRecent(now: Date()) else { return }
        processingLocation = saved.processingLocation
        localModel = saved.localModel
        recordOnlyAudioSource = saved.recordOnlyAudioSource
        waivedPermissions = Set(saved.waivedPermissions ?? [])
        wantsPaste = saved.wantsPaste ?? false
        // It was applied before the relaunch.
        unchangedChoice = choice
        keepsChoiceInUse = true
        awaitedModel = saved.downloadingModel
        guard step == .welcome else { return }
        let resumed = SetupFlow.resumeStep(savedStep: saved.step, in: situation)
        // Started again before the step is saved, so it is saved with it.
        if let model = saved.downloadingModel { resumeDownload(of: model) }
        if resumed != .welcome { show(resumed) }
    }

    /// The relaunch ended a download that was still running: it goes on, or
    /// the model takes over if it had just finished. A Local AI model's files
    /// are checked first.
    private func resumeDownload(of model: SetupFlow.LocalModel) {
        resumingDownload = model
        Task { @MainActor in
            if case .localAIModel = model { await appState.waitForLocalAIInstallStateRefresh() }
            guard isActive, resumingDownload == model else { return }
            resumingDownload = nil
            switch system.download(model).state {
            case .notDownloaded: system.startDownload(model)
            case .ready: system.switchToModel(model)
            case .downloading, .failed: break
            }
            updateSavedDownload()
        }
    }
}
