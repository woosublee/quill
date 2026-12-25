import AppKit
import Combine
import Foundation
import QuillNoteSyncCore
import QuillProviderCore
import UserNotifications

/// What setup's buttons really do (#1029), driven through `SetupController`
/// on an invented system: no permission, provider, download, or real setting
/// is reached.
#if !QUILL_GROUPED_TEST_RUNNER
@main
#endif
@MainActor
struct SetupControllerTests {
    static func main() async throws {
        try await withFake(testPasteTurnsOnOnlyAfterItsYes)
        try await withFake(testPasteYesSurvivesARelaunch)
        try await withFake(testLaterTakesThePasteYesBack)
        try await withFake(testPasteAlreadyAllowedIsTurnedOnByItsButton)
        try await withFake(testEveryViewHearsAppStateChanges)
        try await withFake(testRerunSurvivesAQuitAndChangesNothing)
        try await withFake(testRerunKeepsALegacyModel)
        try await withFake(testRerunKeepsTheAutomaticSwitch)
        try await withFake(testAModelTakingOverIsNoChange)
        try await withFake(testAnExplicitChoiceBeatsTheTakeover)
        try await withFake(testRerunWithAnotherChoiceAppliesIt)
        try await withFake(testFirstRunAppliesAppleSpeech)
        try await withFake(testKeyCheckAfterClosingSavesNothing)
        try await withFake(testRemindersAfterClosingStayOff)
        try await withFake(testNothingIsWrittenAfterClosing)
        try await withFake(testClosingStopsWhateverObserverRunsFirst)
        try await withFake(testCalendarIsNotAskedForAgainAfterClosing)
        try await withFake(testAStoppedDownloadStaysStopped)
        try await withFake(testADownloadStoppedInSettingsStaysStopped)
        try await withFake(testARunningDownloadGoesOnAfterARelaunch)
        try await withFake(testGoogleCalendarCountsAsConnected)
        print("SetupControllerTests passed")
    }

    // MARK: 1. Pasting

    private static func testPasteTurnsOnOnlyAfterItsYes(_ fake: Fake) async throws {
        let setup = fake.open()
        advance(setup, to: .paste)
        // Granted some other way: pasting stays off.
        fake.hasAccessibility = true
        setup.refreshPermissionStatuses()
        expect(setup.accessibilityGranted && !fake.isPasteOn, "a grant alone doesn't turn pasting on")
        fake.hasAccessibility = false
        setup.refreshPermissionStatuses()

        setup.requestPaste()
        expect(fake.accessibilityRequests == 1 && !fake.isPasteOn, "it waits for the grant")
        fake.hasAccessibility = true
        setup.refreshPermissionStatuses()
        expect(fake.isPasteOn && setup.isPasteReady, "the button was the yes")
        // Turned off again in Settings, it isn't forced back on.
        fake.isPasteOn = false
        setup.refreshPermissionStatuses()
        expect(!fake.isPasteOn, "one yes turns it on once")
    }

    private static func testPasteYesSurvivesARelaunch(_ fake: Fake) async throws {
        let setup = fake.open()
        advance(setup, to: .paste)
        setup.requestPaste()
        fake.hasAccessibility = true
        let relaunched = fake.relaunch()
        expect(relaunched.step == .paste, "resumes on the paste step")
        expect(fake.isPasteOn, "the yes was kept")
    }

    private static func testLaterTakesThePasteYesBack(_ fake: Fake) async throws {
        let setup = fake.open()
        advance(setup, to: .paste)
        setup.requestPaste()
        setup.skip()
        expect(setup.step == .calendar, "Later goes on")
        fake.hasAccessibility = true
        setup.refreshPermissionStatuses()
        expect(!fake.isPasteOn, "Later leaves pasting alone")
        _ = fake.relaunch()
        expect(!fake.isPasteOn, "after a relaunch too")
    }

    private static func testPasteAlreadyAllowedIsTurnedOnByItsButton(_ fake: Fake) async throws {
        fake.hasAccessibility = true
        let setup = fake.open()
        advance(setup, to: .paste)
        expect(setup.accessibilityGranted && !setup.isPasteReady, "allowed, but off: the button offers it")
        setup.requestPaste()
        expect(fake.isPasteOn && fake.accessibilityRequests == 0 && setup.step == .calendar, "on, with nothing asked")
    }

    // MARK: 2. Drawing

    private static func testEveryViewHearsAppStateChanges(_ fake: Fake) async throws {
        let setup = fake.open()
        var changes = 0
        let watching = setup.objectWillChange.sink { changes += 1 }
        fake.appState.hasScreenRecordingPermission.toggle()
        expect(changes > 0, "what AppState publishes redraws the views that only watch the controller")
        watching.cancel()
    }

    // MARK: 3. Running setup again

    private static func testRerunSurvivesAQuitAndChangesNothing(_ fake: Fake) async throws {
        for preset in [SetupFlow.ProcessingPreset.localNativeWhisper, .localAIModel(id: "qwen3-asr-0.6b"), .apiStandard, .recordOnly] {
            fake.reset()
            fake.presetInUse = preset
            fake.audioSource = .microphoneAndSystemAudio
            _ = fake.open(isRerun: true)
            // Quit on the first screen: the next launch doesn't say it's a re-run.
            let setup = fake.relaunch()
            expect(SetupFlow.choice(for: preset) == .init(location: setup.processingLocation, localModel: setup.localModel),
                   "\(preset) is still chosen")
            fake.hasScreenRecording = true
            setup.goForward()
            setup.confirmTranscription()
            if preset == .apiStandard {
                expect(setup.step == .apiKey, "the key step shows")
                setup.confirmAPIKey()
                expect(fake.keyChecks == 0, "a key that stays isn't checked again")
            }
            expect(setup.step == .microphone, "\(preset) goes on, not \(setup.step)")
            finish(setup)
            expect(fake.applied.isEmpty && fake.forgotPending == 0 && fake.started.isEmpty && fake.selectedSources.isEmpty,
                   "continuing with \(preset) changed something")
            expect(!fake.defaults.bool(forKey: SetupFlow.rerunKey), "a finished re-run is over")
        }
    }

    private static func testRerunKeepsALegacyModel(_ fake: Fake) async throws {
        let legacy = SetupFlow.ProcessingPreset.legacyMlxWhisper(modelID: "mlx-community/whisper-large-v3-turbo")
        fake.presetInUse = legacy
        let setup = fake.open(isRerun: true)
        expect(setup.localModel != .appleSpeech && setup.legacyModel == setup.localModel, "it has its own row, chosen")
        setup.goForward()
        setup.confirmTranscription()
        expect(setup.step == .microphone && setup.situation.requiredPermissions == [.microphone], "no Speech Recognition")
        finish(setup)
        expect(fake.applied.isEmpty && fake.presetInUse == legacy, "nothing replaced it")
    }

    private static func testRerunKeepsTheAutomaticSwitch(_ fake: Fake) async throws {
        fake.presetInUse = .localAppleSpeech
        fake.pending = .nativeWhisper
        fake.downloads["whisper"] = .downloading
        let setup = fake.open(isRerun: true)
        setup.goForward()
        setup.confirmTranscription()
        expect(fake.pending == .nativeWhisper && fake.applied.isEmpty, "the download still takes over")
        // Also when granting Screen Recording ends it.
        fake.pending = nil
        fake.downloads["whisper"] = .notDownloaded
        fake.isTerminating = true
        _ = fake.relaunch()
        await settle()
        expect(fake.started == [.nativeWhisper], "it goes on after the relaunch")

        // Choosing Apple Speech over a model chosen here does cancel it.
        fake.reset()
        fake.presetInUse = .localAppleSpeech
        let other = fake.open(isRerun: true)
        other.goForward()
        other.localModel = .nativeWhisper
        other.confirmTranscription()
        expect(other.step == .download && fake.pending == .nativeWhisper && fake.applied.isEmpty,
               "Apple Speech was already in use, so cleanup stays as it is")
        other.goBack()
        other.localModel = .appleSpeech
        other.confirmTranscription()
        expect(fake.pending == nil, "the later choice wins")
    }

    /// The download finishes while setup is open: the app switches by itself.
    private static func testAModelTakingOverIsNoChange(_ fake: Fake) async throws {
        for isHeard in [true, false] {
            fake.reset()
            fake.pending = .nativeWhisper
            fake.downloads["whisper"] = .downloading
            let setup = fake.open(isRerun: true)
            expect(setup.modelTakingOver == .nativeWhisper && setup.localModel == .appleSpeech, "the summary can say it")
            setup.goForward()
            fake.pending = nil
            fake.downloads["whisper"] = .ready
            fake.presetInUse = .localNativeWhisper
            if isHeard {
                fake.appState.hasScreenRecordingPermission.toggle()
                await settle()
                expect(setup.localModel == .nativeWhisper, "the list shows the model now in use")
            }
            // Also when Continue comes before setup heard of it.
            setup.confirmTranscription()
            expect(setup.step == .microphone && setup.situation.requiredPermissions == [.microphone], "Whisper needs no Speech Recognition")
            finish(setup)
            expect(fake.applied.isEmpty && fake.forgotPending == 0 && fake.presetInUse == .localNativeWhisper,
                   "Apple Speech doesn't come back, and cleanup stays")
        }

        // After the microphone step, and across a relaunch that follows.
        fake.reset()
        fake.pending = .nativeWhisper
        let setup = fake.open(isRerun: true)
        advance(setup, to: .paste)
        fake.pending = nil
        fake.presetInUse = .localNativeWhisper
        fake.appState.hasScreenRecordingPermission.toggle()
        await settle()
        let relaunched = fake.relaunch()
        expect(relaunched.step == .paste && relaunched.localModel == .nativeWhisper, "progress names the model in use")
        while relaunched.step != .transcribe { relaunched.goBack() }
        relaunched.confirmTranscription()
        expect(fake.applied.isEmpty, "going back and on changes nothing either")
    }

    private static func testAnExplicitChoiceBeatsTheTakeover(_ fake: Fake) async throws {
        fake.pending = .nativeWhisper
        let setup = fake.open(isRerun: true)
        setup.goForward()
        setup.processingLocation = .apiProvider
        fake.pending = nil
        fake.presetInUse = .localNativeWhisper
        fake.appState.hasScreenRecordingPermission.toggle()
        await settle()
        expect(setup.processingLocation == .apiProvider, "the row picked meanwhile stays")
        setup.processingLocation = .onThisMac
        setup.localModel = .appleSpeech
        setup.confirmTranscription()
        expect(fake.applied == [.localAppleSpeech], "Apple Speech picked after that is a choice")
    }

    private static func testRerunWithAnotherChoiceAppliesIt(_ fake: Fake) async throws {
        fake.presetInUse = .apiStandard
        let setup = fake.open(isRerun: true)
        setup.goForward()
        setup.processingLocation = .onThisMac
        setup.localModel = .appleSpeech
        setup.confirmTranscription()
        expect(fake.applied == [.localAppleSpeech], "a new choice is applied")
    }

    private static func testFirstRunAppliesAppleSpeech(_ fake: Fake) async throws {
        let setup = fake.open()
        setup.goForward()
        setup.confirmTranscription()
        expect(fake.applied == [.localAppleSpeech], "a first run applies even what looks in use")
        expect(!fake.defaults.bool(forKey: SetupFlow.rerunKey), "and isn't a re-run")
    }

    // MARK: 4. After the window closes

    private static func testKeyCheckAfterClosingSavesNothing(_ fake: Fake) async throws {
        fake.holdsKeyCheck = true
        fake.presetInUse = .localAppleSpeech
        let setup = fake.open()
        let before = fake.appState.apiKey
        setup.goForward()
        setup.processingLocation = .apiProvider
        setup.confirmTranscription()
        setup.apiKeyInput = "synthetic-key-for-tests"
        setup.confirmAPIKey()
        await settle()
        expect(fake.keyChecks == 1 && setup.isValidatingKey, "the check is running")
        setup.stop()
        fake.holdsKeyCheck = false
        await settle()
        expect(fake.appState.apiKey == before && fake.applied.isEmpty, "a late answer saves no key")
        expect(setup.cloudConsentRequest == nil, "and asks for no consent")
    }

    private static func testRemindersAfterClosingStayOff(_ fake: Fake) async throws {
        fake.calendarInUse = true
        fake.holdsNotifications = true
        let setup = fake.open()
        advance(setup, to: .reminders)
        setup.turnOnReminders()
        await settle()
        setup.stop()
        fake.holdsNotifications = false
        await settle()
        expect(!fake.remindersOn && setup.step == .reminders, "a late answer turns nothing on")

        // With the window open it does.
        fake.reset()
        fake.calendarInUse = true
        let open = fake.open()
        advance(open, to: .reminders)
        open.turnOnReminders()
        await settle()
        expect(fake.remindersOn && open.step != .reminders, "a granted request turns them on and goes on")
    }

    private static func testNothingIsWrittenAfterClosing(_ fake: Fake) async throws {
        let setup = fake.open()
        advance(setup, to: .paste)
        setup.requestPaste()
        setup.stop()
        SetupFlow.clearSavedProgress(in: fake.defaults)
        fake.hasAccessibility = true
        setup.refreshPermissionStatuses()
        setup.requestPaste()
        setup.requestScreenRecording()
        setup.skip()
        setup.goBack()
        setup.start()
        fake.pending = .nativeWhisper
        fake.appState.hasScreenRecordingPermission.toggle()
        await settle()
        expect(!fake.isPasteOn && setup.step == .paste && !setup.isActive, "a closed setup does nothing")
        expect(SetupFlow.loadSavedProgress(from: fake.defaults) == nil, "and writes no progress")
        expect(!setup.finish(), "and can't finish")
    }

    /// The re-run's own close handler clears things first; the controller
    /// still stops, before a late key check could save.
    private static func testClosingStopsWhateverObserverRunsFirst(_ fake: Fake) async throws {
        for controllerListensFirst in [true, false] {
            fake.reset()
            let window = NSObject()
            fake.holdsKeyCheck = true
            let setup = fake.open()
            if controllerListensFirst { setup.stop(whenClosing: window) }
            var wasHandled = false
            let other = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: nil
            ) { _ in wasHandled = true }
            if !controllerListensFirst { setup.stop(whenClosing: window) }
            defer { NotificationCenter.default.removeObserver(other) }
            let before = fake.appState.apiKey
            setup.goForward()
            setup.processingLocation = .apiProvider
            setup.confirmTranscription()
            setup.apiKeyInput = "synthetic-key-for-tests"
            setup.confirmAPIKey()
            await settle()
            NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: NSObject())
            expect(setup.isActive, "another window's closing is nothing to it")
            NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
            expect(wasHandled && !setup.isActive, "stopped by the time closing returns")
            fake.holdsKeyCheck = false
            await settle()
            expect(fake.appState.apiKey == before && fake.applied.isEmpty, "a late answer saves nothing")
        }
    }

    private static func testCalendarIsNotAskedForAgainAfterClosing(_ fake: Fake) async throws {
        fake.calendar = .needsAccess
        let setup = fake.open()
        advance(setup, to: .calendar)
        setup.connectCalendar()
        expect(fake.calendarAskIsWanted?() == true, "wanted while the window is open")
        setup.goForward()
        expect(fake.calendarAskIsWanted?() == false, "no prompt comes up once the step was left")
        setup.goBack()
        expect(setup.step == .calendar && fake.calendarAskIsWanted?() == true, "wanted again back on the step")
        fake.calendar = .notConnected
        setup.connectCalendar()
        expect(fake.calendarConnections == 1 && fake.calendarConnectIsWanted?() == true, "the first request asks the same")
        setup.stop()
        expect(fake.calendarAskIsWanted?() == false, "no prompt comes up after it closed")
        expect(fake.calendarConnectIsWanted?() == false, "nor is a late answer connected")
        setup.connectCalendar()
        expect(fake.calendarConnections == 1, "and nothing new starts")
    }

    // MARK: 5. Downloads

    private static func testAStoppedDownloadStaysStopped(_ fake: Fake) async throws {
        let setup = fake.open()
        setup.goForward()
        setup.localModel = .nativeWhisper
        setup.confirmTranscription()
        expect(setup.step == .download && fake.started == [.nativeWhisper], "the download started")
        // Further on and back, so progress naming the model was saved.
        setup.goForward()
        setup.goBack()
        setup.stopDownload()
        expect(setup.step == .transcribe && setup.localModel == .appleSpeech, "back to the list, on Apple Speech")
        fake.started = []
        let reopened = fake.relaunch()
        await settle()
        expect(fake.started.isEmpty, "it doesn't start again by itself")
        expect(reopened.localModel == .appleSpeech, "and isn't the choice again")
    }

    private static func testADownloadStoppedInSettingsStaysStopped(_ fake: Fake) async throws {
        let setup = fake.open()
        setup.goForward()
        setup.localModel = .nativeWhisper
        setup.confirmTranscription()
        setup.goForward()
        fake.pending = nil
        fake.downloads["whisper"] = .notDownloaded
        fake.appState.hasScreenRecordingPermission.toggle()
        await settle()
        expect(setup.localModel == .appleSpeech && setup.step == .microphone, "setup follows it")
        fake.started = []
        _ = fake.relaunch()
        await settle()
        expect(fake.started.isEmpty, "it doesn't start again by itself")
    }

    private static func testARunningDownloadGoesOnAfterARelaunch(_ fake: Fake) async throws {
        let setup = fake.open()
        setup.goForward()
        setup.localModel = .nativeWhisper
        setup.confirmTranscription()
        setup.goForward()
        // Quitting cancels it, which isn't the person stopping it.
        fake.isTerminating = true
        fake.pending = nil
        fake.downloads["whisper"] = .notDownloaded
        fake.appState.hasScreenRecordingPermission.toggle()
        await settle()
        fake.started = []
        _ = fake.relaunch()
        await settle()
        expect(fake.started == [.nativeWhisper], "the download goes on")

        // One that had just finished takes over, with nothing else changed.
        fake.isTerminating = true
        fake.pending = nil
        fake.downloads["whisper"] = .ready
        fake.applied = []
        _ = fake.relaunch()
        await settle()
        expect(fake.switched == [.nativeWhisper] && fake.applied.isEmpty, "the finished model takes over")
    }

    // MARK: 7. Calendars

    private static func testGoogleCalendarCountsAsConnected(_ fake: Fake) async throws {
        fake.calendarInUse = true
        let setup = fake.open()
        expect(fake.system().calendar() == .notConnected, "only Google's is connected")
        advance(setup, to: .calendar)
        expect(setup.isCalendarConnected, "so the step says connected")
        setup.connectCalendar()
        expect(setup.step == .reminders && fake.calendarConnections == 0, "and reminders are offered")
    }

    // MARK: Helpers

    private static func advance(_ setup: SetupController, to step: SetupFlow.Step) {
        var turns = 0
        while setup.step != step, turns < 20 {
            turns += 1
            if setup.step == .transcribe { setup.confirmTranscription() } else { setup.goForward() }
        }
        expect(setup.step == step, "didn't reach \(step)")
    }

    private static func finish(_ setup: SetupController) {
        advance(setup, to: .ready)
        expect(setup.finish(), "setup finishes")
        setup.stop()
    }

    /// Lets work that was queued on the main actor run.
    private static func settle() async {
        for _ in 0..<20 { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private static func expect(_ condition: Bool, _ message: String, line: UInt = #line) {
        precondition(condition, "SetupControllerTests:\(line): \(message)")
    }

    private static func withFake(_ test: (Fake) async throws -> Void) async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            let fake = Fake(appState: AppState(dependencies: environment.dependencies))
            defer { fake.reset() }
            try await test(fake)
        }
    }

    /// A Mac that has granted the microphone and Speech Recognition.
    @MainActor
    final class Fake {
        private static let suiteName = "SetupControllerTests"
        let appState: AppState
        let defaults = UserDefaults(suiteName: Fake.suiteName)!
        private var controller: SetupController?
        var hasAccessibility = false, hasScreenRecording = false, isPasteOn = false
        var accessibilityRequests = 0
        var calendar = AppleCalendarRowState.notConnected
        var calendarAskIsWanted: (() -> Bool)?, calendarConnectIsWanted: (() -> Bool)?
        var calendarInUse = false, calendarConnections = 0, remindersOn = false
        var holdsNotifications = false, holdsKeyCheck = false, keyChecks = 0
        var presetInUse = SetupFlow.ProcessingPreset.localAppleSpeech
        var applied: [SetupFlow.ProcessingPreset] = []
        var forgotPending = 0
        var pending: SetupFlow.LocalModel?
        var started: [SetupFlow.LocalModel] = [], switched: [SetupFlow.LocalModel] = []
        var downloads: [String: SetupModelDownload.State] = [:]
        var isTerminating = false
        var audioSource = AudioRecordingSource.microphone
        var selectedSources: [AudioRecordingSource] = []

        init(appState: AppState) {
            self.appState = appState
            reset()
        }

        func reset() {
            controller?.stop()
            controller = nil
            defaults.removePersistentDomain(forName: Self.suiteName)
            hasAccessibility = false; hasScreenRecording = false; isPasteOn = false
            accessibilityRequests = 0; calendarInUse = false; calendarConnections = 0; remindersOn = false
            holdsNotifications = false; holdsKeyCheck = false; keyChecks = 0
            calendar = .notConnected; calendarAskIsWanted = nil; calendarConnectIsWanted = nil
            presetInUse = .localAppleSpeech
            applied = []; forgotPending = 0; pending = nil; started = []; switched = []; downloads = [:]
            isTerminating = false; audioSource = .microphone; selectedSources = []
        }

        func open(isRerun: Bool = false) -> SetupController {
            let setup = SetupController(appState: appState, isRerun: isRerun, system: system())
            controller = setup
            setup.start()
            return setup
        }

        /// Quill quits without closing the window, and opens again.
        func relaunch() -> SetupController {
            // The old process is gone; stopping writes nothing.
            controller?.stop()
            isTerminating = false
            return open()
        }

        private func key(_ model: SetupFlow.LocalModel) -> String {
            model == .nativeWhisper ? "whisper" : "\(model)"
        }

        func system() -> SetupSystem {
            SetupSystem(
                microphone: { .granted },
                speechRecognition: { .granted },
                hasScreenRecording: { self.hasScreenRecording },
                hasAccessibility: { self.hasAccessibility },
                refresh: {},
                requestMicrophone: { $0() },
                requestSpeechRecognition: {},
                requestScreenRecording: {},
                requestAccessibility: { self.accessibilityRequests += 1 },
                notificationStatus: { .authorized },
                requestNotifications: {
                    while self.holdsNotifications { try? await Task.sleep(for: .milliseconds(5)) }
                    return true
                },
                openNotificationSettings: {},
                isPasteOn: { self.isPasteOn },
                turnOnPaste: { self.isPasteOn = true },
                calendar: { self.calendar },
                isCalendarInUse: { self.calendarInUse },
                refreshCalendar: {},
                connectCalendar: {
                    self.calendarConnections += 1
                    self.calendarConnectIsWanted = $0
                },
                askForCalendarAgain: { self.calendarAskIsWanted = $0 },
                chooseCalendars: {},
                areRemindersOn: { self.remindersOn },
                turnOnReminders: { self.remindersOn = true },
                download: { model in
                    SetupModelDownload(state: model == .appleSpeech ? .ready : self.downloads[self.key(model)] ?? .notDownloaded)
                },
                startDownload: { model in
                    self.started.append(model)
                    self.pending = model
                    self.downloads[self.key(model)] = .downloading
                },
                stopDownload: { model in
                    self.pending = nil
                    self.downloads[self.key(model)] = .notDownloaded
                },
                checkAPIKey: { _, _ in
                    self.keyChecks += 1
                    while self.holdsKeyCheck { try? await Task.sleep(for: .milliseconds(5)) }
                    return .valid
                },
                applyPreset: {
                    self.applied.append($0)
                    self.presetInUse = $0
                },
                forgetPendingModel: {
                    self.forgotPending += 1
                    self.pending = nil
                },
                pendingModel: { self.pending },
                switchToModel: {
                    self.switched.append($0)
                    self.presetInUse = SetupFlow.processingPreset(location: .onThisMac, localModel: $0)!
                },
                isTerminating: { self.isTerminating },
                presetInUse: { self.presetInUse },
                audioSourceInUse: { self.audioSource },
                selectAudioSource: { self.selectedSources.append($0) },
                sync: nil,
                signedInDriveEmail: { nil },
                progressDefaults: defaults
            )
        }
    }
}
