import Foundation
import UserNotifications

@main
struct SetupFlowTests {
    static func main() throws {
        testProcessingStartsWithoutSelection()
        testLocalDefaultsToAppleSpeech()
        testLocalAIModelPresetMatchesNativeWhisperPermissions()
        testRecordOnlyPresetAndPermissions()
        testRecordOnlyRequiresExplicitAudioSource()
        testPermissionsFollowRecordOnlyAudioSource()
        testRecordOnlyPermissionProgress()
        testRecordOnlyDraftDoesNotChangeOtherPresets()
        try testProcessingOffersRecordOnlyAlongsideLocalAndAPI()
        try testAccessibilityPermissionIsOptional()
        testNotificationAuthorizationGrantedStates()
        testNotificationActionTitles()
        try testStepsFollowWhatWasChosen()
        try testMicrophoneStepAsksOnlyForWhatIsNeeded()
        testMacAudioIsRequiredOnlyToRecordIt()
        testOtherStepsNeeds()
        try testSetupWindowIsResizable()
        try testSetupCompletionSharesPostSetupInitializationWithLaunch()
        try testNativeWhisperDownloadDoesNotLockProcessing()
        try testNothingAppliesBeforeContinue()
        try testShortcutStepConfiguresHoldAndToggle()
        try testChoicesAreKeyboardAndVoiceOverSelectable()
        try testStepChangesMoveVoiceOverToHeading()
        try testPermissionGrantsAreAnnounced()
        testSavedProgressRoundTrips()
        testResumeStopsAtTheFirstBlockedStep()
        testProgressSavedByTheOldSetupIsRead()
        try testSetupSavesAndRestoresProgress()
        try testConnectionsStartOffAndExistingUsersSeeThemOnce()
        try testEveryStepStringIsTranslated()
        print("SetupFlowTests passed")
    }

    private static func testProcessingStartsWithoutSelection() {
        assert(
            SetupFlow.processingPreset(
                location: nil,
                localModel: .appleSpeech
            ) == nil
        )
    }

    private static func testLocalAIModelPresetMatchesNativeWhisperPermissions() {
        let preset = SetupFlow.processingPreset(
            location: .onThisMac,
            localModel: .localAIModel(id: "gemma-4-e4b-it")
        )
        assert(preset == .localAIModel(id: "gemma-4-e4b-it"))
        assert(
            SetupFlow.requiredPermissions(for: .localAIModel(id: "gemma-4-e4b-it"))
                == SetupFlow.requiredPermissions(for: .localNativeWhisper)
        )
        assert(
            SetupFlow.requiredPermissions(for: .localAIModel(id: "gemma-4-e4b-it"))
                == [.microphone]
        )
    }

    private static func testLocalDefaultsToAppleSpeech() {
        assert(SetupFlow.LocalModel.default == .appleSpeech)
        assert(
            SetupFlow.processingPreset(
                location: .onThisMac,
                localModel: .default
            ) == .localAppleSpeech
        )
        assert(
            SetupFlow.processingPreset(
                location: .onThisMac,
                localModel: .nativeWhisper
            ) == .localNativeWhisper
        )
        assert(
            SetupFlow.processingPreset(
                location: .apiProvider,
                localModel: .appleSpeech
            ) == .apiStandard
        )
    }

    private static func testRecordOnlyPresetAndPermissions() {
        assert(
            SetupFlow.processingPreset(
                location: .recordOnly,
                localModel: .appleSpeech
            ) == .recordOnly
        )
        assert(
            SetupFlow.requiredPermissions(for: .recordOnly) == [.microphone]
        )
        assert(
            SetupFlow.requiredPermissions(for: .localAppleSpeech)
                == [.microphone, .speechRecognition]
        )
        assert(
            SetupFlow.requiredPermissions(for: .localNativeWhisper)
                == [.microphone]
        )
        assert(
            SetupFlow.requiredPermissions(for: .apiStandard)
                == [.microphone]
        )
    }

    private static func testRecordOnlyRequiresExplicitAudioSource() {
        assert(!SetupFlow.hasRequiredAudioSource(for: .recordOnly, recordOnlySource: nil))
        for source in AudioRecordingSource.allCases {
            assert(SetupFlow.hasRequiredAudioSource(for: .recordOnly, recordOnlySource: source))
        }
        for preset: SetupFlow.ProcessingPreset in [.localAppleSpeech, .localNativeWhisper, .apiStandard] {
            assert(SetupFlow.hasRequiredAudioSource(for: preset, recordOnlySource: nil))
        }
    }

    private static func testPermissionsFollowRecordOnlyAudioSource() {
        let cases: [(AudioRecordingSource, Set<SetupFlow.Permission>)] = [
            (.microphone, [.microphone]),
            (.systemAudio, [.screenRecording]),
            (.microphoneAndSystemAudio, [.microphone, .screenRecording]),
        ]
        for (source, expected) in cases {
            assert(SetupFlow.requiredPermissions(for: .recordOnly, audioSource: source) == expected)
        }
    }

    private static func testRecordOnlyPermissionProgress() {
        let cases: [(AudioRecordingSource?, Set<SetupFlow.Permission>, Bool)] = [
            (nil, [], false),
            (nil, [.microphone, .screenRecording, .speechRecognition, .accessibility], false),
            (.microphone, [], false),
            (.microphone, [.screenRecording], false),
            (.microphone, [.microphone], true),
            (.systemAudio, [], false),
            (.systemAudio, [.microphone], false),
            (.systemAudio, [.screenRecording], true),
            (.microphoneAndSystemAudio, [.microphone], false),
            (.microphoneAndSystemAudio, [.screenRecording], false),
            (.microphoneAndSystemAudio, [.microphone, .screenRecording], true),
        ]
        for (source, granted, expected) in cases {
            assert(
                SetupFlow.canContinuePermissions(
                    for: .recordOnly,
                    recordOnlySource: source,
                    grantedPermissions: granted
                ) == expected
            )
        }

        var selectedSource: AudioRecordingSource? = .systemAudio
        let granted: Set<SetupFlow.Permission> = [.screenRecording]
        assert(SetupFlow.canContinuePermissions(
            for: .recordOnly, recordOnlySource: selectedSource, grantedPermissions: granted
        ))
        selectedSource = .microphoneAndSystemAudio
        assert(!SetupFlow.canContinuePermissions(
            for: .recordOnly, recordOnlySource: selectedSource, grantedPermissions: granted
        ))
        selectedSource = .systemAudio
        assert(SetupFlow.canContinuePermissions(
            for: .recordOnly, recordOnlySource: selectedSource, grantedPermissions: granted
        ))
        assert(!SetupFlow.canContinuePermissions(
            for: .recordOnly, recordOnlySource: selectedSource, grantedPermissions: []
        ))
    }

    private static func testRecordOnlyDraftDoesNotChangeOtherPresets() {
        let cases: [(SetupFlow.ProcessingPreset, Set<SetupFlow.Permission>)] = [
            (.localAppleSpeech, [.microphone, .speechRecognition]),
            (.localNativeWhisper, [.microphone]),
            (.apiStandard, [.microphone]),
        ]
        for (preset, expected) in cases {
            for source in AudioRecordingSource.allCases {
                assert(SetupFlow.requiredPermissions(for: preset, audioSource: source) == expected)
                assert(!SetupFlow.canContinuePermissions(
                    for: preset, recordOnlySource: source, grantedPermissions: [.screenRecording]
                ))
                assert(SetupFlow.canContinuePermissions(
                    for: preset, recordOnlySource: source, grantedPermissions: expected
                ))
            }
        }
    }

    private static func testProcessingOffersRecordOnlyAlongsideLocalAndAPI() throws {
        let choices = try choicesSource()

        assert(choices.contains("row(\"Apple Speech\""))
        assert(choices.contains("model: .nativeWhisper)"))
        assert(choices.contains("model: .localAIModel(id: model.id))"))
        assert(choices.contains("row(\"My API key\""))
        assert(choices.contains("row(\"Record only\""))
        assert(choices.contains("location: .recordOnly"))
        assert(choices.contains("location: .onThisMac"))
        assert(choices.contains("location: .apiProvider"))
        // Only the models this Mac has the memory for.
        assert(choices.contains("appState.localAITranscriptionChoices"))
        // What to record is picked where Record only is, never assumed.
        assert(choices.contains("controller.recordOnlyAudioSource = source"))
        var situation = SetupFlow.Situation()
        situation.processingLocation = .recordOnly
        assert(!SetupFlow.canContinue(from: .transcribe, in: situation), "Record only needs an audio source first")
        for source in AudioRecordingSource.allCases {
            situation.recordOnlySource = source
            assert(SetupFlow.canContinue(from: .transcribe, in: situation))
        }
        situation.processingLocation = nil
        assert(!SetupFlow.canContinue(from: .transcribe, in: situation))
    }

    private static func testAccessibilityPermissionIsOptional() throws {
        let presets: [SetupFlow.ProcessingPreset] = [
            .recordOnly, .localAppleSpeech, .localNativeWhisper, .localAIModel(id: "m"), .apiStandard,
        ]
        for preset in presets {
            for source in AudioRecordingSource.allCases {
                assert(!SetupFlow.requiredPermissions(for: preset, audioSource: source).contains(.accessibility))
            }
        }
        let situation = SetupFlow.Situation(processingLocation: .onThisMac)
        assert(SetupFlow.steps(in: situation).contains(.paste))
        assert(SetupFlow.canSkip(.paste, in: situation))
        assert(SetupFlow.canContinue(from: .paste, in: situation))
        let view = try source("Sources/SetupView.swift")
        assert(view.contains("if controller.accessibilityGranted { return continueAction }"))
        assert(view.contains("controller.system.requestAccessibility()"))
        let text = try source("Sources/SetupController.swift")
        assert(text.contains("requestAccessibility: { appState.openAccessibilitySettings() }"))
    }

    private static func testNotificationAuthorizationGrantedStates() {
        assert(SetupFlow.isNotificationAuthorizationGranted(.authorized))
        assert(SetupFlow.isNotificationAuthorizationGranted(.provisional))
        assert(!SetupFlow.isNotificationAuthorizationGranted(.notDetermined))
        assert(!SetupFlow.isNotificationAuthorizationGranted(.denied))
    }

    private static func testNotificationActionTitles() {
        assert(SetupFlow.notificationPermissionActionTitle(for: .notDetermined) == "Allow Notifications")
        assert(SetupFlow.notificationPermissionActionTitle(for: .denied) == "Open Settings")
    }

    private static func testStepsFollowWhatWasChosen() throws {
        var situation = SetupFlow.Situation(processingLocation: .onThisMac)
        situation.isSyncAvailable = true
        assert(SetupFlow.steps(in: situation) == [
            .welcome, .transcribe, .microphone, .macAudio, .paste, .calendar, .sync, .shortcut, .ready,
        ])
        assert(SetupFlow.dots(at: .macAudio, in: situation) == (2, 8))
        assert(SetupFlow.dots(at: .ready, in: situation) == (7, 8))

        // Reminders are asked about only once a calendar is connected, on
        // the calendar's dot.
        situation.isCalendarConnected = true
        assert(SetupFlow.step(after: .calendar, in: situation) == .reminders)
        assert(SetupFlow.dots(at: .reminders, in: situation) == (4, 8))
        situation.isCalendarConnected = false
        assert(SetupFlow.step(after: .calendar, in: situation) == .sync)

        // No sync step where sync can't be turned on.
        situation.isSyncAvailable = false
        assert(!SetupFlow.steps(in: situation).contains(.sync))
        assert(SetupFlow.step(after: .calendar, in: situation) == .shortcut)
        assert(SetupFlow.dots(at: .ready, in: situation) == (6, 7))

        // The key and the download share the dot of the choice they are for.
        situation.processingLocation = .apiProvider
        assert(SetupFlow.step(after: .transcribe, in: situation) == .apiKey)
        assert(SetupFlow.dots(at: .apiKey, in: situation) == (1, 7))
        situation.processingLocation = .onThisMac
        situation.showsDownload = true
        assert(SetupFlow.step(after: .transcribe, in: situation) == .download)
        // One that just finished may have left the list while on screen.
        situation.showsDownload = false
        assert(SetupFlow.step(after: .download, in: situation) == .microphone)
        assert(SetupFlow.step(before: .download, in: situation) == .transcribe)
        assert(SetupFlow.step(before: .welcome, in: situation) == nil)
        assert(SetupFlow.step(after: .ready, in: situation) == nil)

        // Recording only system audio needs no microphone step.
        situation.processingLocation = .recordOnly
        situation.recordOnlySource = .systemAudio
        assert(SetupFlow.step(after: .transcribe, in: situation) == .macAudio)

        let view = try source("Sources/SetupView.swift")
        assert(view.contains("ScrollView"))
        // AI tools left setup; Settings has them (#1029).
        assert(!view.contains("wantsMCP") && !view.contains("mcpDisclosure"))
        for removed in ["skipAPIKeyForLocalOnly", "SetupProviderSettingsSheet", "testTranscriptionStep"] {
            assert(!view.contains(removed))
        }
    }

    private static func testMicrophoneStepAsksOnlyForWhatIsNeeded() throws {
        var situation = SetupFlow.Situation(processingLocation: .onThisMac)
        assert(situation.microphoneStepPermissions == [.microphone, .speechRecognition])
        situation.granted = [.microphone]
        assert(!SetupFlow.canContinue(from: .microphone, in: situation))
        situation.granted = [.microphone, .speechRecognition]
        assert(SetupFlow.canContinue(from: .microphone, in: situation))

        // Apple Speech transcribes while a model downloads, so it needs its
        // permission until then.
        situation.localModel = .nativeWhisper
        situation.isModelReady = false
        assert(situation.preset == .localAppleSpeech)
        assert(situation.microphoneStepPermissions == [.microphone, .speechRecognition])
        situation.isModelReady = true
        assert(situation.preset == .localNativeWhisper)
        assert(situation.microphoneStepPermissions == [.microphone])

        // A way on only once everything missing was refused.
        situation = SetupFlow.Situation(processingLocation: .onThisMac)
        assert(!SetupFlow.canContinueWithoutPermission(in: situation))
        situation.refused = [.microphone]
        assert(!SetupFlow.canContinueWithoutPermission(in: situation), "Speech Recognition wasn't asked for yet")
        situation.granted = [.speechRecognition]
        assert(SetupFlow.canContinueWithoutPermission(in: situation))
        assert(!SetupFlow.canContinue(from: .microphone, in: situation))
        situation.waived = [.microphone]
        assert(SetupFlow.canContinue(from: .microphone, in: situation))
        assert(SetupFlow.canContinue(from: .ready, in: situation), "What was given up on purpose doesn't come back at the end")
        situation.granted = [.microphone, .speechRecognition]
        assert(!SetupFlow.canContinueWithoutPermission(in: situation))
    }

    private static func testMacAudioIsRequiredOnlyToRecordIt() {
        var situation = SetupFlow.Situation(processingLocation: .onThisMac)
        assert(SetupFlow.canSkip(.macAudio, in: situation))
        assert(SetupFlow.canContinue(from: .macAudio, in: situation))
        situation.processingLocation = .recordOnly
        situation.recordOnlySource = .microphone
        assert(SetupFlow.canSkip(.macAudio, in: situation))
        for source in [AudioRecordingSource.systemAudio, .microphoneAndSystemAudio] {
            situation.recordOnlySource = source
            situation.granted = [.microphone]
            assert(!SetupFlow.canSkip(.macAudio, in: situation))
            assert(!SetupFlow.canContinue(from: .macAudio, in: situation))
            // No way around it, refused or not.
            situation.refused = [.screenRecording]
            situation.waived = [.screenRecording]
            assert(!SetupFlow.canContinue(from: .macAudio, in: situation))
            assert(SetupFlow.blockedStep(in: situation) == .macAudio)
            situation.granted.insert(.screenRecording)
            assert(SetupFlow.canContinue(from: .macAudio, in: situation))
            assert(SetupFlow.blockedStep(in: situation) == nil)
            situation.refused = []
            situation.waived = []
        }
    }

    private static func testOtherStepsNeeds() {
        var situation = SetupFlow.Situation(processingLocation: .apiProvider)
        assert(!SetupFlow.canContinue(from: .apiKey, in: situation))
        situation.isAPIKeyValidated = true
        assert(SetupFlow.canContinue(from: .apiKey, in: situation))
        situation.isValidatingKey = true
        assert(!SetupFlow.canContinue(from: .apiKey, in: situation))

        assert(SetupFlow.canContinue(from: .shortcut, in: situation))
        situation.isCapturingShortcut = true
        assert(!SetupFlow.canContinue(from: .shortcut, in: situation))
        situation.isCapturingShortcut = false
        situation.hasRecordingShortcut = false
        assert(!SetupFlow.canContinue(from: .shortcut, in: situation), "One shortcut stays on")

        assert(SetupFlow.canContinue(from: .sync, in: situation))
        situation.isTurningOnSync = true
        assert(!SetupFlow.canContinue(from: .sync, in: situation))
        for step in [SetupFlow.Step.calendar, .reminders, .sync, .paste] {
            assert(SetupFlow.canSkip(step, in: situation))
        }
        for step in [SetupFlow.Step.welcome, .transcribe, .apiKey, .download, .microphone, .shortcut, .ready] {
            assert(!SetupFlow.canSkip(step, in: situation))
        }
    }

    private static func testSetupWindowIsResizable() throws {
        let source = try String(contentsOfFile: "Sources/AppDelegate.swift", encoding: .utf8)
        let setupWindow = sourceBlock(
            in: source,
            from: "private func makeSetupWindow(",
            to: "\n\n    @MainActor\n    func completeSetup()"
        )

        assert(setupWindow.contains("let window = makeSetupWindow(setupView)"))
        assert(setupWindow.contains("width: 640, height: 720"))
        assert(setupWindow.contains(".resizable"))
        assert(setupWindow.contains("window.minSize = NSSize(width: 560, height: 600)"))
        assert(!setupWindow.contains("window.delegate = setupWindowDelegate"))
        assert(!source.contains("private final class SetupWindowDelegate"))
        assert(!source.contains("cancelNativeWhisperInstallForSetupClose()"))
    }

    // Finishing setup must start the same named services as a normal
    // relaunch (MCP, hotkey monitoring, accessibility polling, update
    // checks, Calendar scheduling and health checks, and an enabled Note
    // Browser) instead of a narrower, hand-duplicated subset.
    private static func testSetupCompletionSharesPostSetupInitializationWithLaunch() throws {
        let source = try String(contentsOfFile: "Sources/AppDelegate.swift", encoding: .utf8)

        let launchBody = sourceBlock(
            in: source,
            from: "func applicationDidFinishLaunching(",
            to: "func applicationShouldTerminate("
        )
        assert(launchBody.contains("startPostSetupServices()"))
        assert(!launchBody.contains("appState.startHotkeyMonitoring()"))
        assert(!launchBody.contains("startMCPServer()"))

        // #518: after setup, a Dock click always opens the note browser.
        let reopenBody = sourceBlock(
            in: source,
            from: "func applicationShouldHandleReopen(",
            to: "\n    @MainActor"
        )
        assert(reopenBody.contains("guard appState.hasCompletedSetup else {"))
        assert(reopenBody.contains("showNoteBrowserWindow()"))
        // #882: before setup finishes, a Dock click brings back the setup
        // window: an open one (also minimized or hidden) comes to the front,
        // and only a closed one opens again, so there is never a second wizard.
        let unfinishedBranch = sourceBlock(
            in: reopenBody,
            from: "guard appState.hasCompletedSetup else {",
            to: "showNoteBrowserWindow()"
        )
        assert(unfinishedBranch.contains("if !frontOpenSetupWindow() { showSetupWindow() }"))
        assert(unfinishedBranch.contains("return false"))
        let frontBody = sourceBlock(
            in: source,
            from: "private func frontOpenSetupWindow() -> Bool {",
            to: "\n    }"
        )
        assert(frontBody.contains("isSetupWindowOpen"))
        assert(!frontBody.contains("isVisible"))
        assert(frontBody.contains("deminiaturize(nil)"))
        let showSetupBody = sourceBlock(
            in: source,
            from: "func showSetupWindow(isRerun: Bool = false) {",
            to: "private func frontOpenSetupWindow("
        )
        assert(showSetupBody.contains("isSetupWindowOpen = true"))
        assert(showSetupBody.contains("self.isSetupWindowOpen = false"))
        let handleShowSetupBody = sourceBlock(
            in: source,
            from: "@objc func handleShowSetup() {",
            to: "showSetupWindow(isRerun: wasCompleted)"
        )
        assert(handleShowSetupBody.contains("if frontOpenSetupWindow() { return }"))
        assert(!reopenBody.contains("showSettingsWindow()"))

        let completeSetupBody = sourceBlock(
            in: source,
            from: "func completeSetup()",
            to: "private func startPostSetupServices("
        )
        assert(completeSetupBody.contains("startPostSetupServices()"))
        assert(!completeSetupBody.contains("appState.startHotkeyMonitoring()"))
        assert(!completeSetupBody.contains("appState.startCalendarRecordingReminderScheduling()"))

        let sharedBody = sourceBlock(
            in: source,
            from: "private func startPostSetupServices()",
            to: "private func startMCPServer("
        )
        assert(sharedBody.contains("updateActivationPolicy()"))
        // #518: the note browser is always on, so launch opens it.
        assert(!source.contains("noteBrowserEnabled"))
        assert(sharedBody.contains("showNoteBrowserWindow()"))
        assert(sharedBody.contains("appState.startHotkeyMonitoring()"))
        assert(sharedBody.contains("appState.startAccessibilityPolling()"))
        assert(sharedBody.contains("UpdateManager.shared.startPeriodicChecks()"))
        assert(sharedBody.contains("appState.promptForAccessibilityAccess()"))
        // #528: the MCP server follows Settings › AI Tools, off by default.
        assert(sharedBody.contains("observeMCPServerSetting()"))
        assert(!sharedBody.contains("startMCPServer()"))
        assert(sharedBody.contains("appState.startCalendarRecordingReminderScheduling()"))
        assert(sharedBody.contains("appState.startGoogleCalendarHealthCheck()"))

        let mcpBody = sourceBlock(
            in: source,
            from: "private func startMCPServer() {",
            to: "\n}"
        )
        assert(mcpBody.contains("guard mcpServer == nil else { return }"))
        let observeBody = sourceBlock(
            in: source,
            from: "private func observeMCPServerSetting() {",
            to: "\n    }\n}"
        )
        assert(observeBody.contains("appState.$isMCPServerEnabled"))
        assert(observeBody.contains("self?.startMCPServer()"))
        assert(observeBody.contains("self?.stopMCPServer()"))
        let stopBody = sourceBlock(
            in: source,
            from: "private func stopMCPServer(status: MCPServerStatus = .off) {",
            to: "\n    }"
        )
        assert(stopBody.contains("mcpServer?.stop()"))
        assert(stopBody.contains("mcpServer = nil"))
        assert(stopBody.contains("appState.mcpAdditionalContext = \"\""))
        // A failed listener is let go of, so off and on starts a new one.
        assert(source.contains("self.stopMCPServer(status: .failed)"))
        let server = try String(contentsOfFile: "Sources/MCPServer.swift", encoding: .utf8)
        let serverStop = sourceBlock(in: server, from: "func stop() {", to: "\n    private func track(")
        assert(serverStop.contains("openConnections.removeAll()"))
        assert(serverStop.contains("connections.forEach { $0.cancel() }"))
        assert(server.contains("guard track(connection) else {"))
        assert(server.contains("guard !isStopped else { return false }"))
        assert(server.contains("guard let self, !self.hasStopped else {"))
        let sse = sourceBlock(in: server, from: "private func handleSSE(connection: NWConnection) {", to: "let headers = [")
        assert(sse.contains("guard !hasStopped else {"))
        // A just-released port gets a few seconds before it counts as taken.
        assert(server.contains("self?.failIfStillWaiting(listener)"))
    }

    private static func testNativeWhisperDownloadDoesNotLockProcessing() throws {
        let controller = try source("Sources/SetupController.swift")
        // A model that isn't here yet: Apple Speech is applied, then the
        // download starts, and the model takes over when it is ready.
        let confirm = sourceBlock(in: controller, from: "func confirmTranscription()", to: "private func applyUnlessUnchanged(")
        let apply = confirm.range(of: "applyUnlessUnchanged(preset)")
        let start = confirm.range(of: "system.startDownload(localModel)")
        assert(apply != nil && start != nil && apply!.lowerBound < start!.lowerBound)
        assert(controller.contains("case .nativeWhisper: appState.installNativeWhisperModel()"))
        assert(controller.contains("case .localAIModel(let id): appState.selectLocalAITranscriptionModel(id)"))
        // Another choice keeps an earlier download from taking over.
        let live = sourceBlock(in: controller, from: "forgetPendingModel: {", to: "isInUse: { preset in")
        assert(live.contains("appState.cancelNativeWhisperAutoSelection()"))
        assert(live.contains("appState.cancelLocalAITranscriptionAutoSelection()"))
        // Also when the choice is what the app already uses.
        let unchanged = sourceBlock(in: controller, from: "private func applyUnlessUnchanged(", to: "func retryDownload()")
        let forget = unchanged.range(of: "system.forgetPendingModel()")
        let skip = unchanged.range(of: "if keepsChoiceInUse, system.isInUse(preset) { return }")
        assert(forget != nil && skip != nil && forget!.lowerBound < skip!.lowerBound)

        var situation = SetupFlow.Situation(processingLocation: .onThisMac, localModel: .nativeWhisper)
        situation.isModelReady = false
        situation.showsDownload = true
        assert(SetupFlow.canContinue(from: .transcribe, in: situation))
        assert(SetupFlow.canContinue(from: .download, in: situation))
        situation.granted = [.microphone, .speechRecognition]
        assert(SetupFlow.canContinue(from: .ready, in: situation), "Setup can finish while it downloads")
        // Stopping it goes back to the list on Apple Speech.
        let stop = sourceBlock(in: controller, from: "func stopDownload()", to: "func confirmAPIKey()")
        assert(stop.contains("localModel = .appleSpeech"))
        assert(stop.contains("show(.transcribe)"))
    }

    /// Choosing in the list changes nothing in the app, and a key is saved
    /// only after its check and the consent to its provider.
    private static func testNothingAppliesBeforeContinue() throws {
        let choices = try choicesSource()
        assert(!choices.contains("applyPreset") && !choices.contains("startDownload") && !choices.contains("appState.select"))
        let controller = try source("Sources/SetupController.swift")
        let validate = sourceBlock(in: controller, from: "private func validateAPIKey()", to: "// MARK: Permissions")
        let consent = validate.range(of: "CloudConsentRequest.applying(")
        let save = validate.range(of: "appState.apiKey = key")
        assert(consent != nil && save != nil && consent!.lowerBound < save!.lowerBound)
        assert(controller.components(separatedBy: "appState.apiKey = key").count == 2, "the key is saved in one place")
        assert(validate.contains("guard result == .valid else {"))
        assert(validate.contains("guard cloudConsentRequest == nil else { return }"))
        let confirm = sourceBlock(in: controller, from: "func confirmTranscription()", to: "private func applyUnlessUnchanged(")
        assert(confirm.contains("if preset != .apiStandard {"), "the API preset waits for its key")
        let text = try source("Sources/SetupView.swift")
        assert(text.contains(".cloudConsentSheet($controller.cloudConsentRequest, appState: appState)"))
    }

    private static func testShortcutStepConfiguresHoldAndToggle() throws {
        let steps = try source("Sources/SetupStepViews.swift")
        let shortcut = sourceBlock(in: steps, from: "struct SetupShortcutCards: View {", to: "struct SetupSummary: View {")

        assert(shortcut.contains("role: .hold"))
        assert(shortcut.contains("role: .toggle"))
        assert(shortcut.contains("ShortcutRoleSection("))
        assert(shortcut.contains("appState.setShortcut(binding, for: .hold)"))
        assert(shortcut.contains("appState.setShortcut(binding, for: .toggle)"))
        assert(shortcut.contains("Enable at least one recording shortcut to continue."))
        assert(shortcut.contains(".usesFnKey"))
        assert(!shortcut.contains("role: .copyAgain"))
        assert(!shortcut.contains("RecordingCancelShortcutSection"))
        // Return and Esc end a key being recorded, not the sheet, and
        // closing it always ends the recording.
        assert(shortcut.contains(".disabled(controller.isCapturingShortcut)"))
        assert(shortcut.contains("controller.isCapturingHoldShortcut = false\n            controller.isCapturingToggleShortcut = false"))
        let controller = try source("Sources/SetupController.swift")
        assert(controller.contains("appState.hasEnabledHoldShortcut || appState.hasEnabledToggleShortcut"))
        // The app's own shortcuts stay quiet meanwhile, and come back.
        let view = try source("Sources/SetupView.swift")
        let capture = sourceBlock(in: view, from: ".onChange(of: controller.isCapturingShortcut)", to: ".onChange(of: controller.isSyncOn")
        assert(capture.contains("appState.suspendHotkeyMonitoringForShortcutCapture()"))
        assert(capture.contains("appState.resumeHotkeyMonitoringAfterShortcutCapture()"))
        let stop = sourceBlock(in: controller, from: "func stop() {", to: "func goForward()")
        assert(stop.contains("appState.resumeHotkeyMonitoringAfterShortcutCapture()"))

        // #517: pickers list every non-custom selection, not only presets.
        let components = try String(contentsOfFile: "Sources/ShortcutComponents.swift", encoding: .utf8)
        assert(components.contains("ForEach(role.pickerBindings(selection: selection))"))
        assert(components.contains("isSelected: selection.id == binding.id"))
        let menuBar = try String(contentsOfFile: "Sources/MenuBarView.swift", encoding: .utf8)
        assert(!menuBar.contains("ForEach(ShortcutPreset.allCases)"))
        assert(menuBar.contains(".disabled(binding.conflicts(with: appState.toggleShortcut))"))
        assert(menuBar.contains(".disabled(binding.conflicts(with: appState.holdShortcut))"))

        assert(steps.contains("Hold down %@"))
        assert(steps.contains("Press %@"))
    }

    /// #392: every choice, models included, is a real button that says
    /// whether it is chosen, not a tap-only view.
    private static func testChoicesAreKeyboardAndVoiceOverSelectable() throws {
        let choices = try choicesSource()
        assert(!choices.contains("onTapGesture"), "a choice must not rely on a tap gesture")
        assert(choices.contains("return Button {\n            controller.processingLocation = location"))
        assert(choices.contains(".accessibilityValue(isSelected ? Text(\"Selected\") : Text(\"Not selected\"))"))
        assert(choices.contains(".accessibilityAddTraits(isSelected ? .isSelected : [])"))
        let components = try source("Sources/SetupComponents.swift")
        let check = sourceBlock(in: components, from: "struct SetupCheck: View {", to: "struct SetupCardBackground")
        assert(check.contains(".accessibilityHidden(true)"))
        // The pictures say nothing new.
        for file in ["Sources/SetupScenes.swift", "Sources/SetupSyncDevices.swift"] {
            let text = try source(file)
            assert(text.contains(".accessibilityHidden(true)"))
        }
    }

    /// #392: Back and Continue move VoiceOver to the new step heading.
    private static func testStepChangesMoveVoiceOverToHeading() throws {
        let view = try source("Sources/SetupView.swift")
        assert(view.contains("@AccessibilityFocusState private var isStepTitleFocused: Bool"))
        // Every step's title is the same heading.
        let header = sourceBlock(in: view, from: "private func stepHeader(", to: "\n    private var allowed")
        assert(header.contains(".accessibilityAddTraits(.isHeader)"))
        assert(header.contains(".accessibilityFocused($isStepTitleFocused)"))
        let page = sourceBlock(in: view, from: "private func page<", to: "private func stepHeader(")
        assert(page.contains("stepHeader(title: title, detail: detail)"))
        assert(view.contains(".onChange(of: step) { _ in focusStepTitleForVoiceOver() }"))
        let focus = sourceBlock(
            in: view,
            from: "private func focusStepTitleForVoiceOver()",
            to: "\n    private func announcePermissionGranted("
        )
        assert(
            focus.contains("guard NSWorkspace.shared.isVoiceOverEnabled else { return }"),
            "Focus moves only when VoiceOver is running"
        )
        // Return presses the step's button.
        assert(view.contains(".keyboardShortcut(.defaultAction)"))
    }

    /// #392: permissions granted during setup are announced without any
    /// visible change, and not twice while the permission guide is open.
    private static func testPermissionGrantsAreAnnounced() throws {
        let view = try source("Sources/SetupView.swift")
        for (value, step, message) in [
            ("controller.microphone == .granted", "microphone", "Microphone access granted"),
            ("controller.accessibilityGranted", "paste", "Accessibility access granted"),
            ("appState.hasSpeechRecognitionPermission", "microphone", "Speech Recognition access granted"),
            ("appState.hasScreenRecordingPermission", "macAudio", "Screen & System Audio Recording access granted"),
            ("controller.notificationsAllowed", "reminders", "Notifications allowed")
        ] {
            assert(
                view.contains(".onChange(of: \(value)) { granted in\n            announcePermissionGranted(granted, at: .\(step), \"\(message)\")"),
                "Missing announcement for \(value)"
            )
        }
        let announce = sourceBlock(in: view, from: "private func announcePermissionGranted(", to: "private struct SetupSyncAlerts")
        assert(announce.contains("guard granted, step == permissionStep, !appState.isPermissionGuidePresented"))
        assert(announce.contains("notification: .announcementRequested"))
        // Grants made in System Settings are noticed while a step waits.
        let controller = try source("Sources/SetupController.swift")
        let show = sourceBlock(in: controller, from: "private func show(_ next", to: "// MARK: How to transcribe")
        assert(show.contains("case .microphone, .macAudio, .paste, .reminders:\n            refreshPermissionStatuses()\n            startPermissionPolling()"))
        assert(show.contains("permissionTimer?.invalidate()"))
    }

    /// #516: Screen Recording relaunches Quill mid-setup; the choices
    /// survive in defaults until setup finishes.
    private static func testSavedProgressRoundTrips() {
        let suite = "SetupFlowTests.savedProgress"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        assert(SetupFlow.loadSavedProgress(from: defaults) == nil)

        let progress = SetupFlow.SavedProgress(
            step: .macAudio,
            processingLocation: .recordOnly,
            localModel: .localAIModel(id: "synthetic-model"),
            recordOnlyAudioSourceID: AudioRecordingSource.systemAudio.id,
            waivedPermissions: [.microphone],
            savedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        SetupFlow.saveProgress(progress, to: defaults)
        let loaded = SetupFlow.loadSavedProgress(from: defaults)
        assert(loaded == progress)
        assert(loaded?.recordOnlyAudioSource == .systemAudio)

        SetupFlow.clearSavedProgress(in: defaults)
        assert(SetupFlow.loadSavedProgress(from: defaults) == nil)

        defaults.set(Data("not json".utf8), forKey: SetupFlow.savedProgressKey)
        assert(SetupFlow.loadSavedProgress(from: defaults) == nil)

        let unknownSource = SetupFlow.SavedProgress(
            step: .transcribe,
            processingLocation: .onThisMac,
            localModel: .appleSpeech,
            recordOnlyAudioSourceID: "unknown",
            savedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        assert(unknownSource.recordOnlyAudioSource == nil)

        // Only a relaunch soon after the grant resumes.
        let savedAt = progress.savedAt
        assert(progress.isRecent(now: savedAt.addingTimeInterval(60)))
        assert(progress.isRecent(now: savedAt.addingTimeInterval(SetupFlow.SavedProgress.maxAge)))
        assert(!progress.isRecent(now: savedAt.addingTimeInterval(SetupFlow.SavedProgress.maxAge + 1)))
        assert(!progress.isRecent(now: savedAt.addingTimeInterval(-60)))
    }

    private static func testResumeStopsAtTheFirstBlockedStep() {
        var situation = SetupFlow.Situation(processingLocation: .onThisMac)
        situation.granted = [.microphone, .speechRecognition, .screenRecording]
        assert(SetupFlow.resumeStep(savedStep: .macAudio, in: situation) == .macAudio)
        assert(SetupFlow.resumeStep(savedStep: .shortcut, in: situation) == .shortcut)
        assert(SetupFlow.resumeStep(savedStep: .welcome, in: situation) == .welcome)
        // A permission taken back meanwhile.
        situation.granted = [.screenRecording]
        assert(SetupFlow.resumeStep(savedStep: .macAudio, in: situation) == .microphone)
        // Unless it had been given up on purpose.
        situation.waived = [.microphone, .speechRecognition]
        assert(SetupFlow.resumeStep(savedStep: .macAudio, in: situation) == .macAudio)
        // A choice that didn't come back.
        situation.processingLocation = nil
        assert(SetupFlow.resumeStep(savedStep: .macAudio, in: situation) == .transcribe)
        // The key was checked before the relaunch and isn't kept, so it
        // isn't asked for again.
        situation.processingLocation = .apiProvider
        situation.granted = [.microphone]
        assert(SetupFlow.resumeStep(savedStep: .macAudio, in: situation) == .macAudio)
        // A step that isn't shown any more, such as sync: the next one.
        assert(SetupFlow.resumeStep(savedStep: .sync, in: situation) == .shortcut)
        // The saved source needs the permission that isn't there.
        situation.processingLocation = .recordOnly
        situation.recordOnlySource = .systemAudio
        situation.granted = []
        assert(SetupFlow.resumeStep(savedStep: .shortcut, in: situation) == .macAudio)
    }

    /// Quill 1.9.1 saved its step as a number that means another step now,
    /// beside sync and AI tools choices (#1029).
    private static func testProgressSavedByTheOldSetupIsRead() {
        func load(_ json: String) -> SetupFlow.SavedProgress? {
            let suite = "SetupFlowTests.oldProgress"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(Data(json.utf8), forKey: SetupFlow.savedProgressKey)
            return SetupFlow.loadSavedProgress(from: defaults)
        }
        // Permissions, the step that relaunched Quill.
        let saved = load("""
        {"step":2,"processingLocation":{"onThisMac":{}},"localModel":{"nativeWhisper":{}},"wantsICloudSync":true,"wantsMCP":true,"savedAt":0}
        """)
        assert(saved?.step == .macAudio)
        assert(saved?.processingLocation == .onThisMac)
        assert(saved?.localModel == .nativeWhisper)
        assert(saved?.waivedPermissions == nil)
        // Its three-part source still comes back.
        let recordOnly = load("""
        {"step":2,"processingLocation":{"recordOnly":{}},"localModel":{"appleSpeech":{}},"recordOnlyAudioSourceID":"__system_audio__","savedAt":0}
        """)
        assert(recordOnly?.recordOnlyAudioSource == .systemAudio)
        for (number, step) in [(0, SetupFlow.Step.welcome), (1, .transcribe), (3, .macAudio), (5, .macAudio), (99, .macAudio)] {
            assert(load("{\"step\":\(number),\"localModel\":{\"appleSpeech\":{}},\"savedAt\":0}")?.step == step)
        }
        // A step another version named is no progress, not a wrong step.
        assert(load("{\"step\":\"unknown\",\"localModel\":{\"appleSpeech\":{}},\"savedAt\":0}") == nil)
        // What this version saves names its step.
        let data = try! JSONEncoder().encode(SetupFlow.SavedProgress(
            step: .paste, processingLocation: .onThisMac, localModel: .appleSpeech,
            recordOnlyAudioSourceID: nil, savedAt: Date(timeIntervalSince1970: 0)
        ))
        assert(String(decoding: data, as: UTF8.self).contains("\"step\":\"paste\""))
    }

    private static func testSetupSavesAndRestoresProgress() throws {
        let controller = try source("Sources/SetupController.swift")
        let start = sourceBlock(in: controller, from: "func start() {", to: "func stop() {")
        assert(start.contains("restoreSavedProgress()"))
        // Granting Screen Recording relaunches Quill: from its step, or
        // straight in System Settings at a later one.
        let screen = sourceBlock(in: controller, from: "func requestScreenRecording()", to: "func refreshPermissionStatuses()")
        let save = screen.range(of: "saveProgress()")
        let request = screen.range(of: "system.requestScreenRecording()")
        assert(save != nil && request != nil && save!.lowerBound < request!.lowerBound)
        assert(controller.contains("requestScreenRecording: { appState.requestScreenCapturePermission() }"))
        let show = sourceBlock(in: controller, from: "private func show(_ next", to: "// MARK: How to transcribe")
        assert(show.contains("case .welcome, .transcribe, .apiKey, .download: break\n        default: saveProgress()"))
        let finish = sourceBlock(in: controller, from: "func finish() -> Bool", to: "// MARK: Resuming")
        assert(finish.contains("SetupFlow.clearSavedProgress(in: system.progressDefaults)"))
        // A permission taken back meanwhile goes back to its step.
        assert(finish.contains("refreshPolledPermissionStatuses()\n        if let blocked = SetupFlow.blockedStep(in: situation) {"))
        assert(finish.contains("appState.selectAudioSource(recordOnlyAudioSource)"))
        let restore = sourceBlock(in: controller, from: "private func restoreSavedProgress()", to: "private func resumeDownloadIfNeeded()")
        assert(restore.contains("guard step == .welcome else { return }"))
        // Restored once, and only soon after the grant: cleared right
        // after it is read, even when it is old or unreadable.
        let clearIndex = restore.range(of: "SetupFlow.clearSavedProgress(in: system.progressDefaults)")
        let recentIndex = restore.range(of: "saved.isRecent(now: Date())")
        assert(clearIndex != nil && recentIndex != nil && clearIndex!.lowerBound < recentIndex!.lowerBound)
        assert(restore.contains("SetupFlow.resumeStep(savedStep: saved.step, in: situation)"))
        // The relaunch ends a running download; the chosen model goes on.
        assert(restore.contains("resumeDownloadIfNeeded()"))
        let delegate = try String(contentsOfFile: "Sources/AppDelegate.swift", encoding: .utf8)
        let setupClose = sourceBlock(in: delegate, from: "private func handleSetupWindowDidClose(", to: "@objc private func handleShowSettings()")
        assert(setupClose.contains("SetupFlow.clearSavedProgress(in: .standard)"))

        // Only choices are kept; the API key stays in Settings.
        let flow = try String(contentsOfFile: "Sources/SetupFlow.swift", encoding: .utf8)
        let saved = sourceBlock(in: flow, from: "struct SavedProgress", to: "static let savedProgressKey")
        assert(!saved.contains("apiKey"))
        assert(!saved.contains("APIKey"))
    }

    /// #1029: setup turns sync on the way Settings › Sync does, says what
    /// is stored first, and leaves AI tools to Settings. #530: existing
    /// users get the two switches once.
    private static func testConnectionsStartOffAndExistingUsersSeeThemOnce() throws {
        let steps = try source("Sources/SetupStepViews.swift")
        let places = sourceBlock(in: steps, from: "struct SetupSyncPlaces: View {", to: "struct SetupShortcutCards")
        assert(places.contains("SyncTurnOnDisclosure(model: model, place: place") && places.contains(".opacity(place == model.chosenPlace ? 1 : 0)"), "turning on is the consent to what it says")
        assert(places.contains("SyncTurnOnBlockedNotice(model: model)"))
        assert(places.contains("place(.iCloud") && places.contains("place(.googleDrive"))
        let settings = try source("Sources/SyncSettingsView.swift")
        assert(settings.contains("SyncTurnOnDisclosure(model: turningOn, place: turningOn.chosenPlace)"))
        assert(settings.contains("turningOn.turnOn()"))
        let controller = try source("Sources/SetupController.swift")
        assert(controller.contains("$0.unavailableReason == nil ? SyncTurnOnModel(controller: $0) : nil"))
        // Setup turns sync on only from its button, and nothing else does.
        let turnOn = sourceBlock(in: controller, from: "func turnOnSync()", to: "// MARK: Finishing")
        assert(turnOn.contains("sync.turnOn()"))
        assert(controller.components(separatedBy: "sync.turnOn()").count == 2)
        // Leaving the step, or the window, stops waiting for Google.
        assert(controller.contains("if step == .sync, next != .sync { sync?.cancelChoosing() }"))
        for file in ["Sources/SetupView.swift", "Sources/SetupStepViews.swift", "Sources/SetupController.swift"] {
            let text = try source(file)
            assert(!text.contains("isMCPServerEnabled"), "AI tools keep what Settings has")
        }

        // Neither switch applies while choosing; both apply together.
        let choices = try String(contentsOfFile: "Sources/ConnectionsChoicesView.swift", encoding: .utf8)
        assert(choices.contains("isOn: $selection.wantsMCP"))
        assert(!choices.contains("$appState.isMCPServerEnabled"))
        assert(choices.contains("controller.unavailableReason == nil"))

        let delegate = try String(contentsOfFile: "Sources/AppDelegate.swift", encoding: .utf8)
        let launch = sourceBlock(in: delegate, from: "func applicationDidFinishLaunching(", to: "func applicationShouldTerminate(")
        assert(launch.contains("startPostSetupServices()\n            showNewSettingsIfNeeded()"))
        // Someone who just finished setup doesn't get the window too.
        let complete = sourceBlock(in: delegate, from: "func completeSetup()", to: "private func showNewSettingsIfNeeded()")
        assert(complete.contains("UserDefaults.standard.set(true, forKey: ConnectionsChoices.seenStorageKey)"))
        assert(!complete.contains("applyConnectionsChoices"))
        let newSettings = sourceBlock(in: delegate, from: "private func showNewSettingsIfNeeded()", to: "private func applyConnectionsChoices(")
        assert(newSettings.contains("guard !UserDefaults.standard.bool(forKey: ConnectionsChoices.seenStorageKey)"))
        // Closing the window applies the choices, as Done does.
        assert(newSettings.contains("#selector(handleNewSettingsWindowWillClose)"))
        let close = sourceBlock(in: delegate, from: "private func handleNewSettingsWindowWillClose(", to: "private func applyConnectionsChoices(")
        assert(close.contains("applyConnectionsChoices(selection)"))
        let apply = sourceBlock(in: delegate, from: "private func applyConnectionsChoices(", to: "private func showICloudSyncTurnOnFailure(")
        assert(apply.contains("UserDefaults.standard.set(true, forKey: ConnectionsChoices.seenStorageKey)"))
        // Only a change is applied, so Settings changes made meanwhile stay.
        assert(delegate.contains("if selection.wantsMCP != selection.mcpWasOn {"))
        assert(apply.contains("applyMCPChoice(selection)"))
        // Right after launch the note store may still be loading.
        assert(apply.contains("while failure == .notReady, attempts < 10"))
        // A setup re-run closes New settings without applying it.
        let rerun = sourceBlock(in: delegate, from: "@objc func handleShowSetup()", to: "// Single wizard at a time")
        assert(rerun.contains("newSettingsModel = nil\n        newSettingsWindow?.close()"))
        let terminate = sourceBlock(in: delegate, from: "func applicationWillTerminate(", to: "appState.finalizePendingSummaryDeletion()")
        assert(terminate.contains("newSettingsModel?.selection"))
        assert(terminate.contains("UserDefaults.standard.set(selection.wantsMCP, forKey: AppState.mcpServerEnabledStorageKey)"))
        assert(apply.contains("if let failure, !controller.isEnabled {"))
        assert(!terminate.contains("seenStorageKey"))
        // A failed turn-on is said, since the choice isn't offered again.
        assert(apply.contains("self?.showICloudSyncTurnOnFailure(failure)"))
    }

    /// Every string the steps show is in the catalog, in Korean too: many
    /// pass through the step's own views, where the extraction of the
    /// localization tests doesn't see them.
    private static func testEveryStepStringIsTranslated() throws {
        let catalog = try JSONSerialization.jsonObject(
            with: Data(contentsOf: URL(fileURLWithPath: "Resources/Localization/Localizable.xcstrings"))
        ) as! [String: Any]
        let strings = catalog["strings"] as! [String: Any]
        // Titles, details, notes, and buttons: quoted text that starts with a
        // capital and has a space, or is one of the buttons.
        let pattern = try NSRegularExpression(pattern: #""((?:[^"\\]|\\n|\\\([^"]*\)\))+)""#)
        var checked = 0
        for file in ["Sources/SetupView.swift", "Sources/SetupStepViews.swift", "Sources/SetupScenes.swift",
                     "Sources/SetupSyncDevices.swift", "Sources/SetupComponents.swift", "Sources/SyncTurnOn.swift"] {
            for line in try source(file).components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for match in pattern.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    var key = String(line[Range(match.range(at: 1), in: line)!])
                    guard let first = key.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first),
                          key.contains(" ") || ["Allow", "Allowed", "Later", "Stop", "Continue", "Back"].contains(key) else { continue }
                    // Counted plurals are the localization tests' business.
                    guard !key.contains("\\(noteCount)") && !key.contains("\\(size)") else { continue }
                    key = key.replacingOccurrences(of: "\\n", with: "\n")
                        .replacingOccurrences(of: #"\\\(.*\)\)"#, with: "%@", options: .regularExpression)
                    let entry = strings[key] as? [String: Any]
                    let korean = ((entry?["localizations"] as? [String: Any])?["ko"] as? [String: Any])?["stringUnit"] as? [String: Any]
                    assert(korean?["state"] as? String == "translated", "\(file): no Korean for \(key)")
                    checked += 1
                }
            }
        }
        assert(checked > 80, "only \(checked) strings were found")
    }

    private static func source(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    private static func choicesSource() throws -> String {
        sourceBlock(
            in: try source("Sources/SetupStepViews.swift"),
            from: "struct SetupTranscriptionChoices: View {", to: "struct SetupAPIKeyField: View {"
        )
    }

    private static func sourceBlock(
        in source: String,
        from startMarker: String,
        to endMarker: String
    ) -> String {
        guard let start = source.range(of: startMarker),
              let end = source.range(of: endMarker, range: start.upperBound..<source.endIndex) else {
            preconditionFailure("Expected source block from \(startMarker) to \(endMarker)")
        }
        return String(source[start.lowerBound..<end.lowerBound])
    }
}
