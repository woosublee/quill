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

    var calendar: () -> AppleCalendarRowState
    var refreshCalendar: () -> Void
    var connectCalendar: () -> Void
    var askForCalendarAgain: () -> Void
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
    /// Whether the app already transcribes this way.
    var isInUse: (SetupFlow.ProcessingPreset) -> Bool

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
            calendar: { appState.appleCalendarRowState },
            refreshCalendar: { appState.refreshAppleCalendarAuthorization() },
            connectCalendar: { appState.connectAppleCalendar() },
            askForCalendarAgain: { appState.askForAppleCalendarAccessAgain() },
            chooseCalendars: { appState.calendarSelectionSheetProvider = .apple },
            areRemindersOn: { appState.calendarRecordingRemindersEnabled },
            turnOnReminders: { appState.calendarRecordingRemindersEnabled = true },
            download: { SetupModelDownload(of: $0, in: appState) },
            startDownload: { model in
                // The last model chosen is the one that takes over when ready.
                appState.cancelNativeWhisperAutoSelection()
                appState.cancelLocalAITranscriptionAutoSelection()
                switch model {
                case .appleSpeech: break
                case .nativeWhisper: appState.installNativeWhisperModel()
                case .localAIModel(let id): appState.selectLocalAITranscriptionModel(id)
                }
            },
            stopDownload: { model in
                switch model {
                case .appleSpeech:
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
            isInUse: { preset in
                guard appState.transcriptionEnabled else { return preset == .recordOnly }
                switch (preset, appState.currentNoteBrowserTranscriptionChoice) {
                case (.localAppleSpeech, .appleLive), (.localNativeWhisper, .nativeWhisper),
                     (.apiStandard, .apiStandard), (.apiStandard, .apiRealtime):
                    return true
                case (.localAIModel(let id), .localAI(let modelID)):
                    return id == modelID
                default:
                    return false
                }
            },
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
        case .appleSpeech:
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
    private var permissionTimer: Timer?
    /// Setup was run again, or resumed: continuing with the way already in
    /// use leaves cleanup and Context as they are.
    private var keepsChoiceInUse = false
    private var syncChanges: AnyCancellable?

    let appState: AppState
    let system: SetupSystem
    var sync: SyncTurnOnModel? { system.sync }

    init(appState: AppState, isRerun: Bool, system: SetupSystem? = nil) {
        self.appState = appState
        self.system = system ?? .live(appState)
        // The steps and the buttons read the sync model through this object.
        if let sync = self.system.sync {
            syncChanges = sync.objectWillChange.merge(with: sync.controller.objectWillChange)
                .sink { [weak self] in self?.objectWillChange.send() }
        }
        guard isRerun else { return }
        keepsChoiceInUse = true
        if appState.transcriptionEnabled {
            switch appState.currentNoteBrowserTranscriptionChoice {
            case .apiStandard, .apiRealtime:
                processingLocation = .apiProvider
            case .nativeWhisper:
                localModel = .nativeWhisper
            case .localAI(let id):
                localModel = .localAIModel(id: id)
            case .appleLive, .legacyMlxWhisper:
                break
            }
        } else {
            processingLocation = .recordOnly
        }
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

    var isCalendarConnected: Bool { system.calendar() == .connected(needsSelection: false) }

    var notificationsAllowed: Bool { SetupFlow.isNotificationAuthorizationGranted(notificationStatus) }

    var areRemindersOn: Bool { system.areRemindersOn() && notificationsAllowed }

    var isSyncOn: Bool { sync?.controller.isEnabled == true }

    var download: SetupModelDownload { system.download(localModel) }

    var situation: SetupFlow.Situation {
        var situation = SetupFlow.Situation()
        situation.processingLocation = processingLocation
        situation.localModel = localModel
        situation.recordOnlySource = recordOnlyAudioSource
        situation.isModelReady = download.state == .ready
        situation.showsDownload = showsDownload && processingLocation == .onThisMac
        situation.isAPIKeyValidated = isAPIKeyValidated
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
        apiKeyInput = appState.apiKey
        appState.refreshNativeWhisperInstallStatus()
        refreshPermissionStatuses()
        restoreSavedProgress()
    }

    func stop() {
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
        case .welcome, .transcribe, .apiKey, .download: break
        default: saveProgress()
        }
    }

    // MARK: How to transcribe

    /// Continue on the list. Nothing was applied before it; My API key is
    /// applied after its key is checked and its consent given.
    func confirmTranscription() {
        guard SetupFlow.canContinue(from: .transcribe, in: situation), let preset = situation.preset else { return }
        waivedPermissions = []
        showsDownload = false
        if preset != .apiStandard {
            applyUnlessUnchanged(preset)
            if processingLocation == .onThisMac, !situation.isModelReady {
                system.startDownload(localModel)
                showsDownload = true
            }
        }
        goForward()
    }

    private func applyUnlessUnchanged(_ preset: SetupFlow.ProcessingPreset) {
        system.forgetPendingModel()
        if keepsChoiceInUse, system.isInUse(preset) { return }
        system.applyPreset(preset)
    }

    func retryDownload() {
        system.startDownload(localModel)
    }

    /// Apple Speech, which is already in use, stays the choice.
    func stopDownload() {
        system.stopDownload(localModel)
        localModel = .appleSpeech
        showsDownload = false
        show(.transcribe)
    }

    /// Continue on the key screen: checks the key, asks for consent where
    /// its provider has none, then saves it and goes on.
    func confirmAPIKey() {
        guard step == .apiKey, !isValidatingKey else { return }
        guard !isAPIKeyValidated else {
            applyUnlessUnchanged(.apiStandard)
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

        Task { @MainActor in
            let result = await system.checkAPIKey(key, resolvedBaseURL)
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
                    guard let self else { return }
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

    func refreshPermissionStatuses() {
        refreshPolledPermissionStatuses()
        Task { @MainActor in
            let status = await system.notificationStatus()
            if status != notificationStatus { notificationStatus = status }
        }
    }

    func appDidBecomeActive() {
        refreshPermissionStatuses()
        if step == .calendar { system.refreshCalendar() }
    }

    private func refreshPolledPermissionStatuses() {
        let microphone = system.microphone()
        if microphone != self.microphone { self.microphone = microphone }
        let accessibility = system.hasAccessibility()
        if accessibility != accessibilityGranted { accessibilityGranted = accessibility }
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
        switch system.calendar() {
        case .notConnected: system.connectCalendar()
        case .needsAccess: system.askForCalendarAgain()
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
            notificationStatus = await system.notificationStatus()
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
        refreshPolledPermissionStatuses()
        if let blocked = SetupFlow.blockedStep(in: situation) {
            permissionsChangedBeforeCompletion = blocked != .transcribe
            show(blocked)
            return false
        }
        if processingLocation == .recordOnly, let recordOnlyAudioSource {
            appState.selectAudioSource(recordOnlyAudioSource)
        }
        SetupFlow.clearSavedProgress(in: system.progressDefaults)
        return true
    }

    // MARK: Resuming (#516)

    private func saveProgress() {
        SetupFlow.saveProgress(
            SetupFlow.SavedProgress(
                step: step,
                processingLocation: processingLocation,
                localModel: localModel,
                recordOnlyAudioSourceID: recordOnlyAudioSource?.id,
                waivedPermissions: waivedPermissions.sorted { $0.rawValue < $1.rawValue },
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
        keepsChoiceInUse = true
        guard step == .welcome else { return }
        let resumed = SetupFlow.resumeStep(savedStep: saved.step, in: situation)
        if resumed != .welcome { show(resumed) }
        resumeDownloadIfNeeded()
    }

    /// The relaunch ended a download that was still running: the model was
    /// chosen, so it goes on, or takes over if it had just finished. A Local
    /// AI model's files are checked first.
    private func resumeDownloadIfNeeded() {
        guard processingLocation == .onThisMac, localModel != .appleSpeech else { return }
        let model = localModel
        Task { @MainActor in
            if case .localAIModel = model { await appState.waitForLocalAIInstallStateRefresh() }
            guard processingLocation == .onThisMac, localModel == model else { return }
            switch system.download(model).state {
            case .notDownloaded:
                system.startDownload(model)
            case .ready:
                if let preset = situation.preset { applyUnlessUnchanged(preset) }
            case .downloading, .failed:
                break
            }
        }
    }
}
