import Combine
import Darwin
import Foundation
import QuillAudioFormatCore
import QuillAITextCore
import QuillUserIssueCore
import QuillSummaryFormatCore
import QuillProviderCore
import QuillNoteSyncCore

private final class ControlledRetryCloudUpload: @unchecked Sendable {
    private let condition = NSCondition()
    private let transcript: String
    private var didEnterUpload = false
    private var didFinishUpload = false
    private var isReleased = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    init(transcript: String) {
        self.transcript = transcript
    }

    func dependencies() -> CloudTranscriptionDependencies {
        CloudTranscriptionDependencies(
            encodedUploadCeilingBytes: 20_000_000,
            upload: { [self] request, _ in
                defer { markUploadFinished() }
                await waitForRelease()
                try Task.checkCancellation()
                let data = try JSONSerialization.data(withJSONObject: [
                    "text": transcript,
                    "language": "en",
                    "segments": []
                ])
                return (
                    data,
                    HTTPURLResponse(
                        url: request.url!,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: nil
                    )!
                )
            },
            checkpointStore: InMemoryCloudTranscriptionCheckpointStore(),
            progress: { _ in },
            temporaryRoot: FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "quill-controlled-retry-\(UUID().uuidString)",
                    isDirectory: true
                ),
            sleep: { _ in }
        )
    }

    var hasEnteredUpload: Bool {
        condition.lock()
        defer { condition.unlock() }
        return didEnterUpload
    }

    var hasFinishedUpload: Bool {
        condition.lock()
        defer { condition.unlock() }
        return didFinishUpload
    }

    func release() {
        condition.lock()
        isReleased = true
        let continuations = continuations
        self.continuations.removeAll()
        condition.unlock()
        for continuation in continuations {
            continuation.resume()
        }
    }

    private func markUploadFinished() {
        condition.lock()
        didFinishUpload = true
        condition.broadcast()
        condition.unlock()
    }

    private func waitForRelease() async {
        await withCheckedContinuation { continuation in
            condition.lock()
            didEnterUpload = true
            if isReleased {
                condition.unlock()
                continuation.resume()
                return
            }
            continuations.append(continuation)
            condition.unlock()
        }
    }
}

#if !QUILL_GROUPED_TEST_RUNNER
@main
#endif
struct AppStateTranscriptionConfigurationTests {
    static func main() async throws {
        try testDefaultAppStateUsesExplicitCredentialLayout()
        try testClearingAnAgreedKeyWithdrawsItsProvider()
        try await testWithdrawalWaitsForAPendingAudioImport()
        try testClearingAKeySavedBeforeConsentOnlyDeletesIt()
        testWithdrawalPromptPlacesItsMessageAndKeepsTheURL()
        testConsentDialogTitleNamesTheShownProvider()
        try testMakeTranscriptionServiceUsesLocalConfiguration()
        try testMakeTranscriptionServiceMapsEmptyLocalWhisperPathToNil()
        try testMakeTranscriptionServiceDefaultsLegacyMlxWhisperOff()
        try testMakeTranscriptionServicePassesLegacyMlxWhisperToggle()
        try testMakeTranscriptionServiceUsesOriginatingNativeWhisperExecution()
        try testExecutionSnapshotKeepsCloudServiceConfigurationImmutable()
        try testExecutionSnapshotKeepsLocalServiceConfigurationImmutable()
        await testCloudModelListFollowsTheTranscriptionAddress()
        await testLocalAIChoiceRoundTripsThroughSettings()
        await testLocalAIListsOnlyTranscriptionCapableModels()
        await testUninstalledLocalAIChoiceIsUnavailableNotSwitched()
        await testUnknownStoredLocalAIModelResolvesUnavailable()
        await testLocalModeKeepsSelectedLocalAIModel()
        await testEightGigabyteMacListsOnlyLightTranscriptionModel()
        await testReloadHintOnlyWhenLocalModelsDiffer()
        await testSelectingUninstalledLocalAIWaitsForInstall()
        await testSettingsPickWaitsForDownloadLikeTheAIPickers()
        await testStartupKeepsLocalAIChoiceBeforeStatusRefresh()
        await testFinishedDownloadDoesNotTurnTranscriptionOn()
        try await testLocalAIRetryRecordsLocalAIModelID()
        testTranscriptionResponseFormatUsesVerboseJSONForKnownWhisperModels()
        testTranscriptionResponseFormatUsesJSONForOtherModels()
        testTranscriptionHTTP400UsesConfigurationIssue()
        testPostProcessingWarningDismissalUsesTheSyncedStatus()
        testQwen38ModelConfiguration()
        testTranscriptionProviderPairFallsBackToTheMainAPI()
        testQwen36ContextReasoningIsStripped()
        testGroqQwen36SelectionsMoveToQwen38()
        testOtherProvidersKeepQwen36()
        testGroqQwen36FallbackChoicesMoveToQwen38()
        testGroqDroppedModelsMoveToQwen38()
        testGroqDroppedModelsMoveOnlyOnce()
        testContextSummaryPreservesNonReasoningModelOutput()
        testContextModelDefaultsToQwen38()
        testDeprecatedDefaultContextModelMigratesToQwen38()
        testCustomContextModelIsPreserved()
        testLLMTransportTimeoutNormalization()
        testPostProcessingCooldownDispositionDefaultsToProcessed()
        testPostProcessingCooldownDispositionCanBeMarkedSkipped()
        testOldNoteBrowserOptOutIsTurnedOn()
        testMCPServerStartsOffAndRemembersTheSwitch()
        await testExistingInstallMigratesMissingTranscriptionPreferenceOn()
        await testStoredTranscriptionPreferenceIsPreserved()
        await testRecordOnlyDoesNotRequireAccessibility()
        await testTranscriptionOffPreservesRememberedBackend()
        await testTranscriptionOnPreservesRememberedBackendReadiness()
        await testNoteBrowserSelectionControlsTranscriptionWithoutForgettingModel()
        await testNoteBrowserSelectionRejectsUnreadyChoice()
        await testSettingsTranscriptionToggleRequiresReadyRememberedChoice()
        await testSettingsDraftPreservesPreviousReadyTranscriptionChoice()
        await testSettingsDismissalTurnsOffTranscriptionWithoutReadyModel()
        await testSettingsDismissalFallsBackToReadyTranscriptionModel()
        await testFreshInstallSeedsNewHiddenDefaultsOnce()
        await testCompletedInstallKeepsLegacyFallbacksWhenKeysAreMissing()
        await testStoredUserDefaultsBeatFirstInstallSeed()
        try testPreserveExactWordingIsRemovedFromSettingsAndPipeline()
        testLegacyMlxWhisperOptionsDefaultToOff()
        testLegacyMlxWhisperOptionsPersistIndependentlyFromEngine()
        testLegacyMlxWhisperOptionsFallBackToLegacyEnginePreference()
        testLegacyMlxWhisperOptionsStayVisibleWhenEngineIsTurnedOff()
        testPermissionStatusUpdateSkipsUnchangedValues()
        testRecordingOverlayLayoutPersistsWithoutCompactOverlayBoolean()
        testRecordingCancelShortcutDefaultsToEscape()
        testRecordingCancelShortcutPersistsDisabled()
        testRecordingCancelShortcutPersistsCustomShortcut()
        testRecordingCancelShortcutDisablesDefaultWhenStoredHoldUsesEscape()
        testRecordingCancelShortcutRejectsHoldConflict()
        testRecordingCancelShortcutRejectsPasteAgainConflict()
        testPasteAgainShortcutRejectsRecordingCancelConflict()
        testPasteAgainShortcutReportsManualModifierCollision()
        testHoldShortcutRejectsCancelConflict()
        testHoldShortcutRejectsMoreSpecificCancelOverlap()
        testRecordingCancelShortcutRejectsModifierOnlyOverlapWithKeyCombo()
        testRecordingCancelShortcutRejectsMoreSpecificHoldOverlap()
        testRecordingCancelShortcutRejectsManualModifierRuntimeOverlap()
        testCommandModeManualModifierReportsCancelOverlap()
        testStoppedTranscriptionCompletionSummaryTrimsFinalTranscript()
        try testStoppedTranscriptionRawFallbackEndsAsDone()
        try testInAppRecordingNeitherReadsTheSelectionNorPastes()
        testStoppedTranscriptionCompletionSummaryKeepsEmptyTranscriptEmpty()
        testTimeoutFailureReasonOverridesCommandFallback()
        testStoppedTranscriptionSettingsSnapshotCapturesHistoryMetadata()
        try testAppStateCreatedTranscriptionServicesPassLegacyMlxWhisperToggle()
        try testRetryRequestGatesStoredContextByCurrentToggleAndUsability()
        try testAppStateCapturesNativeWhisperExecutionBeforeImportAndRetryTasks()
        try testNoteBrowserTranscriptionMenuUsesFlatNativeCheckedItems()
        await testAudioImportConfigurationUsesChoiceDerivedBackend()
        try testInitialAudioImportUsesChoiceConfiguration()
        try testAudioImportSheetUsesChoiceDisplayRows()
        try testCloudTranscriptionActionsRequireProviderConfiguration()
        try testRecordingStartRequiresProviderConfigurationBeforePermissions()
        await testNoteBrowserTranscriptionChoiceDisplayIncludesResolvedModels()
        try testNoteBrowserTranscriptionChoiceSetterUpdatesLocalBackend()
        await testNativeWhisperInstallLeavesAppleActiveUntilCompletion()
        await testInstallCallWhileAlreadyInstallingStillArmsAutoSelection()
        await testNativeWhisperInstallAutoSelectsOnSuccess()
        await testExplicitBackendChoiceCancelsAutoSelectionOnly()
        await testNativeWhisperCancellationClearsAutoSelection()
        await testSettingsWhisperPickWaitsForDownload()
        await testAppStateInstancesKeepIndependentNativeWhisperEnvironments()
        await testNativeWhisperDeletionUsesOriginatingDependency()
        await testSetupProcessingPresetsPreserveProviderConfiguration()
        try testSetupProcessingPresetUsesExistingChoiceSetter()
        try testNormalizationGuardsStayInsideMainActorIsolation()
        await testAPITranscriptionModesRemainSelectableWithoutResolvedAPIKey()
        try testSettingsModelFirstTranscriptionUsesExistingChoiceSetter()
        try testSettingsLegacyManagementKeepsExistingModelRows()
        try testSettingsGlobalAPIKeyCanBeCleared()
        testAPIKeyCheckReasonsMatchTheResult()
        await testTranscriptionAPIKeyEnablesAPIModesWithoutGlobalAPIKey()
        await testEmptyTranscriptionAPIKeyFallsBackToGlobalAPIKey()
        await testRemovingAPIKeyPreservesSelectedAPIMode()
        await testRemovingAPIKeyPreservesSelectedAPIModeWhileRecording()
        await testSystemDefaultAndSystemAudioConvertsAPIRealtimeToStandard()
        await testSystemDefaultAndSystemAudioTurnsOffWithoutReadyFallback()
        await testSystemDefaultAndSystemAudioRejectsLiveModeSelections()
        await testCombinedSourceDisabledWhenQueuedLiveOnlyChoiceNotRecording()
        await testLegacyMicrophoneSelectionSeedsDevicePreference()
        await testMicrophoneSelectionPersistsAcrossSourceChanges()
        try await testSystemDefaultAndSystemAudioNormalizesStoredAPIRealtimeOnStartup()
        await testSystemDefaultAndSystemAudioStartupTurnsOffStoredRealtimeWithoutKey()
        await testSystemDefaultAndSystemAudioStartupTurnsOffStoredAppleLiveWithoutWhisper()
        await testSystemDefaultAndSystemAudioFallsBackFromStoredAppleLiveToInstalledNativeWhisperWithoutReentry()
        await testRepeatedNativeWhisperSelectionRemainsStable()
        await testLegacyAndNativeWhisperTransitionsRemainStable()
        await testLegacyToAppleLiveClearsLegacyEnginePreference()
        await testLegacyOnlyStoredConfigurationRemainsLegacyWithoutNativeWhisper()
        try testGoogleCalendarConnectionMetadataRestoresStartupState()
        testGoogleCalendarConnectionMetadataClearsCorruptValue()
        testCalendarRecordingReminderLeadMinutesMigrateLegacyValue()
        testCalendarRecordingReminderLeadMinutesNormalizesStoredSelection()
        testCalendarRecordingReminderLeadMinutesDefaultsStoredEmptySelection()
        testCalendarRecordingReminderLeadMinutesPersistNormalizedSelection()
        await testGoogleCalendarStoredCustomOAuthCredentialsAreIgnored()
        await testGoogleCalendarRefreshMarksNeedsReconnectWhenTokenMissing()
        await testGoogleCalendarUnreadableKeychainIsNotReconnect()
        await testGoogleCalendarRefreshMarksNeedsReconnectWhenRefreshTokenIsMissing()
        testGoogleCalendarReconnectErrorClassificationSeparatesClientConfigurationFailures()
        await testGoogleCalendarHealthyDoesNotClearDifferentFeatureFailure()
        await testGoogleCalendarHealthCheckRunsForConnectedMetadataWithoutSelectedCalendars()
        await testGoogleCalendarRefreshMarksTemporaryFailureWhenCalendarListFails()
        await testGoogleCalendarRefreshMarksOfflineWithoutNetwork()
        await testRefreshedTokenIsNotSavedAfterDisconnect()
        await testRefreshOfTokenReadBeforeSignInIsNotSaved()
        await testDisconnectKeepsTheAccountWhenTheTokenStays()
        await testStaleListReadDoesNotOverwriteNewSignIn()
        await testLegacyConnectionIsFiledUnderItsAccount()
        await testGoogleCalendarSuccessClearsOffline()
        await testGoogleCalendarOfflineKeepsLastCheckedTime()
        await testCalendarTabLoadsGoogleCalendarsOnlyOnce()
        await testCalendarTabRechecksGoogleAfterAProblem()
        await testFailedTokenDropsSavedGoogleEvents()
        await testCalendarTabSkipsProblemsAListReadCantClear()
        await testOfflineAfterAFailureShowsNoCheckTime()
        await testCancelledReminderFetchLeavesHealthAlone()
        await testAppleOnlyRefreshReusesGoogleEvents()
        await testReusedGoogleEventsMustMatchTheSelection()
        await testFailedGoogleFetchIsNotReused()
        await testCancelledDayFetchIsNotComplete()
        await testOfflineDoesNotHideAnotherFeaturesFailure()
        await testOfflineReminderFetchKeepsExistingReminders()
        await testIncompleteFetchDropsTheCache()
        await testOfflineReminderRefreshUsesSavedGoogleEvents()
        await testUnreadGoogleCalendarsKeepTheirReminders()
        await testDroppedConnectionOnALiveNetworkIsCheckedAgain()
        await testListReadWithoutEmailKeepsTheAccount()
        await testSavedGoogleEventsUseTheConnectionsAccount()
        testNetworkRecheckRetriesRemindersBehindAnotherProblem()
        testUnknownNetworkTimeoutIsOffline()
        await testGoogleCalendarRefreshMarksHealthyWhenCalendarListLoads()
        await testRetryAvailabilityRequiresStoredAudio()
        await testRetryAvailabilityOffersSelectableCloudAlternative()
        await testRetryAvailabilityRequiresModelSelection()
        await testRetryAvailabilityRequiresProviderConfiguration()
        await testRetryAvailabilityAcceptsConfiguredAPIStandard()
        await testRetryAvailabilityAsksForModelWhenTranscriptionIsOff()
        testResolvedRetryChoiceFollowsTranscriptionOffPolicy()
        try await testPickedRetryModelLeavesTranscriptionSettingsUnchanged()
        try testPickedRetrySavesItsModelWithTheJob()
        try await testOneTimeSheetRunsAndSavesAnyCloudModel()
        try await testImportSavesAPickedCloudModelWithTheJob()
        testImportPickedModelIDFollowsTheRetryRule()
        try await testStartupResumesAPickedCloudJobWithItsModel()
        try await testRetryPostProcessingKeepsAPartlyCleanedNote()
        try await testRetryPostProcessingNeverReplacesAnEdit()
        try await testRetryPostProcessingCleansStoredTranscriptWithoutTranscribing()
        try await testRetryPostProcessingDropsAResultAfterTheTranscriptChanged()
        testTitleBarDoubleClickFollowsSystemSetting()
        try testSettingsWindowUsesUnifiedTitleBar()
        try await testRetryPreservesMeetingSummaryMetadata()
        try await testAudioImportTimeoutPreservesRawTranscriptAndFailedOutcome()
        try await testRetryTimeoutPreservesRawTranscriptAndFailedOutcome()
        try await testCreatedAppStateKeepsItsRetryDependencySnapshot()
        try await testRetryTranscriptionFailurePreservesExistingAIOutcome()
        try await testTranscriptEditInvalidatesActiveRetryAfterDurableSave()
        try await testDeleteFailureCancelsActiveRetryWithoutResurrection()
        try testRetryWorkflowMutationRoutes()
        try testRetryUsesCurrentPostProcessingAndAudioOnlyMetadata()
        try testAudioOnlyRetryCreatesTranscriptFileAndPreservesMetadata()
        try testHistoryReconstructionPreservesMeetingSummaryMetadata()
        try testSuccessfulTranscriptionHistoryReceivesSpokenLanguage()
        try await testResumedRetryPersistsAIOutcomeAndCommandFallbackWhitespace()
        try await testUnresumedCloudTranscriptionShowsAsStopped()
        try testHistoryDeletionForgetsSummaryGenerationStateAfterPersistence()
        try testRealtimeConfiguredLanguageUsesOneRequestAndResolutionValue()
        try testAudioOnlyRetryDeletesNewTranscriptFileWhenStale()
        print("AppStateTranscriptionConfigurationTests passed")
    }

    private static let credentialStorageLayout = CredentialStorageLayout(
        directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "quill-app-state-transcription-credentials-\(UUID().uuidString)",
                isDirectory: true
            ),
        secrets: credentialSecrets
    )

    private static let credentialSecrets = InMemoryCredentialSecretStore()

    private static var credentialStore: CredentialStore {
        CredentialStore(layout: credentialStorageLayout)
    }

    private static func resetCredentialStore() {
        credentialSecrets.removeAll()
        let directory = credentialStorageLayout.directory
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return
        }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            preconditionFailure(
                "Could not reset isolated credential storage: \(error.localizedDescription)"
            )
        }
    }

    private static func testDefaultAppStateUsesExplicitCredentialLayout() throws {
        resetCredentialStore()
        defer { resetCredentialStore() }
        try credentialStore.save(
            "suite-key",
            account: "groq_api_key"
        )

        let appState = makeAppState()

        precondition(appState.apiKey == "suite-key")
    }

    /// #910: Groq's Whisper models are listed only on Groq's address. Another
    /// transcription address lists just the saved model, in Settings, the
    /// Note Browser menu, and the choice sheet alike. Synthetic host.
    @MainActor
    private static func testCloudModelListFollowsTheTranscriptionAddress() async {
        let appState = makeAppState()
        let previous = (appState.apiBaseURL, appState.transcriptionAPIURL, appState.transcriptionModel)
        defer {
            appState.apiBaseURL = previous.0
            appState.transcriptionAPIURL = previous.1
            appState.transcriptionModel = previous.2
        }
        appState.apiBaseURL = CloudProviderURL.defaultBaseURL
        appState.transcriptionAPIURL = ""
        appState.transcriptionModel = "whisper-large-v3"
        precondition(appState.standardAPIModelIDs == ["whisper-large-v3", "whisper-large-v3-turbo"])

        appState.transcriptionAPIURL = "https://api.example-asr.test/v1"
        appState.transcriptionModel = "synthetic-asr-1"
        precondition(
            appState.standardAPIModelIDs == ["synthetic-asr-1"],
            "another address lists only the saved model"
        )
        let cloudChoices = appState.noteBrowserTranscriptionChoiceDisplays
            .map(\.choice)
            .filter { if case .apiStandard = $0 { return true } else { return false } }
        precondition(cloudChoices == [.apiStandard(modelID: "synthetic-asr-1")])

        // No saved model: the default the app sends is still listed, so the
        // Cloud row keeps a choice that matches the current selection.
        appState.transcriptionModel = "  "
        precondition(
            appState.standardAPIModelIDs == [AppState.defaultTranscriptionModel],
            "an empty saved model lists the default it resolves to"
        )
    }

    /// #753: a cloud import copies its keys and URLs before it saves its
    /// file, so a withdrawal waits for that save like it waits for a running
    /// transcription. Synthetic host and key; the file is missing, so the
    /// save fails and nothing is sent.
    @MainActor
    private static func testWithdrawalWaitsForAPendingAudioImport() async throws {
        resetCredentialStore()
        UserDefaults.standard.removeObject(forKey: CloudConsentLedger.defaultsKey)
        let appState = makeAppState()
        let previousBaseURL = appState.apiBaseURL
        defer {
            appState.apiBaseURL = previousBaseURL
            resetCredentialStore()
            UserDefaults.standard.removeObject(forKey: CloudConsentLedger.defaultsKey)
        }
        let mainURL = "https://api.example-import.test/v1"
        appState.apiBaseURL = mainURL
        appState.apiKey = "sk-synthetic-import"
        appState.grantCloudConsent(forBaseURL: mainURL)
        guard case .withdraw(let main) = appState.cloudConsentKeyClear(.main) else {
            preconditionFailure("an agreed main key withdraws its provider")
        }

        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-missing-import-\(UUID().uuidString).wav")
        appState.importAudioFile(missing, choice: .apiStandard(modelID: "whisper-large-v3"))
        precondition(!appState.pendingAudioImportJobIDs.isEmpty, "the import is pending while its file saves")
        precondition(appState.isTranscriptionConfigurationLocked, "a pending import locks the transcription settings")
        precondition(appState.cloudConsentKeyClear(.main) == .refusedWhileBusy, "Settings refuses while an import is pending")
        precondition(appState.withdrawCloudConsent(for: main) == .refusedWhileBusy, "refused while an import is pending")
        precondition(appState.apiKey == "sk-synthetic-import" && appState.cloudConsent.hasConsent(forBaseURL: mainURL))

        // The save fails on the missing file, which ends the import.
        let deadline = Date().addingTimeInterval(10)
        while !appState.pendingAudioImportJobIDs.isEmpty, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        precondition(appState.pendingAudioImportJobIDs.isEmpty, "the failed save ends the import")
        precondition(appState.withdrawCloudConsent(for: main) == .withdrawn, "withdrawal goes through once nothing is pending")
        precondition(appState.apiKey.isEmpty)
    }

    /// #729 follow-up: the title names the request's provider from its
    /// first frame, and keeps the last one while the dialog closes.
    private static func testConsentDialogTitleNamesTheShownProvider() {
        let targets = CloudConsentTargets(
            apiBaseURL: "https://api.example-title.test/v1",
            apiKey: "sk-synthetic-title",
            apiKeyIsUnreadable: false,
            transcriptionAPIURL: "",
            transcriptionAPIKey: "",
            transcriptionAPIKeyIsUnreadable: false
        )
        guard let target = targets.unconsented(in: CloudConsentLedger()).first else {
            preconditionFailure("a key without consent needs asking")
        }
        let request = CloudConsentRequest(
            targets: [target],
            cancelNoteKey: CloudConsentCopy.cancelChangesNothingKey,
            onAgree: {},
            onCancel: {}
        )
        precondition(CloudConsentRequest.titleName(for: request, held: "") == target.displayName,
                     "the first frame already names the provider")
        precondition(CloudConsentRequest.titleName(for: nil, held: target.displayName) == target.displayName,
                     "the name stays while the dialog closes")
    }

    /// #723: clearing a key that goes to an agreed provider withdraws that
    /// provider, so saving it again asks again. Synthetic hosts and keys.
    private static func testClearingAnAgreedKeyWithdrawsItsProvider() throws {
        resetCredentialStore()
        UserDefaults.standard.removeObject(forKey: CloudConsentLedger.defaultsKey)
        defer {
            resetCredentialStore()
            UserDefaults.standard.removeObject(forKey: CloudConsentLedger.defaultsKey)
        }
        let mainURL = "https://api.example-consent.test/v1"
        let voiceURL = "https://voice.example-consent.test/v1"
        let appState = makeAppState()
        appState.apiBaseURL = mainURL
        appState.apiKey = "sk-synthetic-main"
        appState.grantCloudConsent(forBaseURL: mainURL)

        // The main key: withdraw, the key is gone from the Keychain too.
        guard case .withdraw(let main) = appState.cloudConsentKeyClear(.main) else {
            preconditionFailure("an agreed main key withdraws its provider")
        }
        precondition(main.origin == "https://api.example-consent.test")
        appState.isRecording = true
        precondition(appState.cloudConsentKeyClear(.main) == .refusedWhileBusy, "Settings refuses while recording")
        precondition(appState.withdrawCloudConsent(for: main) == .refusedWhileBusy, "refused while recording")
        precondition(appState.apiKey == "sk-synthetic-main" && appState.cloudConsent.hasConsent(forBaseURL: mainURL))
        appState.isRecording = false
        precondition(appState.withdrawCloudConsent(for: main) == .withdrawn)
        precondition(appState.apiKey.isEmpty)
        precondition(credentialStore.load(account: CredentialStore.providerAPIKeyAccount) == nil)
        precondition(!appState.cloudConsent.hasConsent(forBaseURL: mainURL))
        precondition(CloudConsentLedger.load(from: .standard).grants.isEmpty, "the withdrawal is stored")
        var again = appState.cloudConsentTargets
        again.apiKey = "sk-synthetic-main"
        precondition(again.unconsented(in: appState.cloudConsent).map(\.baseURL) == [mainURL], "saving it again asks again")

        // Two keys for one provider (the owner's 2026-10-31 decision):
        // clearing the transcription key deletes only it; the main key and
        // consent stay. Clearing the main key after it, the last key there,
        // withdraws.
        appState.apiKey = "sk-synthetic-main"
        appState.transcriptionAPIKey = "sk-synthetic-voice"
        appState.grantCloudConsent(forBaseURL: mainURL)
        precondition(appState.cloudConsentKeyClear(.transcription) == .delete, "the main key still goes there")
        precondition(appState.cloudConsentKeyClear(.main) == .delete, "the transcription key still goes there")
        appState.isRecording = true
        precondition(appState.cloudConsentKeyClear(.transcription) == .delete, "nothing is withdrawn, so recording doesn't block it")
        appState.isRecording = false
        appState.transcriptionAPIKey = ""
        precondition(credentialStore.load(account: CredentialStore.transcriptionAPIKeyAccount) == nil, "the cleared key is deleted")
        precondition(appState.apiKey == "sk-synthetic-main", "the main key stays")
        precondition(credentialStore.load(account: CredentialStore.providerAPIKeyAccount) != nil, "and stays in the Keychain")
        precondition(appState.cloudConsent.hasConsent(forBaseURL: mainURL), "consent stays")
        guard case .withdraw(let last) = appState.cloudConsentKeyClear(.main) else {
            preconditionFailure("the last key there withdraws its provider")
        }
        precondition(appState.withdrawCloudConsent(for: last) == .withdrawn)
        precondition(appState.apiKey.isEmpty && !appState.cloudConsent.hasConsent(forBaseURL: mainURL))

        // A separate transcription provider: its key and URL go, the main pair stays.
        appState.apiKey = "sk-synthetic-main"
        appState.transcriptionAPIURL = voiceURL
        appState.transcriptionAPIKey = "sk-synthetic-voice"
        appState.grantCloudConsent(forBaseURL: mainURL)
        appState.grantCloudConsent(forBaseURL: voiceURL)
        guard case .withdraw(let voice) = appState.cloudConsentKeyClear(.transcription) else {
            preconditionFailure("an agreed transcription key withdraws its provider")
        }
        precondition(voice.origin == "https://voice.example-consent.test")
        precondition(appState.withdrawCloudConsent(for: voice) == .withdrawn)
        precondition(appState.transcriptionAPIKey.isEmpty && appState.transcriptionAPIURL.isEmpty)
        precondition(appState.apiKey == "sk-synthetic-main" && appState.cloudConsent.hasConsent(forBaseURL: mainURL))
        precondition(!appState.cloudConsent.hasConsent(forBaseURL: voiceURL))
    }

    private static func testClearingAKeySavedBeforeConsentOnlyDeletesIt() throws {
        resetCredentialStore()
        UserDefaults.standard.removeObject(forKey: CloudConsentLedger.defaultsKey)
        defer {
            resetCredentialStore()
            UserDefaults.standard.removeObject(forKey: CloudConsentLedger.defaultsKey)
        }
        let appState = makeAppState()
        appState.apiBaseURL = "https://api.example-consent.test/v1"
        appState.apiKey = "sk-synthetic-main"
        appState.transcriptionAPIKey = "sk-synthetic-voice"
        precondition(appState.cloudConsentKeyClear(.main) == .delete, "no consent, so Settings only deletes the key")
        precondition(appState.cloudConsentKeyClear(.transcription) == .delete)
        appState.isRecording = true
        precondition(appState.cloudConsentKeyClear(.main) == .delete, "deleted while recording too, as before")
        appState.isRecording = false
        appState.apiKey = ""
        precondition(credentialStore.load(account: CredentialStore.providerAPIKeyAccount) == nil, "deleted as before")
        precondition(appState.transcriptionAPIKey == "sk-synthetic-voice", "the other key stays")
    }

    /// #723 review: a refused Withdraw row's message goes under the consent
    /// rows, not under a key it guessed; the message never outlasts the work;
    /// a URL the Save button saved with a cleared transcription key is saved
    /// after the withdrawal when it needs no new consent, instead of being
    /// dropped.
    private static func testWithdrawalPromptPlacesItsMessageAndKeepsTheURL() {
        let target = CloudConsentTargets(
            apiBaseURL: "https://voice.example-consent.test/v1",
            apiKey: "sk-synthetic-voice",
            apiKeyIsUnreadable: false,
            transcriptionAPIURL: "",
            transcriptionAPIKey: "",
            transcriptionAPIKeyIsUnreadable: false
        ).targets[0]
        let row = CloudConsentWithdrawalPrompt(target: target)
        precondition(row.busyPlace == .consentRows, "a Withdraw row's refusal stays at the rows")
        precondition(row.clearedField == nil, "a Withdraw row cleared no field, so a close restores none")
        precondition(CloudConsentWithdrawalPrompt(target: target, clearedField: .main).busyPlace == .mainKey)
        precondition(CloudConsentBusyPlace.consentRows.isShown(at: .consentRows, isLocked: true))
        precondition(!CloudConsentBusyPlace.consentRows.isShown(at: .mainKey, isLocked: true))
        precondition(!CloudConsentBusyPlace.mainKey.isShown(at: .mainKey, isLocked: false), "gone once recording ends")

        let saved = "https://voice.example-consent.test/v1"
        let typed = "https://other.example-consent.test/v1"
        precondition(CloudConsentWithdrawalPrompt.transcriptionURLToSave(typed: " \(typed) ", saved: saved) == typed)
        precondition(CloudConsentWithdrawalPrompt.transcriptionURLToSave(typed: saved, saved: saved) == nil)
        let cleared = CloudConsentWithdrawalPrompt(
            target: target, clearedField: .transcription, transcriptionURLToSave: typed
        )
        precondition(cleared.busyPlace == .transcriptionKey)
        precondition(cleared.transcriptionURLToSave == typed, "the URL saved with the key is saved after withdrawing")
        precondition(CloudConsentWithdrawalPrompt(
            target: target, clearedField: .main, transcriptionURLToSave: typed
        ).transcriptionURLToSave == nil, "clearing the main key saves no transcription URL")

        // Saved after the withdrawal only when it reaches no provider without
        // consent; otherwise it stays typed for Save to ask.
        resetCredentialStore()
        UserDefaults.standard.removeObject(forKey: CloudConsentLedger.defaultsKey)
        defer {
            resetCredentialStore()
            UserDefaults.standard.removeObject(forKey: CloudConsentLedger.defaultsKey)
        }
        let mainURL = "https://api.example-consent.test/v1"
        let appState = makeAppState()
        appState.apiBaseURL = mainURL
        appState.apiKey = "sk-synthetic-main"
        appState.grantCloudConsent(forBaseURL: mainURL)
        precondition(CloudConsentWithdrawalPrompt.savesWithoutConsent("", in: appState), "back to the agreed main provider")
        precondition(!CloudConsentWithdrawalPrompt.savesWithoutConsent(typed, in: appState), "the main key would reach a new provider")
    }

    private static func transcriptionTestDependencies(
        from base: AppStateDependencies = .live,
        status: @escaping @Sendable (NativeWhisperModel) -> NativeWhisperInstallStatus = {
            _ in .notInstalled
        }
    ) -> AppStateDependencies {
        var dependencies = base
        dependencies.credentialStorageLayout = credentialStorageLayout
        dependencies.nativeWhisper.installStatus = status
        return dependencies
    }

    private static func makeAppState() -> AppState {
        makeAppState(dependencies: transcriptionTestDependencies())
    }

    private static func makeAppState(
        dependencies: AppStateDependencies
    ) -> AppState {
        // Google sign-ins in tests never reach the Keychain (#929).
        AppState.googleCalendarTokenKeychain = GoogleCalendarTokenKeychain(save: { _, _ in }, delete: { _ in })
        return AppState(dependencies: dependencies)
    }

    private static func localAITranscriptionDependencies(
        installStatus: LocalAIInstallStatus,
        nativeWhisperStatus: NativeWhisperInstallStatus = .notInstalled
    ) -> AppStateDependencies {
        var dependencies = transcriptionTestDependencies(status: { _ in nativeWhisperStatus })
        dependencies.localAI.installStatus = { _ in installStatus }
        // Never download in tests: installs start and stay pending.
        dependencies.localAI.startInstall = { _, _, _ in LocalAIInstallTask() }
        dependencies.localAI.processingAvailability = {
            LocalAIProcessingAvailability(
                isAppleSilicon: true,
                runnerIsExecutable: true,
                physicalMemory: 64 * 1024 * 1024 * 1024
            )
        }
        return dependencies
    }

    private static func makeLocalAIAppState(
        installStatus: LocalAIInstallStatus,
        nativeWhisperStatus: NativeWhisperInstallStatus = .notInstalled
    ) async -> AppState {
        let appState = await MainActor.run {
            AppState(dependencies: localAITranscriptionDependencies(
                installStatus: installStatus,
                nativeWhisperStatus: nativeWhisperStatus
            ))
        }
        await appState.waitForLocalAIInstallStateRefresh()
        return appState
    }

    private static func testLocalAIChoiceRoundTripsThroughSettings() async {
        resetDefaults()
        let appState = await makeLocalAIAppState(installStatus: .ready)
        await MainActor.run {
            appState.setNoteBrowserTranscriptionChoice(.localAI(modelID: "gemma-4-e4b-it"))
            precondition(appState.localAITranscriptionModelID == "gemma-4-e4b-it", "model id stored")
            precondition(appState.useLocalTranscription, "local flag")
            precondition(!appState.useLegacyMlxWhisper, "legacy cleared")
            precondition(!appState.realtimeStreamingEnabled, "realtime cleared")
            precondition(
                appState.currentNoteBrowserTranscriptionChoice == .localAI(modelID: "gemma-4-e4b-it"),
                "choice derived"
            )
            precondition(
                UserDefaults.standard.string(forKey: "local_ai_transcription_model") == "gemma-4-e4b-it",
                "persisted key"
            )
            precondition(
                appState.noteBrowserTranscriptionChoiceLabel == "Gemma 4 E4B",
                "Note Browser names the model, like Native Whisper: \(appState.noteBrowserTranscriptionChoiceLabel)"
            )
            precondition(
                appState.isNoteBrowserTranscriptionChoiceReady(.localAI(modelID: "gemma-4-e4b-it")),
                "installed model is ready"
            )

            // Cloud Standard is always available, so normalization keeps it.
            appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "whisper-large-v3")
            )
            precondition(appState.localAITranscriptionModelID == nil, "cleared by other choice")
            precondition(
                appState.noteBrowserTranscriptionChoiceLabel == "whisper-large-v3",
                "Cloud Standard shows its model: \(appState.noteBrowserTranscriptionChoiceLabel)"
            )
            precondition(!appState.useLocalTranscription, "cloud choice applied")
            appState.setNoteBrowserTranscriptionChoice(.appleLive)
            precondition(
                appState.noteBrowserTranscriptionChoiceLabel == "Apple Speech",
                "Apple Live shows its engine: \(appState.noteBrowserTranscriptionChoiceLabel)"
            )
        }
    }

    private static func testLocalAIListsOnlyTranscriptionCapableModels() async {
        resetDefaults()
        let appState = await makeLocalAIAppState(installStatus: .ready)
        await MainActor.run {
            let ids = appState.noteBrowserTranscriptionChoiceDisplays.compactMap { display -> String? in
                if case .localAI(let id) = display.choice { return id }
                return nil
            }
            precondition(
                ids == ["gemma-4-e4b-it", "qwen3-asr-0.6b", "qwen3-asr-1.7b"],
                "transcription models listed, Qwen2.5 not: \(ids)"
            )
        }
    }

    private static func testUninstalledLocalAIChoiceIsUnavailableNotSwitched() async {
        resetDefaults()
        let appState = await makeLocalAIAppState(installStatus: .notInstalled)
        await MainActor.run {
            let choice = TranscriptionBackendChoice.localAI(modelID: "gemma-4-e4b-it")
            let display = appState.noteBrowserTranscriptionDisplay(for: choice)
            precondition(!display.isAvailable, "unavailable without package")
            precondition(display.unavailableReason != nil, "has a reason")
            precondition(!appState.isNoteBrowserTranscriptionChoiceReady(choice), "not ready")
        }
    }

    private static func testUnknownStoredLocalAIModelResolvesUnavailable() async {
        resetDefaults()
        UserDefaults.standard.set("retired-model", forKey: "local_ai_transcription_model")
        UserDefaults.standard.set(true, forKey: "use_local_transcription")
        let appState = await makeLocalAIAppState(installStatus: .ready)
        await MainActor.run {
            precondition(
                appState.currentNoteBrowserTranscriptionChoice == .localAI(modelID: "retired-model"),
                "keeps the user's choice"
            )
            precondition(
                !appState.noteBrowserTranscriptionDisplay(for: .localAI(modelID: "retired-model")).isAvailable,
                "unknown model unavailable"
            )
        }
    }

    private static func testEightGigabyteMacListsOnlyLightTranscriptionModel() async {
        resetDefaults()
        var dependencies = localAITranscriptionDependencies(installStatus: .ready)
        dependencies.localAI.processingAvailability = {
            LocalAIProcessingAvailability(
                isAppleSilicon: true,
                runnerIsExecutable: true,
                physicalMemory: 8 * 1024 * 1024 * 1024
            )
        }
        let appState = await MainActor.run { AppState(dependencies: dependencies) }
        await appState.waitForLocalAIInstallStateRefresh()
        await MainActor.run {
            precondition(
                appState.localAITranscriptionChoices == [.localAI(modelID: "qwen3-asr-0.6b")],
                "8 GB Macs get Qwen3-ASR 0.6B but not Gemma: \(appState.localAITranscriptionChoices)"
            )
        }
    }

    private static func testLocalModeKeepsSelectedLocalAIModel() async {
        resetDefaults()
        // Native Whisper is also ready, so without the Local AI preference the
        // local mode would switch to Native Whisper.
        let appState = await makeLocalAIAppState(
            installStatus: .ready,
            nativeWhisperStatus: .ready
        )
        await MainActor.run {
            let choice = TranscriptionBackendChoice.localAI(modelID: "gemma-4-e4b-it")
            appState.setNoteBrowserTranscriptionChoice(choice)
            appState.setNoteBrowserTranscriptionMode(.localWhisper)
            precondition(
                appState.currentNoteBrowserTranscriptionChoice == choice,
                "local mode keeps the Local AI choice"
            )
        }
    }

    private static func testReloadHintOnlyWhenLocalModelsDiffer() async {
        resetDefaults()
        let appState = await makeLocalAIAppState(installStatus: .ready)
        await MainActor.run {
            appState.disablePostProcessing = false
            precondition(
                appState.localAIModelReloadHintFeatures.isEmpty,
                "no hint without local transcription"
            )

            appState.setNoteBrowserTranscriptionChoice(.localAI(modelID: "gemma-4-e4b-it"))
            appState.selectAIProcessingBackendChoice(
                .localAI(modelID: "qwen2.5-7b-instruct"),
                for: .postProcessing
            )
            precondition(
                appState.localAIModelReloadHintFeatures == ["Post-processing"],
                "hint names the feature: \(appState.localAIModelReloadHintFeatures)"
            )

            appState.selectAIProcessingBackendChoice(
                .localAI(modelID: "gemma-4-e4b-it"),
                for: .postProcessing
            )
            precondition(
                appState.localAIModelReloadHintFeatures.isEmpty,
                "same model, no hint"
            )

            appState.selectAIProcessingBackendChoice(
                .localAI(modelID: "qwen2.5-7b-instruct"),
                for: .postProcessing
            )
            appState.disablePostProcessing = true
            precondition(
                appState.localAIModelReloadHintFeatures.isEmpty,
                "disabled feature, no hint"
            )
        }
    }

    private static func testSelectingUninstalledLocalAIWaitsForInstall() async {
        resetDefaults()
        let appState = await makeLocalAIAppState(installStatus: .notInstalled)
        await MainActor.run {
            appState.selectLocalAITranscriptionModel("gemma-4-e4b-it")
            precondition(
                appState.pendingLocalAITranscriptionModelID == "gemma-4-e4b-it",
                "pending until ready"
            )
            precondition(
                appState.localAITranscriptionModelID == nil,
                "choice not applied before install"
            )
            appState.cancelLocalAITranscriptionAutoSelection()
            precondition(
                appState.pendingLocalAITranscriptionModelID == nil,
                "choosing another backend cancels auto-selection"
            )
            appState.selectLocalAITranscriptionModel("gemma-4-e4b-it")
            appState.cancelLocalAIInstall(LocalAIModelCatalog.gemma4E4B)
            precondition(
                appState.pendingLocalAITranscriptionModelID == nil,
                "cancel clears the pending choice"
            )
        }
    }

    private static func testSettingsPickWaitsForDownloadLikeTheAIPickers() async {
        resetDefaults()
        let appState = await makeLocalAIAppState(installStatus: .notInstalled)
        await MainActor.run {
            appState.markLocalAITranscriptionModelPending("gemma-4-e4b-it")
            precondition(
                appState.pendingLocalAITranscriptionModelID == "gemma-4-e4b-it",
                "a pick that needs its download is pending"
            )
            precondition(
                !appState.localAIInstallState(for: LocalAIModelCatalog.gemma4E4B).isInstalling,
                "picking alone doesn't start the download"
            )
            appState.discardUndownloadedLocalAISelections()
            precondition(
                appState.pendingLocalAITranscriptionModelID == nil,
                "closing Settings drops a pick that never downloaded"
            )
            appState.selectLocalAITranscriptionModel("gemma-4-e4b-it")
            appState.discardUndownloadedLocalAISelections()
            precondition(
                appState.pendingLocalAITranscriptionModelID == "gemma-4-e4b-it",
                "a running download keeps its pick"
            )
        }

        // A failed download keeps its error on the row, but closing Settings
        // drops the pick so it can't switch transcription later.
        resetDefaults()
        let completions = LocalAICompletionBox()
        var dependencies = localAITranscriptionDependencies(installStatus: .notInstalled)
        dependencies.localAI.startInstall = { _, _, completion in
            completions.store(completion)
            return LocalAIInstallTask()
        }
        let failing = await MainActor.run { AppState(dependencies: dependencies) }
        await failing.waitForLocalAIInstallStateRefresh()
        await MainActor.run { failing.selectLocalAITranscriptionModel("gemma-4-e4b-it") }
        completions.fail(.downloadFailed("synthetic"))
        for _ in 0..<200 {
            let stopped = await MainActor.run {
                !failing.localAIInstallState(for: LocalAIModelCatalog.gemma4E4B).isInstalling
            }
            if stopped { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        await MainActor.run {
            failing.markLocalAITranscriptionModelPending("gemma-4-e4b-it")
            failing.discardUndownloadedLocalAISelections()
            precondition(
                failing.pendingLocalAITranscriptionModelID == nil,
                "a failed download doesn't keep a pick that could switch later"
            )
        }

        resetDefaults()
        let browser = await makeLocalAIAppState(installStatus: .notInstalled)
        await MainActor.run {
            browser.markLocalAITranscriptionModelPending("gemma-4-e4b-it")
            browser.armNativeWhisperAutoSelection()
            browser.setNoteBrowserTranscriptionSelection(.appleLive)
            precondition(
                browser.pendingLocalAITranscriptionModelID == nil
                    && !browser.willAutoSelectNativeWhisperWhenReady,
                "a Note Browser pick cancels picks waiting for a download"
            )
        }

        resetDefaults()
        let ready = await makeLocalAIAppState(installStatus: .ready)
        await MainActor.run {
            ready.markLocalAITranscriptionModelPending("gemma-4-e4b-it")
            precondition(
                ready.pendingLocalAITranscriptionModelID == nil,
                "a downloaded model is never pending"
            )
        }
    }

    private static func testStartupKeepsLocalAIChoiceBeforeStatusRefresh() async {
        resetDefaults()
        UserDefaults.standard.set("gemma-4-e4b-it", forKey: "local_ai_transcription_model")
        UserDefaults.standard.set(true, forKey: "use_local_transcription")
        UserDefaults.standard.set(true, forKey: "transcription_enabled")
        UserDefaults.standard.set(true, forKey: "hasCompletedSetup")
        // A slow status check keeps the initial refresh running while
        // initialization normalizes the saved transcription choice.
        let gate = DispatchSemaphore(value: 0)
        var dependencies = localAITranscriptionDependencies(installStatus: .ready)
        dependencies.localAI.installStatus = { _ in
            _ = gate.wait(timeout: .now() + 2)
            return .ready
        }
        let appState = await MainActor.run { AppState(dependencies: dependencies) }
        await MainActor.run {
            precondition(
                appState.currentNoteBrowserTranscriptionChoice
                    == .localAI(modelID: "gemma-4-e4b-it"),
                "saved Local AI choice survives startup normalization"
            )
            precondition(appState.transcriptionEnabled, "transcription stays on")
            precondition(
                appState.isLocalAITranscriptionModelUsable("gemma-4-e4b-it"),
                "unknown status is treated as usable until checked"
            )
        }
        gate.signal()
        gate.signal()
        await appState.waitForLocalAIInstallStateRefresh()
        await MainActor.run {
            precondition(
                appState.currentNoteBrowserTranscriptionChoice
                    == .localAI(modelID: "gemma-4-e4b-it"),
                "choice kept after refresh"
            )
        }
    }

    private static func testFinishedDownloadDoesNotTurnTranscriptionOn() async {
        resetDefaults()
        let status = LocalAIStatusBox(.notInstalled)
        let completions = LocalAICompletionBox()
        var dependencies = localAITranscriptionDependencies(installStatus: .notInstalled)
        dependencies.localAI.installStatus = { _ in status.value }
        dependencies.localAI.startInstall = { _, _, completion in
            completions.store(completion)
            return LocalAIInstallTask()
        }
        let appState = await MainActor.run { AppState(dependencies: dependencies) }
        await appState.waitForLocalAIInstallStateRefresh()
        await MainActor.run {
            appState.selectLocalAITranscriptionModel("gemma-4-e4b-it")
            appState.transcriptionEnabled = false
        }
        status.value = .ready
        completions.complete()
        for _ in 0..<200 {
            let applied = await MainActor.run {
                appState.pendingLocalAITranscriptionModelID == nil
            }
            if applied { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        await MainActor.run {
            precondition(
                appState.pendingLocalAITranscriptionModelID == nil,
                "pending choice consumed"
            )
            precondition(
                appState.currentNoteBrowserTranscriptionChoice
                    == .localAI(modelID: "gemma-4-e4b-it"),
                "finished download applies the chosen model"
            )
            precondition(
                !appState.transcriptionEnabled,
                "finished download keeps transcription off, like Native Whisper"
            )
        }
    }

    private static func testLocalAIRetryRecordsLocalAIModelID() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            resetDefaults()
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            let originalItem = try retryHistoryItem(
                in: environment.storageLayout,
                filePrefix: "local-ai-retry"
            )
            _ = try store.append(originalItem, maxCount: 10)
            // An empty model folder: the runtime reports the package missing,
            // so the retry fails fast without starting llama-server.
            let emptyModels = environment.rootDirectory
                .appendingPathComponent("local-ai-models", isDirectory: true)
            var dependencies = localAITranscriptionDependencies(installStatus: .ready)
            dependencies.storageLayout = environment.storageLayout
            dependencies.credentialStorageLayout = environment.dependencies.credentialStorageLayout
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.localAI.makeServerManager = {
                LocalAIServerManager(store: LocalAIModelStore(rootDirectory: emptyModels))
            }
            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await appState.waitForLocalAIInstallStateRefresh()
            await MainActor.run {
                appState.setNoteBrowserTranscriptionChoice(.localAI(modelID: "gemma-4-e4b-it"))
                precondition(
                    appState.noteBrowserRetryAvailability(for: originalItem) == .ready,
                    "Local AI retry is available"
                )
                appState.retryTranscription(item: originalItem)
            }
            await waitUntil {
                !appState.retryingItemIDs.contains(originalItem.id)
            }
            let item = try requireHistoryItem(
                withID: originalItem.id,
                in: store.loadAllHistory()
            )
            precondition(
                item.localTranscriptionModelID == "gemma-4-e4b-it",
                "retry records the Local AI model: \(item.localTranscriptionModelID)"
            )
        }
    }

    private static func testMakeTranscriptionServiceUsesLocalConfiguration() throws {
        resetDefaults()
        let appState = makeAppState()
        appState.useLocalTranscription = true
        appState.localTranscriptionModel = .find(id: "apple-speech")
        appState.transcriptionLanguage = .find(code: "en")
        appState.localWhisperPath = "/tmp/quill-test-mlx-whisper"

        let service = try appState.makeTranscriptionService()
        let configuration = mirroredTranscriptionConfiguration(service)

        assert(configuration.useLocalTranscription)
        assert(configuration.localTranscriptionModelID == "apple-speech")
        assert(configuration.transcriptionLanguageCode == "en")
        assert(configuration.localWhisperPath == "/tmp/quill-test-mlx-whisper")
        let execution = Mirror(reflecting: service)
            .descendant("nativeWhisperExecution")
            as? NativeWhisperExecutionSnapshot
        assert(execution == nil)
    }

    private static func testMakeTranscriptionServiceMapsEmptyLocalWhisperPathToNil() throws {
        resetDefaults()
        let appState = makeAppState()
        appState.useLocalTranscription = true
        appState.localWhisperPath = ""

        let service = try appState.makeTranscriptionService()
        let configuration = mirroredTranscriptionConfiguration(service)

        assert(configuration.localWhisperPath == nil)
    }

    private static func testMakeTranscriptionServiceDefaultsLegacyMlxWhisperOff() throws {
        resetDefaults()
        let appState = makeAppState()
        appState.useLocalTranscription = true
        appState.localTranscriptionModel = .find(id: "mlx-community/whisper-large-v3-turbo")

        let service = try appState.makeTranscriptionService()
        let configuration = mirroredTranscriptionConfiguration(service)

        assert(configuration.useLegacyMlxWhisper == false)
    }

    private static func testMakeTranscriptionServicePassesLegacyMlxWhisperToggle() throws {
        resetDefaults()
        let appState = makeAppState()
        appState.isRecording = true
        appState.useLocalTranscription = true
        appState.useLegacyMlxWhisper = true

        let service = try appState.makeTranscriptionService()
        let configuration = mirroredTranscriptionConfiguration(service)

        assert(configuration.useLegacyMlxWhisper == true)
    }

    private static func testMakeTranscriptionServiceUsesOriginatingNativeWhisperExecution()
        throws {
        resetDefaults()
        var dependencies = transcriptionTestDependencies(status: { _ in .ready })
        dependencies.nativeWhisper.makeExecutionSnapshot = {
            markerNativeWhisperExecution(modelID: "originating-app-state")
        }
        let appState = makeAppState(dependencies: dependencies)
        appState.useLocalTranscription = true
        appState.useLegacyMlxWhisper = false
        appState.localTranscriptionModel = .find(
            id: "mlx-community/whisper-large-v3-turbo"
        )

        let service = try appState.makeTranscriptionService()
        let execution = Mirror(reflecting: service)
            .descendant("nativeWhisperExecution")
            as? NativeWhisperExecutionSnapshot

        assert(execution?.modelID == "originating-app-state")
    }

    private static func testExecutionSnapshotKeepsCloudServiceConfigurationImmutable() throws {
        let cloud = try CloudTranscriptionExecutionSnapshot(
            baseURL: "https://original.example.com/openai/v1/",
            apiKey: "original-key",
            model: "whisper-large-v3",
            language: "ko",
            encodedUploadCeilingBytes: 19_000_000
        )
        let completion = TranscriptionCompletionSnapshot(
            postProcessingEnabled: true,
            outputLanguage: "ko",
            pressEnterCommandEnabled: false
        )
        let snapshot = TranscriptionExecutionSnapshot.cloud(cloud, completion)

        let service = try snapshot.makeTranscriptionService()
        let configuration = mirroredCompleteTranscriptionConfiguration(service)

        assert(configuration.apiKey == "original-key")
        assert(configuration.baseURL == "https://original.example.com/openai/v1")
        assert(!configuration.useLocalTranscription)
        assert(configuration.transcriptionModel == "whisper-large-v3")
        assert(configuration.language == "ko")
        assert(configuration.encodedUploadCeilingBytes == 19_000_000)
    }

    private static func testExecutionSnapshotKeepsLocalServiceConfigurationImmutable() throws {
        let local = LocalTranscriptionExecutionSnapshot(
            model: .find(id: "mlx-community/whisper-large-v3-turbo"),
            localWhisperPath: "/tmp/original-mlx-whisper",
            useLegacyMlxWhisper: true,
            language: .find(code: "ja"),
            nativeWhisperExecution: markerNativeWhisperExecution(
                modelID: "retry-origin"
            )
        )
        let completion = TranscriptionCompletionSnapshot(
            postProcessingEnabled: false,
            outputLanguage: "ja",
            pressEnterCommandEnabled: true
        )
        let snapshot = TranscriptionExecutionSnapshot.local(local, completion)

        let service = try snapshot.makeTranscriptionService()
        let configuration = mirroredCompleteTranscriptionConfiguration(service)

        assert(configuration.useLocalTranscription)
        assert(configuration.localTranscriptionModelID == "mlx-community/whisper-large-v3-turbo")
        assert(configuration.localWhisperPath == "/tmp/original-mlx-whisper")
        assert(configuration.useLegacyMlxWhisper)
        assert(configuration.transcriptionLanguageCode == "ja")
        let execution = Mirror(reflecting: service)
            .descendant("nativeWhisperExecution")
            as? NativeWhisperExecutionSnapshot
        assert(execution?.modelID == "retry-origin")
    }

    private static func testTranscriptionResponseFormatUsesVerboseJSONForKnownWhisperModels() {
        for model in ["whisper-1", "whisper-large-v3", "whisper-large-v3-turbo", " WHISPER-LARGE-V3 "] {
            assert(CloudTranscriptionUpload.responseFormat(forModel: model) == "verbose_json")
        }
    }

    private static func testTranscriptionResponseFormatUsesJSONForOtherModels() {
        for model in ["gpt-4o-transcribe", "gpt-4o-mini-transcribe", "custom-whisper-compatible-model", ""] {
            assert(CloudTranscriptionUpload.responseFormat(forModel: model) == "json")
        }
    }

    /// The Mac keeps the provider host in a note's status, but iCloud gets
    /// the status without it, so the iPhone only ever sees that one. The
    /// warning's synced dismissal must be built from the synced status, or
    /// a warning dismissed on one device stays on the other (#745).
    private static func testPostProcessingWarningDismissalUsesTheSyncedStatus() {
        let record = QuillUserIssueError.cloudHTTP(
            status: 500,
            providerHost: "api.example.com",
            modelID: "provider/model"
        ).record
        let local = record.persistedStatus
        let synced = QuillUserIssueRecord.persistedStatusWithoutProviderHost(local)
        assert(local != synced, "the fixture carries a host")
        let onMac = AppState.syncedPostProcessingWarning(code: record.code, status: local)
        let onIPhone = NoteNoticeDismissals.Notice.postProcessingWarning(code: record.code.rawValue, status: synced)
        assert(onMac == onIPhone, "both devices dismiss the same warning")
        assert(AppState.syncedPostProcessingWarning(code: record.code, status: synced) == onMac,
               "a merge that brings back the synced status keeps it dismissed")
    }

    private static func testTranscriptionHTTP400UsesConfigurationIssue() {
        let issue = QuillUserIssueError.cloudHTTP(
            status: 400,
            providerHost: "api.example.com",
            modelID: "provider/model"
        )

        assert(issue.record.code == .providerConfigurationInvalid)
        assert(issue.record.context.httpStatus == 400)
        assert(issue.record.context.providerHost == "api.example.com")
        assert(issue.record.context.modelID == "provider/model")
    }

    private static func testTranscriptionProviderPairFallsBackToTheMainAPI() {
        let main = (url: "https://api.example.com/openai/v1", key: "main-key")
        assert(TranscriptionProviderPair(transcriptionAPIURL: " ", transcriptionAPIKey: "", apiBaseURL: main.url, apiKey: main.key) == nil)

        let urlOnly = TranscriptionProviderPair(transcriptionAPIURL: " https://speech.example.com/v1 ", transcriptionAPIKey: "", apiBaseURL: main.url, apiKey: main.key)
        assert(urlOnly?.baseURL == "https://speech.example.com/v1" && urlOnly?.key == "main-key")

        let keyOnly = TranscriptionProviderPair(transcriptionAPIURL: "", transcriptionAPIKey: " speech-key ", apiBaseURL: main.url, apiKey: main.key)
        assert(keyOnly?.baseURL == main.url && keyOnly?.key == "speech-key")

        let source = try! String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        // Every change to either pair re-checks, including Clear and the main key or URL.
        for value in ["transcriptionAPIURL", "transcriptionAPIKey", "apiBaseURL", "apiKey"] {
            assert(source.contains(".onChange(of: appState.\(value))"), value)
        }
        // Only the latest check may clear the progress indicator.
        assert(source.contains("guard transcriptionPairCheckID == checkID else { return }"))
        // Save next to the transcription key saves both fields and checks
        // them, even when nothing changed (#576).
        assert(source.contains("saveTranscriptionProviderFields()"))
        // A passing check says so, and a failing one clears that (#576).
        assert(source.contains("transcriptionPairCheckPassed = valid"))
        assert(source.contains("Label(\"Transcription URL and key checked\""))
        // Unsaved edits hide the passing result, which describes the saved pair.
        assert(source.contains("transcriptionPairCheckPassed && transcriptionInputsMatchSaved"))
        assert(source.contains("if appState.transcriptionAPIURL == url, appState.transcriptionAPIKey == key {\n            checkTranscriptionProviderPair()\n            return"))
    }

    private static func testQwen38ModelConfiguration() {
        assert(ModelConfiguration.llmModels.contains("qwen/qwen3.8-27b"))
        assert(!ModelConfiguration.llmModels.contains("qwen/qwen3.6-27b"))
        assert(!ModelConfiguration.llmModels.contains("groq/compound"))
        assert(!ModelConfiguration.llmModels.contains("groq/compound-mini"))
        assert(ModelConfiguration.visionModels == ["qwen/qwen3.8-27b"])
        // Matches upstream's list (#577).
        assert(ModelConfiguration.llmModels == [
            "openai/gpt-oss-20b",
            "openai/gpt-oss-120b",
            "openai/gpt-oss-safeguard-20b",
            "qwen/qwen3.8-27b"
        ])
        assert(AppState.defaultPostProcessingFallbackModel == "qwen/qwen3.8-27b")
        assert(AppState.defaultMeetingSummaryFallbackModel == "qwen/qwen3.8-27b")
        for model in ["qwen/qwen3.8-27b", "qwen3.8-27b", "qwen/qwen3.6-27b", "qwen3.6-27b"] {
            assert(ModelConfiguration.config(for: model).reasoningEffort == "none", model)
            assert(ModelConfiguration.config(for: model).includeReasoning == false, model)
            assert(ModelConfiguration.config(for: model).shouldStripThinkTags, model)
            assert(ModelConfiguration.capabilities(for: model).supports(.contextCapture), model)
        }
    }

    private static func testGroqQwen36SelectionsMoveToQwen38() {
        resetDefaults()
        let defaults = UserDefaults.standard
        for key in ["post_processing_model", "post_processing_fallback_model", "context_model", "meeting_summary_model", "meeting_summary_fallback_model"] {
            defaults.set(" Qwen3.6-27b ", forKey: key)
        }
        defaults.set(true, forKey: "meeting_summary_settings_initialized")
        for key in ["context_backend_choice", "post_processing_backend_choice", "meeting_summary_backend_choice"] {
            AIProcessingBackendChoiceStore.save(.cloud(modelID: "qwen/qwen3.6-27b"), defaults: defaults, key: key)
        }

        let appState = makeAppState()

        for key in ["post_processing_model", "post_processing_fallback_model", "context_model", "meeting_summary_model", "meeting_summary_fallback_model"] {
            assert(defaults.string(forKey: key) == "qwen/qwen3.8-27b", "\(key): \(defaults.string(forKey: key) ?? "nil")")
        }
        for key in ["context_backend_choice", "post_processing_backend_choice", "meeting_summary_backend_choice"] {
            assert(AIProcessingBackendChoiceStore.load(defaults: defaults, key: key, fallbackCloudModelID: "") == .cloud(modelID: "qwen/qwen3.8-27b"), key)
        }
        assert(appState.contextModel == "qwen/qwen3.8-27b")
        for key in ["post_processing_model", "post_processing_fallback_model", "meeting_summary_model", "meeting_summary_fallback_model", "post_processing_backend_choice", "meeting_summary_backend_choice", "meeting_summary_settings_initialized"] {
            defaults.removeObject(forKey: key)
        }
    }

    private static func testOtherProvidersKeepQwen36() {
        let suite = "app_state_transcription_test_groq_migration"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("qwen/qwen3.6-27b", forKey: "model")
        AIProcessingBackendChoiceStore.save(.cloud(modelID: "qwen/qwen3.6-27b"), defaults: defaults, key: "choice")
        AIProcessingBackendChoiceStore.save(.localAI(modelID: "qwen/qwen3.6-27b"), defaults: defaults, key: "local")

        for baseURL in ["https://api.example.com/openai/v1", "http://api.groq.com/openai/v1", "https://api.groq.com/v2"] {
            ModelConfiguration.migrateGroqSelection(key: "model", baseURL: baseURL, defaults: defaults)
            AIProcessingBackendChoiceStore.migrateGroqSelection(key: "choice", baseURL: baseURL, defaults: defaults)
        }
        assert(defaults.string(forKey: "model") == "qwen/qwen3.6-27b")
        assert(AIProcessingBackendChoiceStore.load(defaults: defaults, key: "choice", fallbackCloudModelID: "") == .cloud(modelID: "qwen/qwen3.6-27b"))

        // Local models are never renamed, even on Groq.
        AIProcessingBackendChoiceStore.migrateGroqSelection(key: "local", baseURL: "https://api.groq.com/openai/v1/", defaults: defaults)
        assert(AIProcessingBackendChoiceStore.load(defaults: defaults, key: "local", fallbackCloudModelID: "") == .localAI(modelID: "qwen/qwen3.6-27b"))
        // Other models on Groq stay as chosen.
        defaults.set("openai/gpt-oss-120b", forKey: "model")
        ModelConfiguration.migrateGroqSelection(key: "model", baseURL: "https://api.groq.com/openai/v1", defaults: defaults)
        assert(defaults.string(forKey: "model") == "openai/gpt-oss-120b")
    }

    private static func testGroqQwen36FallbackChoicesMoveToQwen38() {
        let suite = "app_state_transcription_test_groq_fallback_migration"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        AIProcessingFallbackChoiceStore.save(
            .init(choice: .cloud(modelID: "qwen/qwen3.6-27b"), isUserSelected: true),
            defaults: defaults,
            key: "cloud",
            userSelectedKey: "cloud_user_selected",
            cloudConsentKey: "cloud_consent"
        )
        AIProcessingFallbackChoiceStore.save(
            .init(choice: .none, isUserSelected: true),
            defaults: defaults,
            key: "none",
            userSelectedKey: "none_user_selected",
            cloudConsentKey: "none_consent"
        )

        for key in ["cloud", "none"] {
            AIProcessingBackendChoiceStore.migrateGroqSelection(
                key: key,
                baseURL: "https://api.groq.com/openai/v1",
                defaults: defaults
            )
        }

        func load(_ key: String) -> AIProcessingFallbackChoiceStore.Loaded {
            AIProcessingFallbackChoiceStore.load(
                defaults: defaults,
                key: key,
                userSelectedKey: "\(key)_user_selected",
                cloudConsentKey: "\(key)_consent",
                legacyModelKey: "unused",
                primary: .cloud(modelID: "primary/model"),
                defaultCloudModelID: "default/fallback"
            )
        }
        assert(load("cloud") == .init(choice: .cloud(modelID: "qwen/qwen3.8-27b"), isUserSelected: true))
        assert(load("none") == .init(choice: .none, isUserSelected: true))
    }

    private static func testGroqDroppedModelsMoveToQwen38() {
        let suite = "app_state_transcription_test_groq_dropped_models"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let groq = "https://api.groq.com/openai/v1"

        for model in [
            "llama-3.3-70b-versatile",
            "llama-3.1-8b-instant",
            "meta-llama/llama-4-scout-17b-16e-instruct",
            "qwen/qwen3-32b",
            "qwen3-32b"
        ] {
            defaults.set(model, forKey: "model")
            AIProcessingBackendChoiceStore.save(.cloud(modelID: model), defaults: defaults, key: "choice")
            // Without the one-time pass, Groq keeps them: it still serves them.
            ModelConfiguration.migrateGroqSelection(key: "model", baseURL: groq, defaults: defaults)
            assert(defaults.string(forKey: "model") == model, model)

            ModelConfiguration.migrateGroqSelection(key: "model", baseURL: groq, defaults: defaults, includingDroppedModels: true)
            AIProcessingBackendChoiceStore.migrateGroqSelection(key: "choice", baseURL: groq, defaults: defaults, includingDroppedModels: true)
            assert(defaults.string(forKey: "model") == "qwen/qwen3.8-27b", model)
            assert(AIProcessingBackendChoiceStore.load(defaults: defaults, key: "choice", fallbackCloudModelID: "") == .cloud(modelID: "qwen/qwen3.8-27b"), model)

            // Another provider keeps the model it was given.
            defaults.set(model, forKey: "model")
            ModelConfiguration.migrateGroqSelection(key: "model", baseURL: "https://api.example.com/openai/v1", defaults: defaults, includingDroppedModels: true)
            assert(defaults.string(forKey: "model") == model, model)
            AIProcessingBackendChoiceStore.save(.cloud(modelID: model), defaults: defaults, key: "choice")
            AIProcessingBackendChoiceStore.migrateGroqSelection(key: "choice", baseURL: "https://api.example.com/openai/v1", defaults: defaults, includingDroppedModels: true)
            assert(AIProcessingBackendChoiceStore.load(defaults: defaults, key: "choice", fallbackCloudModelID: "") == .cloud(modelID: model), model)
        }
    }

    private static func testGroqDroppedModelsMoveOnlyOnce() {
        let modelKeys = ["post_processing_model", "post_processing_fallback_model", "context_model", "meeting_summary_model", "meeting_summary_fallback_model"]
        let choiceKeys = ["post_processing_backend_choice", "context_backend_choice", "meeting_summary_backend_choice"]
        let defaults = UserDefaults.standard
        func cleanUp() {
            for key in modelKeys + choiceKeys + ["meeting_summary_settings_initialized"] {
                defaults.removeObject(forKey: key)
            }
        }
        func seed(_ model: String) {
            for key in modelKeys { defaults.set(model, forKey: key) }
            defaults.set(true, forKey: "meeting_summary_settings_initialized")
            for key in choiceKeys {
                AIProcessingBackendChoiceStore.save(.cloud(modelID: model), defaults: defaults, key: key)
            }
        }
        func assertAll(_ model: String, _ message: String) {
            for key in modelKeys {
                assert(defaults.string(forKey: key) == model, "\(message) \(key): \(defaults.string(forKey: key) ?? "nil")")
            }
            for key in choiceKeys {
                assert(AIProcessingBackendChoiceStore.load(defaults: defaults, key: key, fallbackCloudModelID: "") == .cloud(modelID: model), "\(message) \(key)")
            }
        }
        defer { cleanUp() }

        // First launch on Groq: every saved selection moves.
        resetDefaults()
        seed("llama-3.1-8b-instant")
        _ = makeAppState()
        assertAll("qwen/qwen3.8-27b", "first launch")
        assert(defaults.bool(forKey: "groq_dropped_models_migrated"))

        // Chosen again afterwards, it stays; Qwen 3.6 still moves every launch.
        seed("llama-3.1-8b-instant")
        _ = makeAppState()
        assertAll("llama-3.1-8b-instant", "second launch")
        seed("qwen/qwen3.6-27b")
        _ = makeAppState()
        assertAll("qwen/qwen3.8-27b", "retired model")

        // First launch on another provider: nothing moves, and switching to
        // Groq later doesn't move a model chosen there.
        cleanUp()
        resetDefaults()
        let credentials = CredentialStore(layout: credentialStorageLayout)
        try! credentials.save("https://api.example.com/openai/v1", account: "api_base_url")
        seed("llama-3.1-8b-instant")
        _ = makeAppState()
        assertAll("llama-3.1-8b-instant", "other provider")
        assert(defaults.bool(forKey: "groq_dropped_models_migrated"))
        try! credentials.save("https://api.groq.com/openai/v1", account: "api_base_url")
        _ = makeAppState()
        assertAll("llama-3.1-8b-instant", "switched to Groq")
        resetCredentialStore()
    }

    private static func testQwen36ContextReasoningIsStripped() {
        let output = """
        <think>Hidden reasoning must not reach the context summary.</think>
        The user is replying to an email about a launch. They likely intend to confirm the next steps. This sentence should be dropped.
        """

        let summary = AppContextService.activitySummary(from: output, model: "qwen/qwen3.6-27b")

        assert(summary == "The user is replying to an email about a launch. They likely intend to confirm the next steps.")
    }

    private static func testContextSummaryPreservesNonReasoningModelOutput() {
        let output = "<think>Visible for this model.</think> The user is writing a status update."

        let summary = AppContextService.activitySummary(
            from: output,
            model: "meta-llama/llama-4-scout-17b-16e-instruct"
        )

        assert(summary == output)
    }

    private static func testContextModelDefaultsToQwen38() {
        resetDefaults()
        let appState = makeAppState()

        assert(AppState.defaultContextModel == "qwen/qwen3.8-27b")
        assert(appState.contextModel == "qwen/qwen3.8-27b")
    }

    private static func testDeprecatedDefaultContextModelMigratesToQwen38() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set("meta-llama/llama-4-scout-17b-16e-instruct", forKey: "context_model")

        let appState = makeAppState()

        assert(appState.contextModel == "qwen/qwen3.8-27b")
        assert(defaults.string(forKey: "context_model") == "qwen/qwen3.8-27b")
    }

    private static func testCustomContextModelIsPreserved() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set("custom/context-model", forKey: "context_model")

        let appState = makeAppState()

        assert(appState.contextModel == "custom/context-model")
    }

    private static func testLLMTransportTimeoutNormalization() {
        assert(LLMAPITransport.timeout(for: 45) == 45)
        assert(LLMAPITransport.timeout(for: 0) == 60)
        assert(LLMAPITransport.timeout(for: -1) == 60)
        assert(LLMAPITransport.timeout(for: .infinity) == 60)
        assert(LLMAPITransport.timeout(for: .nan) == 60)
    }

    private static func testPostProcessingCooldownDispositionDefaultsToProcessed() {
        let result = PostProcessingResult(transcript: "processed", prompt: "prompt")

        assert(!result.skippedDueToCooldown)
    }

    private static func testPostProcessingCooldownDispositionCanBeMarkedSkipped() {
        let result = PostProcessingResult(
            transcript: "raw",
            prompt: "",
            skippedDueToCooldown: true
        )

        assert(result.skippedDueToCooldown)
    }

    /// #528: the MCP server is off until the user allows AI tools, for
    /// existing installs too, and the switch is remembered.
    private static func testMCPServerStartsOffAndRemembersTheSwitch() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "mcp_server_enabled")
        defaults.set(true, forKey: "hasCompletedSetup")
        precondition(!makeAppState().isMCPServerEnabled)

        let appState = makeAppState()
        appState.isMCPServerEnabled = true
        precondition(defaults.bool(forKey: "mcp_server_enabled"))
        precondition(makeAppState().isMCPServerEnabled)
        precondition(makeAppState().mcpServerStatus == .off)
        defaults.removeObject(forKey: "mcp_server_enabled")
    }

    /// #518: the note browser is always on. An old opt-out is turned on
    /// once, so an older build after a downgrade keeps it on; a missing
    /// value stays missing.
    private static func testOldNoteBrowserOptOutIsTurnedOn() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: "note_browser_enabled")
        _ = makeAppState()
        precondition(defaults.object(forKey: "note_browser_enabled") as? Bool == true)

        resetDefaults()
        _ = makeAppState()
        precondition(defaults.object(forKey: "note_browser_enabled") == nil)
    }

    private static func testExistingInstallMigratesMissingTranscriptionPreferenceOn() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "hasCompletedSetup")
        defaults.removeObject(forKey: "transcription_enabled")

        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            precondition(appState.transcriptionEnabled)
        }
        precondition(defaults.object(forKey: "transcription_enabled") != nil)
        precondition(defaults.bool(forKey: "transcription_enabled"))
    }

    private static func testStoredTranscriptionPreferenceIsPreserved() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "hasCompletedSetup")
        defaults.set(false, forKey: "transcription_enabled")

        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            precondition(!appState.transcriptionEnabled)
            appState.transcriptionEnabled = true
        }
        precondition(defaults.bool(forKey: "transcription_enabled"))
    }

    private static func testRecordOnlyDoesNotRequireAccessibility() async {
        resetDefaults()
        let appState = await MainActor.run { makeAppState() }
        await MainActor.run {
            appState.disableAutoPaste = false
            appState.isCommandModeEnabled = true
            appState.transcriptionEnabled = false
            precondition(!appState.requiresAccessibility)

            appState.transcriptionEnabled = true
            precondition(appState.requiresAccessibility)
        }
    }

    private static func testTranscriptionOffPreservesRememberedBackend() async {
        resetDefaults()
        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            appState.apiKey = "global-key"
            appState.setNoteBrowserTranscriptionChoice(.apiStandard(modelID: "remembered-model"))
            appState.transcriptionEnabled = false
            appState.apiKey = ""

            precondition(!appState.transcriptionEnabled)
            precondition(appState.currentNoteBrowserTranscriptionChoice == .apiStandard(modelID: "remembered-model"))
        }
    }

    private static func testTranscriptionOnPreservesRememberedBackendReadiness() async {
        resetDefaults()
        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            appState.apiKey = "global-key"
            appState.setNoteBrowserTranscriptionChoice(.apiStandard(modelID: "remembered-model"))
            appState.transcriptionEnabled = false
            appState.apiKey = ""
            appState.transcriptionEnabled = true

            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)
            precondition(
                !appState.isNoteBrowserTranscriptionChoiceReady(
                    appState.currentNoteBrowserTranscriptionChoice
                )
            )
        }
    }

    private static func testNoteBrowserSelectionControlsTranscriptionWithoutForgettingModel() async {
        resetDefaults()
        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            appState.apiKey = "configured-key"
            let choice = TranscriptionBackendChoice.apiStandard(
                modelID: "remembered-model"
            )
            appState.setNoteBrowserTranscriptionSelection(choice)
            precondition(appState.transcriptionEnabled)
            precondition(appState.currentNoteBrowserTranscriptionChoice == choice)

            appState.setNoteBrowserTranscriptionSelection(nil)
            precondition(!appState.transcriptionEnabled)
            precondition(appState.currentNoteBrowserTranscriptionChoice == choice)
        }
    }

    private static func testNoteBrowserSelectionRejectsUnreadyChoice() async {
        resetDefaults()
        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            appState.transcriptionEnabled = false
            let originalChoice = appState.currentNoteBrowserTranscriptionChoice

            appState.setNoteBrowserTranscriptionSelection(
                .apiStandard(modelID: "missing-key-model")
            )

            precondition(!appState.transcriptionEnabled)
            precondition(appState.currentNoteBrowserTranscriptionChoice == originalChoice)
        }
    }

    private static func testSettingsTranscriptionToggleRequiresReadyRememberedChoice() async {
        resetDefaults()
        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            appState.selectedMicrophoneID =
                AudioInputDevice.systemDefaultAndSystemAudioID
            appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "remembered-model")
            )
            appState.transcriptionEnabled = false

            appState.setSettingsTranscriptionEnabled(true)

            precondition(!appState.transcriptionEnabled)
            precondition(
                appState.currentNoteBrowserTranscriptionChoice
                    == .apiStandard(modelID: "remembered-model")
            )

            appState.apiKey = "configured-key"
            appState.setSettingsTranscriptionEnabled(true)
            precondition(appState.transcriptionEnabled)

            appState.setSettingsTranscriptionEnabled(false)
            precondition(!appState.transcriptionEnabled)
        }
    }

    private static func testSettingsDraftPreservesPreviousReadyTranscriptionChoice() async {
        resetDefaults()
        var dependencies = transcriptionTestDependencies(status: { _ in .ready })
        let appState = await MainActor.run { makeAppState(dependencies: dependencies) }

        await MainActor.run {
            let previousChoice = TranscriptionBackendChoice.nativeWhisper(
                modelID: NativeWhisperModelCatalog.recommended.id
            )
            appState.setNoteBrowserTranscriptionChoice(previousChoice)
            appState.transcriptionEnabled = true

            appState.commitModelSettingsDrafts(
                transcriptionEnabled: true,
                transcriptionChoice: .apiStandard(modelID: "missing-key-model"),
                postProcessingEnabled: false,
                postProcessingChoice: appState.postProcessingBackendChoice,
                contextEnabled: false,
                contextChoice: appState.contextBackendChoice,
                meetingSummaryEnabled: !appState.disableMeetingSummary,
                meetingSummaryChoice: appState.meetingSummaryBackendChoice
            )

            precondition(appState.transcriptionEnabled)
            precondition(appState.currentNoteBrowserTranscriptionChoice == previousChoice)
        }
    }

    private static func testSettingsDismissalTurnsOffTranscriptionWithoutReadyModel() async {
        resetDefaults()
        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            appState.selectedMicrophoneID =
                AudioInputDevice.systemDefaultAndSystemAudioID
            appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "remembered-model")
            )
            appState.transcriptionEnabled = true

            appState.reconcileModelSelectionsAfterSettingsDismissal()

            precondition(!appState.transcriptionEnabled)
            precondition(
                appState.currentNoteBrowserTranscriptionChoice
                    == .apiStandard(modelID: "remembered-model")
            )
        }
    }

    private static func testSettingsDismissalFallsBackToReadyTranscriptionModel() async {
        resetDefaults()
        var dependencies = transcriptionTestDependencies(status: { _ in .ready })
        let appState = await MainActor.run { makeAppState(dependencies: dependencies) }

        await MainActor.run {
            appState.selectedMicrophoneID =
                AudioInputDevice.systemDefaultAndSystemAudioID
            appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "remembered-model")
            )
            appState.transcriptionEnabled = true

            appState.reconcileModelSelectionsAfterSettingsDismissal()

            precondition(appState.transcriptionEnabled)
            precondition(
                appState.currentNoteBrowserTranscriptionChoice
                    == .nativeWhisper(
                        modelID: NativeWhisperModelCatalog.recommended.id
                    )
            )
        }
    }

    private static func testFreshInstallSeedsNewHiddenDefaultsOnce() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: "hasCompletedSetup")
        defaults.removeObject(forKey: "first_install_defaults_version")

        _ = await MainActor.run { makeAppState() }

        precondition(defaults.bool(forKey: "disable_auto_paste"))
        precondition(defaults.string(forKey: "transcription_language") == "auto")
        precondition(defaults.string(forKey: "recording_overlay_layout") == "notchSides")
        precondition(defaults.string(forKey: "overlay_waveform_display_mode") == "hoverTime")
        precondition(!defaults.bool(forKey: "press_enter_voice_command_enabled"))
        precondition(defaults.integer(forKey: "first_install_defaults_version") == 1)
    }

    private static func testCompletedInstallKeepsLegacyFallbacksWhenKeysAreMissing() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "hasCompletedSetup")
        defaults.removeObject(forKey: "first_install_defaults_version")

        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            precondition(!appState.disableAutoPaste)
            precondition(appState.transcriptionLanguage.code == "ko")
            precondition(appState.recordingOverlayLayout == .centered)
            precondition(appState.overlayWaveformDisplayMode == .waveformOnly)
            precondition(appState.isPressEnterVoiceCommandEnabled)
        }
        precondition(defaults.integer(forKey: "first_install_defaults_version") == 1)
    }

    private static func testStoredUserDefaultsBeatFirstInstallSeed() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: "hasCompletedSetup")
        defaults.set(false, forKey: "disable_auto_paste")
        defaults.set("en", forKey: "transcription_language")
        defaults.set("centered", forKey: "recording_overlay_layout")
        defaults.set("timeOnly", forKey: "overlay_waveform_display_mode")
        defaults.set(true, forKey: "press_enter_voice_command_enabled")

        let appState = await MainActor.run { makeAppState() }

        await MainActor.run {
            precondition(!appState.disableAutoPaste)
            precondition(appState.transcriptionLanguage.code == "en")
            precondition(appState.recordingOverlayLayout == .centered)
            precondition(appState.overlayWaveformDisplayMode == .timeOnly)
            precondition(appState.isPressEnterVoiceCommandEnabled)
        }
    }

    private static func testPreserveExactWordingIsRemovedFromSettingsAndPipeline() throws {
        let settings = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        let appState = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let postProcessing = try String(contentsOfFile: "Sources/PostProcessingService.swift", encoding: .utf8)

        for obsoleteReference in [
            "Preserve Exact Wording",
            "preserveExactWording",
            "preserve_exact_wording"
        ] {
            precondition(!settings.contains(obsoleteReference), "Settings still contains \(obsoleteReference)")
            precondition(!appState.contains(obsoleteReference), "AppState still contains \(obsoleteReference)")
        }
        precondition(!postProcessing.contains("translateVerbatim"))
        precondition(!postProcessing.contains("verbatimTranslationSystemPrompt"))
    }

    private static func testLegacyMlxWhisperOptionsDefaultToOff() {
        resetDefaults()
        let appState = makeAppState()

        assert(appState.showLegacyMlxWhisperOptions == false)
        assert(appState.useLegacyMlxWhisper == false)
    }

    private static func testLegacyMlxWhisperOptionsPersistIndependentlyFromEngine() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "show_legacy_mlx_whisper_options")
        defaults.set(false, forKey: "use_legacy_mlx_whisper")

        let appState = makeAppState()

        assert(appState.showLegacyMlxWhisperOptions == true)
        assert(appState.useLegacyMlxWhisper == false)

        appState.showLegacyMlxWhisperOptions = false

        assert(defaults.bool(forKey: "show_legacy_mlx_whisper_options") == false)
    }

    private static func testLegacyMlxWhisperOptionsFallBackToLegacyEnginePreference() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "use_legacy_mlx_whisper")

        let appState = makeAppState()

        assert(appState.useLegacyMlxWhisper == true)
        assert(appState.showLegacyMlxWhisperOptions == true)
        assert(defaults.bool(forKey: "show_legacy_mlx_whisper_options") == true)
    }

    private static func testLegacyMlxWhisperOptionsStayVisibleWhenEngineIsTurnedOff() {
        resetDefaults()
        let appState = makeAppState()
        appState.showLegacyMlxWhisperOptions = true
        appState.useLegacyMlxWhisper = true

        appState.useLegacyMlxWhisper = false

        assert(appState.showLegacyMlxWhisperOptions == true)
        assert(appState.useLegacyMlxWhisper == false)
    }

    private static func testPermissionStatusUpdateSkipsUnchangedValues() {
        resetDefaults()
        let appState = makeAppState()
        appState.updatePermissionStatus(accessibility: true, screenRecording: true)

        var changeCount = 0
        let cancellable = appState.objectWillChange.sink { _ in
            changeCount += 1
        }

        appState.updatePermissionStatus(accessibility: true, screenRecording: true)
        cancellable.cancel()

        assert(changeCount == 0, "Expected unchanged permission status to skip publishing, got \(changeCount) updates")
    }

    private static func testRecordingOverlayLayoutPersistsWithoutCompactOverlayBoolean() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "recording_overlay_layout")
        defaults.removeObject(forKey: "use_compact_overlay")

        let appState = makeAppState()
        appState.recordingOverlayLayout = .notchSides

        assert(defaults.string(forKey: "recording_overlay_layout") == "notchSides")
        assert(defaults.object(forKey: "use_compact_overlay") == nil)
    }

    private static func testRecordingCancelShortcutDefaultsToEscape() {
        resetDefaults()
        UserDefaults.standard.removeObject(forKey: "recording_cancel_shortcut")

        let appState = makeAppState()

        assert(appState.recordingCancelShortcut == .defaultRecordingCancel)
    }

    private static func testRecordingCancelShortcutPersistsDisabled() {
        resetDefaults()
        var appState = makeAppState()
        let validation = appState.setRecordingCancelShortcut(.disabled)
        assert(validation == nil)

        appState = makeAppState()

        assert(appState.recordingCancelShortcut == .disabled)
    }

    private static func testRecordingCancelShortcutPersistsCustomShortcut() {
        resetDefaults()
        let custom = ShortcutBinding(
            keyCode: 47,
            keyDisplay: ".",
            modifiers: .command,
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: [55]
        )
        var appState = makeAppState()
        let validation = appState.setRecordingCancelShortcut(custom)
        assert(validation == nil)

        appState = makeAppState()

        assert(appState.recordingCancelShortcut == custom)
        assert(appState.savedRecordingCancelCustomShortcut == custom)
    }

    private static func testRecordingCancelShortcutDisablesDefaultWhenStoredHoldUsesEscape() {
        resetDefaults()
        let defaults = UserDefaults.standard
        let escHold = ShortcutBinding.defaultRecordingCancel
        defaults.set(try! JSONEncoder().encode(escHold), forKey: "hold_shortcut")
        defaults.removeObject(forKey: "recording_cancel_shortcut")

        let appState = makeAppState()
        let storedCancel = try! JSONDecoder().decode(
            ShortcutBinding.self,
            from: defaults.data(forKey: "recording_cancel_shortcut")!
        )

        assert(appState.holdShortcut == escHold)
        assert(appState.recordingCancelShortcut == .disabled)
        assert(storedCancel == .disabled)
    }

    private static func testRecordingCancelShortcutRejectsHoldConflict() {
        resetDefaults()
        let appState = makeAppState()

        let validation = appState.setRecordingCancelShortcut(appState.holdShortcut)

        assert(validation == "Cancel shortcut must be distinct from dictation shortcuts.")
        assert(appState.recordingCancelShortcut == .defaultRecordingCancel)
    }

    private static func testRecordingCancelShortcutRejectsPasteAgainConflict() {
        resetDefaults()
        let appState = makeAppState()
        let f5 = ShortcutPreset.f5.binding

        assert(appState.setShortcut(f5, for: .copyAgain) == nil)
        let validation = appState.setRecordingCancelShortcut(f5)

        assert(validation == "Cancel shortcut must be distinct from Paste Again.")
        assert(appState.recordingCancelShortcut == .defaultRecordingCancel)
    }

    private static func testPasteAgainShortcutRejectsRecordingCancelConflict() {
        resetDefaults()
        let appState = makeAppState()

        let validation = appState.setShortcut(.defaultRecordingCancel, for: .copyAgain)

        assert(validation == "Paste Again cannot share a shortcut with Cancel Recording.")
        assert(appState.copyAgainShortcut == .disabled)
    }

    private static func testPasteAgainShortcutReportsManualModifierCollision() {
        resetDefaults()
        let appState = makeAppState()
        _ = appState.setCommandModeEnabled(true)
        _ = appState.setCommandModeStyle(.manual)
        _ = appState.setCommandModeManualModifier(.option)

        let validation = appState.setShortcut(ShortcutPreset.rightOption.binding, for: .copyAgain)

        assert(validation == "That modifier is already the Paste Again shortcut.")
        assert(appState.copyAgainShortcut == .disabled)
    }

    private static func testHoldShortcutRejectsCancelConflict() {
        resetDefaults()
        let appState = makeAppState()

        let validation = appState.setShortcut(.defaultRecordingCancel, for: .hold)

        assert(validation == "Dictation shortcuts must be distinct from the cancel shortcut.")
        assert(appState.holdShortcut == .defaultHold)
    }

    private static func testHoldShortcutRejectsMoreSpecificCancelOverlap() {
        resetDefaults()
        let appState = makeAppState()
        let commandEsc = ShortcutBinding(
            keyCode: 53,
            keyDisplay: "Esc",
            modifiers: .command,
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: [55]
        )

        let validation = appState.setShortcut(commandEsc, for: .hold)

        assert(validation == "Dictation shortcuts must be distinct from the cancel shortcut.")
        assert(appState.holdShortcut == .defaultHold)
    }

    private static func testRecordingCancelShortcutRejectsModifierOnlyOverlapWithKeyCombo() {
        resetDefaults()
        let appState = makeAppState()
        let commandOnly = ShortcutBinding(
            keyCode: 55,
            keyDisplay: "Command",
            modifiers: [],
            kind: .modifierKey,
            preset: nil,
            exactModifierKeyCodes: [55]
        )
        let commandA = ShortcutBinding(
            keyCode: 0,
            keyDisplay: "A",
            modifiers: .command,
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: [55]
        )

        assert(appState.setRecordingCancelShortcut(.disabled) == nil)
        assert(appState.setShortcut(commandA, for: .hold) == nil)

        let validation = appState.setRecordingCancelShortcut(commandOnly)

        assert(validation == "Cancel shortcut must be distinct from dictation shortcuts.")
        assert(appState.recordingCancelShortcut == .disabled)
    }

    private static func testRecordingCancelShortcutRejectsMoreSpecificHoldOverlap() {
        resetDefaults()
        let appState = makeAppState()
        let commandEsc = ShortcutBinding(
            keyCode: 53,
            keyDisplay: "Esc",
            modifiers: .command,
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: [55]
        )
        assert(appState.setRecordingCancelShortcut(.disabled) == nil)
        assert(appState.setShortcut(commandEsc, for: .hold) == nil)

        let validation = appState.setRecordingCancelShortcut(.defaultRecordingCancel)

        assert(validation == "Cancel shortcut must be distinct from dictation shortcuts.")
        assert(appState.recordingCancelShortcut != .defaultRecordingCancel)
    }

    private static func testRecordingCancelShortcutRejectsManualModifierRuntimeOverlap() {
        resetDefaults()
        let appState = makeAppState()
        _ = appState.setCommandModeEnabled(true)
        _ = appState.setCommandModeStyle(.manual)
        _ = appState.setCommandModeManualModifier(.option)
        let commandEsc = ShortcutBinding(
            keyCode: 53,
            keyDisplay: "Esc",
            modifiers: .command,
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: [55]
        )
        let commandOptionEsc = ShortcutBinding(
            keyCode: 53,
            keyDisplay: "Esc",
            modifiers: [.command, .option],
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: [55, 58]
        )

        assert(appState.setRecordingCancelShortcut(.disabled) == nil)
        assert(appState.setShortcut(commandEsc, for: .hold) == nil)

        let validation = appState.setRecordingCancelShortcut(commandOptionEsc)

        assert(validation == "Cancel shortcut must be distinct from dictation shortcuts.")
        assert(appState.recordingCancelShortcut == .disabled)
    }

    private static func testCommandModeManualModifierReportsCancelOverlap() {
        resetDefaults()
        let appState = makeAppState()
        let commandEsc = ShortcutBinding(
            keyCode: 53,
            keyDisplay: "Esc",
            modifiers: .command,
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: [55]
        )
        let commandOptionEsc = ShortcutBinding(
            keyCode: 53,
            keyDisplay: "Esc",
            modifiers: [.command, .option],
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: [55, 58]
        )

        assert(appState.setRecordingCancelShortcut(.disabled) == nil)
        assert(appState.setShortcut(commandEsc, for: .hold) == nil)
        assert(appState.setRecordingCancelShortcut(commandOptionEsc) == nil)
        _ = appState.setCommandModeEnabled(true)

        let validation = appState.setCommandModeStyle(.manual)

        assert(validation == "Cancel shortcut must be distinct from dictation shortcuts.")
        assert(appState.commandModeManualModifierValidationMessage == "Cancel shortcut must be distinct from dictation shortcuts.")
    }

    private static func testStoppedTranscriptionCompletionSummaryTrimsFinalTranscript() {
        let summary = StoppedTranscriptionCompletionSummary(
            rawTranscript: "raw transcript",
            finalTranscript: "  final transcript\n",
            prompt: "prompt",
            processingStatus: "Post-processing succeeded",
            shouldPressEnterAfterPaste: false
        )

        precondition(summary.rawTranscript == "raw transcript")
        precondition(summary.finalTranscript == "final transcript")
        precondition(summary.prompt == "prompt")
        precondition(summary.processingStatus == "Post-processing succeeded")
        precondition(!summary.shouldPressEnterAfterPaste)
    }

    // #550: a raw-transcript fallback still pasted text, so the overlay ends
    // the same way as a cleaned-up dictation, never with a failure mark.
    private static func testStoppedTranscriptionRawFallbackEndsAsDone() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let overlay = try String(contentsOfFile: "Sources/RecordingOverlay.swift", encoding: .utf8)
        let foregroundUI = sourceBlock(
            in: source,
            from: "private func updateForegroundUIForStoppedTranscriptionCompletion(",
            to: "\n    @MainActor\n    private func finishTranscriptionJob(_ id: UUID, overlayID: UUID)"
        )
        precondition(!foregroundUI.contains("aiProcessingOutcome"))
        precondition(foregroundUI.contains("OverlayAccessibilityAnnouncer.announce(.done)"))
        precondition(!overlay.contains("FailureIndicatorView"))
        precondition(!overlay.contains("Recording failed"))
    }

    // #556, #557: a recording started inside the app (no shortcut) doesn't
    // read the front app's selection, so it can't become Edit Mode, and its
    // transcript isn't pasted, copied, or followed by Enter when it stops.
    private static func testInAppRecordingNeitherReadsTheSelectionNorPastes() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let start = sourceBlock(
            in: source,
            from: "private func startRecording(\n        triggerMode: RecordingTriggerMode,",
            to: "\n        let t0 = CFAbsoluteTimeGetCurrent()"
        )
        precondition(start.contains("activeRecordingStartSource = RecordingStartSource(shortcut: shortcut)"))
        let prepare = sourceBlock(
            in: source,
            from: "private func prepareRecordingStart(",
            to: "\n    static func currentSpeechRecognitionAuthorizationStatus()"
        )
        precondition(prepare.contains("if !readsSelection {\n            resolvedSelectionSnapshot = Self.inAppStartSelectionSnapshot"))
        precondition(prepare.contains("} else {\n            sessionIntent = .dictation\n        }"))
        precondition(prepare.contains("if readsSelection {\n            sessionIntent = resolveSessionIntent("))
        let snapshotRead = prepare.range(of: "}.value\n        }")!.upperBound
        let cancellationCheck = prepare.range(of: "guard !Task.isCancelled else { return false }")!.lowerBound
        let intentWrite = prepare.range(of: "currentSessionIntent = resolvedIntent")!.lowerBound
        precondition(snapshotRead <= cancellationCheck && cancellationCheck < intentWrite)
        let microphonePrompt = sourceBlock(
            in: source,
            from: "prepareForMicrophonePermissionPrompt(\n                startRequestID: startRequestID,",
            to: "AVCaptureDevice.requestAccess(for: .audio)"
        )
        precondition(microphonePrompt.contains(": Self.inAppStartSelectionSnapshot"))
        let stop = sourceBlock(
            in: source,
            from: "private func stopAndTranscribe() {",
            to: "\n        let liveNoteID = currentRecordingLiveNoteID"
        )
        precondition(stop.contains("if !activeRecordingStartSource.deliversTranscriptToCursor {\n            inAppRecordingJobIDs.insert(jobID)"))
        let stoppedRecording = sourceBlock(
            in: source,
            from: "private func runSuccessfulStoppedTranscriptionCompletionPipeline(",
            to: "\n    @MainActor\n    private func updateForegroundUIForStoppedTranscriptionCompletion"
        )
        precondition(stoppedRecording.contains("let deliversToCursor = !inAppRecordingJobIDs.contains(jobID)"))
        precondition(stoppedRecording.contains("deliversToCursor: deliversToCursor"))
        let foregroundUI = sourceBlock(
            in: source,
            from: "private func updateForegroundUIForStoppedTranscriptionCompletion(",
            to: "\n    @MainActor\n    private func finishTranscriptionJob(_ id: UUID, overlayID: UUID)"
        )
        let guardIndex = foregroundUI.range(of: "guard deliversToCursor else {")!.lowerBound
        let pasteIndex = foregroundUI.range(of: "writeTranscriptToPasteboard(")!.lowerBound
        let insertIndex = foregroundUI.range(of: "insertTranscriptWhenShortcutReleased(")!.lowerBound
        precondition(guardIndex < pasteIndex && guardIndex < insertIndex)
        precondition(foregroundUI.contains("let pressesEnter = completion.shouldPressEnterAfterPaste && deliversToCursor"))
    }

    private static func testStoppedTranscriptionCompletionSummaryKeepsEmptyTranscriptEmpty() {
        let summary = StoppedTranscriptionCompletionSummary(
            rawTranscript: "",
            finalTranscript: "  \n",
            prompt: "",
            processingStatus: "Skipped macros and post-processing for empty raw transcript",
            shouldPressEnterAfterPaste: true
        )

        precondition(summary.finalTranscript.isEmpty)
        precondition(summary.shouldPressEnterAfterPaste)
    }

    private static func testTimeoutFailureReasonOverridesCommandFallback() {
        let timeoutReason = AppState.aiProcessingFailureReason(
            for: PostProcessingError.requestTimedOut(20),
            fallback: "command-transform-failed"
        )
        let genericReason = AppState.aiProcessingFailureReason(
            for: URLError(.cannotConnectToHost),
            fallback: "command-transform-failed"
        )

        precondition(timeoutReason == "request-timed-out")
        precondition(genericReason == "command-transform-failed")
    }

    private static func testAppStateCreatedTranscriptionServicesPassLegacyMlxWhisperToggle() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let importBody = sourceBlock(
            in: source,
            from: "func importAudioFile(_ fileURL: URL, mode: NoteBrowserTranscriptionMode)",
            to: "\n    @MainActor\n    func retryTranscription"
        )
        let retryRequest = sourceBlock(
            in: source,
            from: "private func transcriptionRetryWorkflowRequest(",
            to: "\n    @MainActor\n    private func transcriptionRetryWorkflowRuntime"
        )
        let stoppedRecordingBody = sourceBlock(
            in: source,
            from: "let capturedUseLocalTranscription = useLocalTranscription",
            to: "\n    @MainActor\n    private func createLiveNote"
        )

        precondition(source.contains("let useLegacyMlxWhisper: Bool"))
        precondition(source.contains("useLegacyMlxWhisper: useLegacyMlxWhisper,"))
        precondition(importBody.contains("func importAudioFile(_ fileURL: URL, choice: TranscriptionBackendChoice)"))
        precondition(importBody.contains("transcriptionConfiguration: audioImportConfiguration(for: choice)"))
        precondition(importBody.contains("let transcriptionService = try configuration.makeTranscriptionService("))
        precondition(importBody.contains("cloudExecutionContext: cloudExecutionContext"))
        precondition(source.contains("self.useLegacyMlxWhisper = transcriptionConfiguration.useLegacyMlxWhisper"))
        precondition(
            retryRequest.contains(
                "useLegacyMlxWhisper: configuration.useLegacyMlxWhisper"
            )
        )
        precondition(
            retryRequest.contains(
                "nativeWhisperExecution: nativeWhisperExecutionSnapshot("
            )
        )
        precondition(stoppedRecordingBody.contains("let capturedUseLegacyMlxWhisper = useLegacyMlxWhisper"))
        precondition(stoppedRecordingBody.contains("useLegacyMlxWhisper: capturedUseLegacyMlxWhisper,"))
        guard let capture = stoppedRecordingBody.range(
            of: "let capturedNativeWhisperExecution = nativeWhisperExecutionSnapshot("
        ), let task = stoppedRecordingBody.range(
            of: "let task = Task { [weak self] in"
        ) else {
            preconditionFailure("Expected stopped Native Whisper execution capture")
        }
        precondition(capture.lowerBound < task.lowerBound)
        precondition(
            stoppedRecordingBody.contains(
                "nativeWhisperExecution: capturedNativeWhisperExecution,"
            )
        )
        precondition(
            !stoppedRecordingBody.contains(
                "capturedNativeWhisperExecution ?? .live()"
            )
        )
    }

    // Retry never re-captures context; it reuses the note's stored
    // contextSummary, gated by the CURRENT context-capture toggle and by
    // whether the stored summary is actually usable (old notes may still
    // carry the stop-time placeholder sentence).
    private static func testRetryRequestGatesStoredContextByCurrentToggleAndUsability() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        // Transcription retry and post-processing retry share this restore step.
        let requestBody = sourceBlock(
            in: source,
            from: "private func restoredRetryInputs(",
            to: "func retryPostProcessing(item: PipelineHistoryItem)"
        )
        precondition(source.contains("let restored = restoredRetryInputs(for: item)"))

        precondition(
            requestBody.contains("disableContextCapture"),
            "retry gates stored context injection by the current context toggle"
        )
        precondition(
            requestBody.contains("Self.isPlaceholderContextSummary(item.contextSummary)"),
            "retry treats a placeholder/empty stored summary as unusable"
        )
        precondition(
            requestBody.contains("QuillUserIssueRecord(code: .contextUnavailable)"),
            "retry attaches the context-unavailable warning when stored context is enabled but unusable"
        )
        guard let restoredContextRange = requestBody.range(
            of: "let restoredContext = AppContext("
        ) else {
            preconditionFailure("Expected restoredContext construction in Retry request")
        }
        guard let restoredContextEnd = requestBody.range(
            of: "let restoredIntent =",
            range: restoredContextRange.upperBound..<requestBody.endIndex
        ) else {
            preconditionFailure("Expected restoredContext to precede restoredIntent")
        }
        let restoredContextBody = String(
            requestBody[restoredContextRange.lowerBound..<restoredContextEnd.lowerBound]
        )
        precondition(
            restoredContextBody.contains("userIssueRecord:"),
            "restoredContext threads a userIssueRecord for the warning banner"
        )

        let processingBody = sourceBlock(
            in: source,
            from: "private static func processRetryTranscription(",
            to: "\n    func updatePermissionStatus"
        )
        guard let postProcessingIssueRange = processingBody.range(
            of: "result.userIssueRecord?.persistedStatus"
        ), let contextIssueRange = processingBody.range(
            of: "context.userIssueRecord?.persistedStatus",
            range: postProcessingIssueRange.upperBound..<processingBody.endIndex
        ), let normalStatusRange = processingBody.range(
            of: "statusMessage(",
            range: contextIssueRange.upperBound..<processingBody.endIndex
        ) else {
            preconditionFailure("Expected retry status fallback chain: post-processing issue, then context issue, then normal status")
        }
        precondition(postProcessingIssueRange.lowerBound < contextIssueRange.lowerBound)
        precondition(contextIssueRange.lowerBound < normalStatusRange.lowerBound)
    }

    private static func testAppStateCapturesNativeWhisperExecutionBeforeImportAndRetryTasks()
        throws {
        let source = try String(
            contentsOfFile: "Sources/AppState.swift",
            encoding: .utf8
        )
        let importBody = sourceBlock(
            in: source,
            from: "func importAudioFile(_ fileURL: URL, choice:",
            to: "\n    @MainActor\n    func retryTranscription"
        )
        let retryRequest = sourceBlock(
            in: source,
            from: "private func transcriptionRetryWorkflowRequest(",
            to: "\n    @MainActor\n    private func transcriptionRetryWorkflowRuntime"
        )

        guard let importCapture = importBody.range(
            of: "nativeWhisperExecution: nativeWhisperExecutionSnapshot(for: choice)"
        ), let importTask = importBody.range(of: "Task { [weak self] in") else {
            preconditionFailure("Expected Native Whisper import capture before Task")
        }
        precondition(importCapture.lowerBound < importTask.lowerBound)
        precondition(
            retryRequest.contains(
                "nativeWhisperExecution: nativeWhisperExecutionSnapshot("
            )
        )
    }

    private static func testNoteBrowserTranscriptionMenuUsesFlatNativeCheckedItems() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let menu = sourceBlock(
            in: source,
            from: "private var transcriptionModelMenu: some View {",
            to: "/// \"3 selected\", shown beside Select All in selection mode."
        )
        let catcher = sourceBlock(
            in: source,
            from: "private struct TranscriptionMenuCatcher: NSViewRepresentable {",
            to: "/// Transparent click target that pops up a native NSMenu of audio inputs."
        )

        // Cloud and On This Mac sections, no legacy section.
        precondition(menu.contains("sections: [\"Cloud\", \"On This Mac\"].map"))
        precondition(menu.contains("transcriptionChoiceDisplays(in: section)"))
        precondition(!source.contains("transcriptionChoiceDisplays(in: \"Legacy mlx-whisper\")"))
        // A choice is checked only while transcription is on, and enabled
        // only when it is ready to run.
        precondition(menu.contains("appState.transcriptionEnabled\n                && appState.currentNoteBrowserTranscriptionChoice == display.choice"))
        precondition(menu.contains("isEnabled: appState.isNoteBrowserTranscriptionChoiceReady(display.choice)"))
        precondition(!menu.contains("isEnabled: display.isAvailable"))
        precondition(menu.contains("appState.setNoteBrowserTranscriptionSelection(display.choice)"))
        precondition(menu.contains("appState.setNoteBrowserTranscriptionSelection(nil)"))
        precondition(menu.contains("title: localizedCatalogString(\"Off\")"))
        // The whole pill opens the menu, with native checkmarks, and it does
        // nothing while recording or transcribing.
        precondition(menu.contains(".overlay {\n            TranscriptionMenuCatcher("))
        precondition(menu.contains("let isEnabled = !appState.isRecording && !appState.isTranscribing"))
        precondition(catcher.contains("guard let configuration, configuration.isEnabled else { return nil }"))
        precondition(catcher.contains("isMenuEnabled = configuration?.isEnabled ?? false"))
        precondition(catcher.contains("item.state = option.isSelected ? .on : .off"))
        precondition(catcher.contains("item.isEnabled = option.isEnabled"))
        precondition(catcher.contains("menu.autoenablesItems = false"))
        precondition(!menu.contains("Menu {"))
    }

    private static func testAudioImportConfigurationUsesChoiceDerivedBackend() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            let legacyModel = TranscriptionModel.find(id: "mlx-community/whisper-medium-mlx")

            let nativeConfiguration = appState.audioImportConfiguration(for: .nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id))
            precondition(nativeConfiguration.mode == .localWhisper)
            precondition(nativeConfiguration.useLocalTranscription)
            precondition(!nativeConfiguration.useLegacyMlxWhisper)
            precondition(nativeConfiguration.localTranscriptionModel.id == "mlx-community/whisper-large-v3-turbo")

            let legacyConfiguration = appState.audioImportConfiguration(for: .legacyMlxWhisper(model: legacyModel))
            precondition(legacyConfiguration.mode == .localWhisper)
            precondition(legacyConfiguration.useLocalTranscription)
            precondition(legacyConfiguration.useLegacyMlxWhisper)
            precondition(legacyConfiguration.localTranscriptionModel.id == legacyModel.id)
        }
    }

    private static func testInitialAudioImportUsesChoiceConfiguration() throws {
        let appStateSource = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let importBody = sourceBlock(
            in: appStateSource,
            from: "func importAudioFile(_ fileURL: URL, mode: NoteBrowserTranscriptionMode)",
            to: "\n    @MainActor\n    func retryTranscription"
        )
        precondition(importBody.contains("func importAudioFile(_ fileURL: URL, choice: TranscriptionBackendChoice)"))
        precondition(importBody.contains("transcriptionConfiguration: audioImportConfiguration(for: choice)"))
        precondition(!importBody.contains("useLegacyMlxWhisper: useLegacyMlxWhisper,"))
        precondition(!importBody.contains("allowsNativeWhisper"))

        let noteBrowserSource = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let pickerBody = sourceBlock(
            in: noteBrowserSource,
            from: "private func showAudioImportPicker()",
            to: "\n    private var emptyListState"
        )
        precondition(pickerBody.contains("currentChoice: appState.currentNoteBrowserTranscriptionChoice"))
        precondition(pickerBody.contains("hasNativeLocalWhisperModel: appState.hasNativeLocalWhisperModel"))
        precondition(pickerBody.contains("legacyLocalWhisperModels: appState.installedLegacyLocalWhisperModels"))
        precondition(!pickerBody.contains("hasLocalWhisperModel: appState.hasInstalledLocalWhisperModel"))
    }

    private static func testAudioImportSheetUsesChoiceDisplayRows() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        let sheetBody = sourceBlock(
            in: source,
            from: "struct TranscriptionChoiceSheet: View",
            to: "private struct NoteListTopOffsetKey: PreferenceKey"
        )

        // Import and retry share one picker, grouped like the Note Browser
        // menu (Cloud / On This Mac) and labeled by model name.
        precondition(sheetBody.contains("options.displayRows.filter { $0.choice.usesCloudAPI }"))
        precondition(sheetBody.contains("options.displayRows.filter { !$0.choice.usesCloudAPI }"))
        precondition(sheetBody.contains("section(\"Cloud\", rows: cloudRows)"))
        precondition(sheetBody.contains("section(\"On This Mac\", rows: onThisMacRows)"))
        precondition(sheetBody.contains("@State private var selectedChoice: TranscriptionBackendChoice"))
        precondition(sheetBody.contains("onConfirm: (TranscriptionBackendChoice) -> Void"))
        precondition(sheetBody.contains("Text(verbatim: display.localizedCompactLabel())"))
        precondition(sheetBody.contains("Text(display.localizedUnavailableReason() ?? unavailableReason)"))
        precondition(sheetBody.contains("onOpenProviderSettings: () -> Void"))
        precondition(sheetBody.contains("options.isChoiceReady(selectedChoice)"))
        precondition(sheetBody.contains("Open Provider Settings"))
        precondition(!sheetBody.contains("[NoteBrowserTranscriptionMode.apiStandard, .localWhisper]"))
        precondition(!sheetBody.contains("appState.audioImportLabel(for:"))
    }

    private static func testCloudTranscriptionActionsRequireProviderConfiguration() throws {
        let source = try String(
            contentsOfFile: "Sources/AppState.swift",
            encoding: .utf8
        )
        let importBody = sourceBlock(
            in: source,
            from: "func importAudioFile(_ fileURL: URL, choice: TranscriptionBackendChoice)",
            to: "\n    @MainActor\n    func noteBrowserStoredAudioURL"
        )
        let retryBody = sourceBlock(
            in: source,
            from: "func retryTranscription(",
            to: "\n    @MainActor\n    private func copyRetryTranscriptToPasteboardIfNeeded"
        )

        guard let importGuard = importBody.range(
            of: "guard !choice.usesCloudAPI || hasTranscriptionAPIKey else"
        ), let importConfiguration = importBody.range(
            of: "let configuration = AudioImportTaskConfiguration("
        ) else {
            preconditionFailure("Expected import provider readiness guard")
        }
        precondition(importGuard.lowerBound < importConfiguration.lowerBound)
        precondition(importBody.contains("openProviderSettings()"))

        guard let retryGuard = retryBody.range(
            of: "guard noteBrowserRetryAvailability(for: item) == .ready else"
        ), let retryRequest = retryBody.range(
            of: "var request = try transcriptionRetryWorkflowRequest(for: item, choice: choice)"
        ) else {
            preconditionFailure("Expected retry readiness guard")
        }
        precondition(retryGuard.lowerBound < retryRequest.lowerBound)
        precondition(!retryBody.contains("openProviderSettings()"))
    }

    private static func testRecordingStartRequiresProviderConfigurationBeforePermissions() throws {
        let source = try String(
            contentsOfFile: "Sources/AppState.swift",
            encoding: .utf8
        )
        let preflight = sourceBlock(
            in: source,
            from: "private func prepareRecordingStart(",
            to: "\n    static func currentSpeechRecognitionAuthorizationStatus"
        )

        guard let providerChoiceCheck = preflight.range(
            of: "guard !currentNoteBrowserTranscriptionChoice.usesCloudAPI"
        ), let providerKeyCheck = preflight.range(
            of: "|| hasTranscriptionAPIKey else"
        ), let accessibilityCheck = preflight.range(
            of: "let isAccessibilityTrusted = AXIsProcessTrusted()"
        ) else {
            preconditionFailure("Expected recording provider readiness guard")
        }
        precondition(providerChoiceCheck.lowerBound < providerKeyCheck.lowerBound)
        precondition(providerKeyCheck.lowerBound < accessibilityCheck.lowerBound)
        precondition(preflight.contains("QuillUserIssueRecord(code: .providerConfigurationInvalid)"))
        precondition(preflight.contains("openProviderSettings()"))
        precondition(preflight.contains("return false"))
    }

    private static func testNoteBrowserTranscriptionChoiceDisplayIncludesResolvedModels() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.transcriptionModel = "whisper-large-v3-turbo"
            appState.realtimeStreamingModel = ""

            let apiDisplay = appState.noteBrowserTranscriptionDisplay(for: .apiStandard(modelID: appState.transcriptionModel))
            precondition(apiDisplay.section == "Cloud")
            precondition(apiDisplay.title == "Standard")
            precondition(apiDisplay.currentLabel == "Cloud · Standard · whisper-large-v3-turbo")

            let realtimeDisplay = appState.noteBrowserTranscriptionDisplay(for: .apiRealtime(modelID: nil))
            precondition(realtimeDisplay.section == "Cloud")
            precondition(realtimeDisplay.title == "Realtime")
            precondition(realtimeDisplay.currentLabel == "Cloud · Realtime · Provider default")

            let nativeDisplay = appState.noteBrowserTranscriptionDisplay(for: .nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id))
            precondition(nativeDisplay.section == "On This Mac")
            precondition(nativeDisplay.title == "Native Whisper")
            precondition(nativeDisplay.currentLabel == "On This Mac · Native Whisper · Whisper Large v3 Turbo")

            let legacyModel = TranscriptionModel.find(id: "mlx-community/whisper-medium-mlx")
            let legacyDisplay = appState.noteBrowserTranscriptionDisplay(for: .legacyMlxWhisper(model: legacyModel))
            precondition(legacyDisplay.section == "On This Mac")
            precondition(legacyDisplay.title == "Legacy mlx-whisper")
            precondition(legacyDisplay.currentLabel == "On This Mac · Legacy · Whisper Medium")

            let appleDisplay = appState.noteBrowserTranscriptionDisplay(for: .appleLive)
            precondition(appleDisplay.section == "On This Mac")
            precondition(appleDisplay.title == "Apple Live")
            precondition(appleDisplay.currentLabel == "On This Mac · Apple Live · Apple Speech")

            appState.useLocalTranscription = false
            appState.realtimeStreamingEnabled = false
            precondition(appState.noteBrowserTranscriptionChoiceLabel == "whisper-large-v3-turbo")
            precondition(appState.noteBrowserTranscriptionChoiceDetailLabel == "Cloud · Standard · whisper-large-v3-turbo")
        }
    }

    private static func testNoteBrowserTranscriptionChoiceSetterUpdatesLocalBackend() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let applyChoiceBody = sourceBlock(
            in: source,
            from: "private func applyNoteBrowserTranscriptionChoice(_ choice: TranscriptionBackendChoice)",
            to: "\n    @MainActor\n    func setGoogleCalendarSelected"
        )
        let nativeBranch = sourceBlock(
            in: applyChoiceBody,
            from: "case .nativeWhisper:",
            to: "        case .legacyMlxWhisper"
        )
        let legacyBranch = sourceBlock(
            in: applyChoiceBody,
            from: "case .legacyMlxWhisper(let model):",
            to: "        case .appleLive:"
        )

        precondition(nativeBranch.contains("update(\\AppState.useLocalTranscription, to: true)"))
        precondition(nativeBranch.contains("update(\\AppState.realtimeStreamingEnabled, to: false)"))
        precondition(nativeBranch.contains("update(\\AppState.localTranscriptionModel, to: nativeLocalWhisperSelectionModel)"))
        precondition(nativeBranch.contains("update(\\AppState.useLegacyMlxWhisper, to: false)"))
        precondition(legacyBranch.contains("update(\\AppState.useLocalTranscription, to: true)"))
        precondition(legacyBranch.contains("update(\\AppState.realtimeStreamingEnabled, to: false)"))
        precondition(legacyBranch.contains("update(\\AppState.localTranscriptionModel, to: model)"))
        precondition(legacyBranch.contains("update(\\AppState.useLegacyMlxWhisper, to: true)"))
        precondition(legacyBranch.contains("update(\\AppState.showLegacyMlxWhisperOptions, to: true)"))
    }

    private final class NativeWhisperModelDependencyHarness: @unchecked Sendable {
        private let lock = NSLock()
        private var status: NativeWhisperInstallStatus
        private var deleted: [NativeWhisperModel] = []

        init(status: NativeWhisperInstallStatus) {
            self.status = status
        }

        var deletedModels: [NativeWhisperModel] {
            lock.withLock { deleted }
        }

        func installStatus(
            for model: NativeWhisperModel
        ) -> NativeWhisperInstallStatus {
            lock.withLock { status }
        }

        func setStatus(_ status: NativeWhisperInstallStatus) {
            lock.withLock { self.status = status }
        }

        func deleteModel(_ model: NativeWhisperModel) throws {
            lock.withLock {
                deleted.append(model)
                status = .notInstalled
            }
        }
    }

    private final class NativeWhisperInstallHarness: @unchecked Sendable {
        var progress: ((NativeWhisperDownloadProgress) -> Void)?
        var completion: ((Result<Void, NativeWhisperInstallerError>) -> Void)?
        private(set) var task = NativeWhisperInstallTask()

        func start(
            model: NativeWhisperModel,
            progress: @escaping (NativeWhisperDownloadProgress) -> Void,
            completion: @escaping (Result<Void, NativeWhisperInstallerError>) -> Void
        ) -> NativeWhisperInstallTask {
            self.progress = progress
            self.completion = completion
            return task
        }
    }

    private struct NativeWhisperInstallFixture {
        let installer: NativeWhisperInstallHarness
        let status: NativeWhisperModelDependencyHarness
        let appState: AppState
    }

    private static func makeNativeWhisperInstallFixture()
        -> NativeWhisperInstallFixture {
        let installer = NativeWhisperInstallHarness()
        let status = NativeWhisperModelDependencyHarness(
            status: .notInstalled
        )
        var dependencies = transcriptionTestDependencies(
            status: { status.installStatus(for: $0) }
        )
        dependencies.nativeWhisper.startInstall = {
            installer.start(
                model: $0,
                progress: $1,
                completion: $2
            )
        }
        return NativeWhisperInstallFixture(
            installer: installer,
            status: status,
            appState: makeAppState(dependencies: dependencies)
        )
    }

    private static func testNativeWhisperInstallLeavesAppleActiveUntilCompletion() async {
        resetDefaults()
        let fixture = makeNativeWhisperInstallFixture()

        await MainActor.run {
            fixture.appState.setNoteBrowserTranscriptionChoice(.appleLive)
            fixture.appState.installNativeWhisperModel(autoSelectWhenReady: true)

            precondition(fixture.appState.currentNoteBrowserTranscriptionChoice == .appleLive)
            precondition(fixture.appState.willAutoSelectNativeWhisperWhenReady)
            precondition(fixture.appState.isInstallingNativeWhisper)
        }
    }

    private static func testInstallCallWhileAlreadyInstallingStillArmsAutoSelection() async {
        resetDefaults()
        let fixture = makeNativeWhisperInstallFixture()

        await MainActor.run {
            fixture.appState.setNoteBrowserTranscriptionChoice(.appleLive)
            fixture.appState.installNativeWhisperModel(autoSelectWhenReady: false)
            fixture.appState.cancelNativeWhisperAutoSelection()
            precondition(fixture.appState.isInstallingNativeWhisper)
            precondition(!fixture.appState.willAutoSelectNativeWhisperWhenReady)

            fixture.appState.installNativeWhisperModel(autoSelectWhenReady: true)

            precondition(fixture.appState.isInstallingNativeWhisper)
            precondition(fixture.appState.willAutoSelectNativeWhisperWhenReady)
        }
    }

    private static func testNativeWhisperInstallAutoSelectsOnSuccess() async {
        resetDefaults()
        let fixture = makeNativeWhisperInstallFixture()

        await MainActor.run {
            fixture.appState.setNoteBrowserTranscriptionChoice(.appleLive)
            fixture.appState.installNativeWhisperModel(autoSelectWhenReady: true)
        }

        fixture.status.setStatus(.ready)
        fixture.installer.completion?(.success(()))
        await waitUntil { !fixture.appState.isInstallingNativeWhisper }

        await MainActor.run {
            precondition(
                fixture.appState.currentNoteBrowserTranscriptionChoice
                    == .nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id)
            )
            precondition(!fixture.appState.willAutoSelectNativeWhisperWhenReady)
        }
    }

    private static func testExplicitBackendChoiceCancelsAutoSelectionOnly() async {
        resetDefaults()
        let fixture = makeNativeWhisperInstallFixture()

        await MainActor.run {
            fixture.appState.apiKey = "test-api-key"
            fixture.appState.setNoteBrowserTranscriptionChoice(.appleLive)
            fixture.appState.installNativeWhisperModel(autoSelectWhenReady: true)
            fixture.appState.cancelNativeWhisperAutoSelection()
            fixture.appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "custom-model")
            )

            precondition(fixture.appState.isInstallingNativeWhisper)
            precondition(!fixture.appState.willAutoSelectNativeWhisperWhenReady)
        }

        fixture.status.setStatus(.ready)
        fixture.installer.completion?(.success(()))
        await waitUntil { !fixture.appState.isInstallingNativeWhisper }

        await MainActor.run {
            precondition(
                fixture.appState.currentNoteBrowserTranscriptionChoice
                    == .apiStandard(modelID: "custom-model")
            )
            precondition(!fixture.appState.willAutoSelectNativeWhisperWhenReady)
        }
    }

    private static func testSettingsWhisperPickWaitsForDownload() async {
        resetDefaults()
        let fixture = makeNativeWhisperInstallFixture()

        await MainActor.run {
            fixture.appState.armNativeWhisperAutoSelection()
            precondition(fixture.appState.willAutoSelectNativeWhisperWhenReady)
            precondition(!fixture.appState.isInstallingNativeWhisper)

            fixture.appState.discardUndownloadedLocalAISelections()
            precondition(
                !fixture.appState.willAutoSelectNativeWhisperWhenReady,
                "closing Settings drops a pick that never downloaded"
            )

            fixture.appState.armNativeWhisperAutoSelection()
            fixture.appState.installNativeWhisperModel(autoSelectWhenReady: true)
            fixture.appState.discardUndownloadedLocalAISelections()
            precondition(
                fixture.appState.willAutoSelectNativeWhisperWhenReady,
                "a running download keeps its pick"
            )
        }

        // Closing Settings after the download stops but before its completion
        // is handled still lets the download apply the pick.
        resetDefaults()
        let finished = makeNativeWhisperInstallFixture()
        await MainActor.run { finished.appState.armNativeWhisperAutoSelection() }
        finished.status.setStatus(.ready)
        await MainActor.run { finished.appState.refreshNativeWhisperInstallStatus() }
        await waitUntil { finished.appState.nativeWhisperInstallStatus == .ready }
        await MainActor.run {
            finished.appState.discardUndownloadedLocalAISelections()
            precondition(
                finished.appState.willAutoSelectNativeWhisperWhenReady,
                "a finished download keeps its pick until it applies"
            )
        }
    }

    private static func testNativeWhisperCancellationClearsAutoSelection() async {
        resetDefaults()
        let fixture = makeNativeWhisperInstallFixture()

        await MainActor.run {
            fixture.appState.setNoteBrowserTranscriptionChoice(.appleLive)
            precondition(fixture.appState.nativeWhisperNeedsDownload, "before the download")
            fixture.appState.installNativeWhisperModel(autoSelectWhenReady: true)
            precondition(fixture.appState.willAutoSelectNativeWhisperWhenReady)
            precondition(!fixture.appState.nativeWhisperNeedsDownload, "downloading shows progress")

            fixture.appState.cancelNativeWhisperInstall()

            precondition(!fixture.appState.willAutoSelectNativeWhisperWhenReady)
            precondition(fixture.appState.nativeWhisperInstallProgress.isCancelled)
            precondition(
                fixture.appState.nativeWhisperNeedsDownload,
                "a cancel still finishing already reads as stopped, so the note doesn't blink"
            )
        }
    }

    private static func testAppStateInstancesKeepIndependentNativeWhisperEnvironments() async {
        resetDefaults()
        var readyDependencies = transcriptionTestDependencies()
        readyDependencies.nativeWhisper.installStatus = { _ in .ready }
        var missingDependencies = transcriptionTestDependencies()
        missingDependencies.nativeWhisper.installStatus = { _ in .notInstalled }

        let instances = await MainActor.run {
            (
                AppState(dependencies: readyDependencies),
                AppState(dependencies: missingDependencies)
            )
        }

        await MainActor.run {
            precondition(instances.0.hasNativeLocalWhisperModel)
            precondition(!instances.1.hasNativeLocalWhisperModel)
        }
    }

    private static func testNativeWhisperDeletionUsesOriginatingDependency() async {
        resetDefaults()
        let harness = NativeWhisperModelDependencyHarness(status: .ready)
        var dependencies = transcriptionTestDependencies()
        dependencies.nativeWhisper.installStatus = harness.installStatus
        dependencies.nativeWhisper.deleteModel = harness.deleteModel

        let appState = await MainActor.run {
            AppState(dependencies: dependencies)
        }
        await MainActor.run {
            precondition(appState.hasNativeLocalWhisperModel)
            appState.deleteNativeWhisperModel()
            precondition(!appState.hasNativeLocalWhisperModel)
        }
        precondition(harness.deletedModels == [.recommended])
    }

    private static func testSetupProcessingPresetsPreserveProviderConfiguration() async {
        resetDefaults()
        var dependencies = transcriptionTestDependencies(status: { _ in .ready })

        await MainActor.run {
            let appState = makeAppState(dependencies: dependencies)
            appState.apiKey = "shared-api-key"
            appState.apiBaseURL = "https://provider.example.com/openai/v1"
            appState.transcriptionAPIKey = "transcription-override"
            appState.transcriptionAPIURL = "https://transcription.example.com/v1"
            appState.transcriptionModel = "custom-transcription-model"
            appState.postProcessingModel = "custom-post-processing-model"
            appState.selectAIProcessingFallbackChoice(
                .cloud(modelID: "custom-fallback-model"),
                for: .postProcessing
            )
            appState.contextModel = "custom-context-model"
            appState.customVocabulary = "preserve this"
            appState.holdShortcut = .disabled

            let expectedProviderState = (
                apiKey: appState.apiKey,
                apiBaseURL: appState.apiBaseURL,
                transcriptionAPIKey: appState.transcriptionAPIKey,
                transcriptionAPIURL: appState.transcriptionAPIURL,
                transcriptionModel: appState.transcriptionModel,
                postProcessingModel: appState.postProcessingModel,
                postProcessingFallbackChoice: appState.postProcessingFallbackChoice,
                contextModel: appState.contextModel,
                customVocabulary: appState.customVocabulary,
                holdShortcut: appState.holdShortcut
            )

            appState.applySetupProcessingPreset(.localAppleSpeech)
            precondition(appState.currentNoteBrowserTranscriptionChoice == .appleLive)
            precondition(appState.disablePostProcessing)
            precondition(appState.disableContextCapture)
            assertProviderState(appState, equals: expectedProviderState)

            appState.applySetupProcessingPreset(.localNativeWhisper)
            precondition(
                appState.currentNoteBrowserTranscriptionChoice
                    == .nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id)
            )
            precondition(appState.disablePostProcessing)
            precondition(appState.disableContextCapture)
            assertProviderState(appState, equals: expectedProviderState)

            appState.applySetupProcessingPreset(.apiStandard)
            precondition(
                appState.currentNoteBrowserTranscriptionChoice
                    == .apiStandard(modelID: "custom-transcription-model")
            )
            precondition(!appState.disablePostProcessing)
            precondition(!appState.disableContextCapture)
            assertProviderState(appState, equals: expectedProviderState)

            appState.disablePostProcessing = false
            appState.disableContextCapture = true
            appState.applySetupProcessingPreset(.recordOnly)
            precondition(!appState.transcriptionEnabled)
            precondition(!appState.disablePostProcessing)
            precondition(appState.disableContextCapture)
        }
    }

    private static func assertProviderState(
        _ appState: AppState,
        equals expected: (
            apiKey: String,
            apiBaseURL: String,
            transcriptionAPIKey: String,
            transcriptionAPIURL: String,
            transcriptionModel: String,
            postProcessingModel: String,
            postProcessingFallbackChoice: AIProcessingFallbackChoice,
            contextModel: String,
            customVocabulary: String,
            holdShortcut: ShortcutBinding
        )
    ) {
        precondition(appState.apiKey == expected.apiKey)
        precondition(appState.apiBaseURL == expected.apiBaseURL)
        precondition(appState.transcriptionAPIKey == expected.transcriptionAPIKey)
        precondition(appState.transcriptionAPIURL == expected.transcriptionAPIURL)
        precondition(appState.transcriptionModel == expected.transcriptionModel)
        precondition(appState.postProcessingModel == expected.postProcessingModel)
        precondition(appState.postProcessingFallbackChoice == expected.postProcessingFallbackChoice)
        precondition(appState.contextModel == expected.contextModel)
        precondition(appState.customVocabulary == expected.customVocabulary)
        precondition(appState.holdShortcut == expected.holdShortcut)
    }

    private static func testSetupProcessingPresetUsesExistingChoiceSetter() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let body = sourceBlock(
            in: source,
            from: "func applySetupProcessingPreset(_ preset: SetupFlow.ProcessingPreset)",
            to: "\n\n    private func scheduleNoteBrowserTranscriptionModeNormalizationForSelectedInput()"
        )

        precondition(body.contains("setNoteBrowserTranscriptionChoice(.appleLive)"))
        precondition(body.contains("setNoteBrowserTranscriptionChoice("))
        precondition(body.contains(".nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id)"))
        precondition(body.contains(".apiStandard(modelID: transcriptionModel)"))
        precondition(!body.contains("apiKey = \"\""))
        precondition(!body.contains("transcriptionAPIKey = \"\""))
        precondition(!body.contains("transcriptionAPIURL = \"\""))
    }

    private static func testNormalizationGuardsStayInsideMainActorIsolation() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let selectedInputScheduler = sourceBlock(
            in: source,
            from: "private func scheduleNoteBrowserTranscriptionModeNormalizationForSelectedInput()",
            to: "\n    private func scheduleNoteBrowserTranscriptionModeNormalizationForProviderConfiguration()"
        )
        let providerScheduler = sourceBlock(
            in: source,
            from: "private func scheduleNoteBrowserTranscriptionModeNormalizationForProviderConfiguration()",
            to: "\n    @MainActor\n    private func normalizeNoteBrowserTranscriptionMode()"
        )
        let legacyObserver = sourceBlock(
            in: source,
            from: "@Published var useLegacyMlxWhisper: Bool",
            to: "\n\n    @Published var showLegacyMlxWhisperOptions"
        )

        precondition(!selectedInputScheduler.contains("guard !isApplyingNoteBrowserTranscriptionChoice else { return }\n        if Thread.isMainThread"))
        precondition(selectedInputScheduler.contains("MainActor.assumeIsolated {\n                guard transcriptionEnabled,\n                      !isApplyingNoteBrowserTranscriptionChoice else { return }"))
        precondition(selectedInputScheduler.contains("guard let self,\n                      self.transcriptionEnabled,\n                      !self.isApplyingNoteBrowserTranscriptionChoice else { return }"))
        precondition(!providerScheduler.contains("guard !isApplyingNoteBrowserTranscriptionChoice else { return }\n        if Thread.isMainThread"))
        precondition(providerScheduler.contains("MainActor.assumeIsolated {\n                guard transcriptionEnabled,\n                      !isApplyingNoteBrowserTranscriptionChoice,"))
        precondition(providerScheduler.contains("guard let self,\n                      self.transcriptionEnabled,\n                      !self.isApplyingNoteBrowserTranscriptionChoice,"))
        precondition(!legacyObserver.contains("!isApplyingNoteBrowserTranscriptionChoice"))
    }

    private static func testAPITranscriptionModesRemainSelectableWithoutResolvedAPIKey() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()

            precondition(appState.isNoteBrowserTranscriptionModeAvailable(.apiStandard))
            precondition(appState.isNoteBrowserTranscriptionModeAvailable(.apiRealtime))
            precondition(!appState.isNoteBrowserTranscriptionModeAvailable(.localWhisper))
            precondition(appState.isNoteBrowserTranscriptionModeAvailable(.localAppleLive))

            appState.setNoteBrowserTranscriptionMode(.apiStandard)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)
            precondition(
                !appState.isNoteBrowserTranscriptionChoiceReady(
                    appState.currentNoteBrowserTranscriptionChoice
                )
            )

            appState.setNoteBrowserTranscriptionMode(.apiRealtime)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiRealtime)
            precondition(
                !appState.isNoteBrowserTranscriptionChoiceReady(
                    appState.currentNoteBrowserTranscriptionChoice
                )
            )
        }
    }

    private static func testSettingsModelFirstTranscriptionUsesExistingChoiceSetter() throws {
        let source = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        let models = sourceBlock(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Shortcuts Settings"
        )

        precondition(!models.contains("showingLocalTranscriptionSettings"))
        precondition(!models.contains("Picker(\"Transcription Mode\""))
        precondition(models.contains("private var transcriptionChoiceDisplays: [TranscriptionChoiceDisplay]"))
        precondition(models.contains("appState.standardAPIModelIDs.map"))
        precondition(models.contains("appState.showRealtimeTranscriptionOption || appState.realtimeStreamingEnabled"))
        precondition(models.contains("appState.showLegacyMlxWhisperOptions"))
        precondition(models.contains("appState.noteBrowserTranscriptionDisplay(for: .apiStandard(modelID: modelID))"))
        precondition(models.contains("private var transcriptionChoice: Binding<TranscriptionBackendChoice>"))
        precondition(models.contains("get: { transcriptionEnabledDraft }"))
        precondition(models.contains("transcriptionEnabledDraft = newValue"))
        precondition(models.contains("get: { settingsTranscriptionChoice }"))
        precondition(models.contains("set: { handleTranscriptionChoiceSelection($0) }"))
        precondition(models.contains("Picker(\"Model\", selection: transcriptionChoice)"))
        precondition(models.contains("@State private var pendingNativeModelID: String?"))
        precondition(models.contains("NativeWhisperModelCatalog.all.map"))
        precondition(models.contains("handleTranscriptionChoiceSelection($0)"))
        precondition(!models.contains("private var transcriptionChoiceMenu"))
        let customStandardAPI = sourceBlock(
            in: models,
            from: "private var standardAPITranscriptionSetting: some View",
            to: "\n    private var realtimeTranscriptionSetting"
        )
        precondition(customStandardAPI.contains("TextField(\"e.g. custom-transcription-model\", text: $transcriptionModelDraft)"))
        precondition(models.contains("transcriptionModelDraft = customStandardAPIModelDraft(for: appState.transcriptionModel)"))
        precondition(models.contains(".onChange(of: appState.transcriptionModel)"))
        precondition(models.contains("transcriptionModelDraft = customStandardAPIModelDraft(for: resolved)"))
        precondition(!customStandardAPI.contains("TextField(AppState.defaultTranscriptionModel"))
        precondition(!customStandardAPI.contains("ModelDropdownView("))
        precondition(!models.contains("Required · Always On"))
        precondition(!models.contains("isOn: $appState.realtimeStreamingEnabled"))
        precondition(!models.contains("appState.useLocalTranscription ="))
        precondition(!models.contains("appState.useLegacyMlxWhisper ="))
    }

    private static func testSettingsLegacyManagementKeepsExistingModelRows() throws {
        let source = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        let models = sourceBlock(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Shortcuts Settings"
        )

        precondition(models.contains("isOn: $appState.showLegacyMlxWhisperOptions"))
        precondition(models.contains("ForEach(TranscriptionModel.all.filter { !$0.isAppleSpeech })"))
        precondition(models.contains("appState.setNoteBrowserTranscriptionChoice(.legacyMlxWhisper(model: model))"))
        precondition(models.contains("showsSelectionControl: false"))
        precondition(models.contains("onDeleted:"))
        precondition(models.contains(".nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id)"))
        precondition(!models.contains("TranscriptionModel.find(id: \"apple-speech\")"))
    }

    // A rejected key keeps the existing copy; every other failure says why.
    private static func testAPIKeyCheckReasonsMatchTheResult() {
        precondition(APIKeyCheckCopy.reason(for: .valid) == nil)
        precondition(APIKeyCheckCopy.reason(for: .rejected) == nil)
        precondition(APIKeyCheckCopy.reason(for: .notFound)?.contains("/openai/v1") == true)
        precondition(APIKeyCheckCopy.reason(for: .rateLimited)?.contains("Too many requests") == true)
        precondition(APIKeyCheckCopy.reason(for: .unreachable)?.contains("answered with an error") == true)
        precondition(APIKeyCheckCopy.reason(for: .insecureConnection)?.contains("https URL") == true)
        precondition(APIKeyCheckCopy.reason(for: .invalidURL)?.contains("after ? or #") == true)
        let reasons = [.notFound, .rateLimited, .unreachable, .insecureConnection, .invalidURL]
            .compactMap { APIKeyCheckCopy.reason(for: $0 as CloudAPIKeyValidationResult) }
        precondition(Set(reasons).count == 5, "each failure has its own message")
    }

    private static func testSettingsGlobalAPIKeyCanBeCleared() throws {
        let source = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        let providerSection = sourceBlock(
            in: source,
            from: "private var cloudProviderSection: some View",
            to: "\n    private var transcriptionFeatureSection"
        )
        let saveKeyBody = sourceBlock(
            in: source,
            from: "private func validateAndSaveKey()",
            to: "\n    // MARK: System Prompt"
        )
        guard let emptyKeyRange = saveKeyBody.range(of: "if key.isEmpty"),
              let validationRange = saveKeyBody.range(of: "TranscriptionService.checkAPIKey") else {
            preconditionFailure("Expected global API key clear branch before validation")
        }

        precondition(emptyKeyRange.lowerBound < validationRange.lowerBound)
        precondition(saveKeyBody.contains("appState.apiKey = \"\""))
        precondition(providerSection.contains(".disabled(isValidatingKey)"))
        precondition(!providerSection.contains(".disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isValidatingKey)"))
        precondition(providerSection.contains("API Key configured"))
        precondition(!providerSection.contains("API Key not configured"))
        precondition(providerSection.contains("Validating..."))
    }

    private static func testTranscriptionAPIKeyEnablesAPIModesWithoutGlobalAPIKey() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.transcriptionAPIKey = "transcription-key"

            precondition(appState.isNoteBrowserTranscriptionModeAvailable(.apiStandard))
            precondition(appState.isNoteBrowserTranscriptionModeAvailable(.apiRealtime))

            appState.setNoteBrowserTranscriptionMode(.apiRealtime)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiRealtime)
            precondition(
                appState.isNoteBrowserTranscriptionChoiceReady(
                    appState.currentNoteBrowserTranscriptionChoice
                )
            )
        }
    }

    private static func testEmptyTranscriptionAPIKeyFallsBackToGlobalAPIKey() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "global-key"
            appState.transcriptionAPIKey = "  "

            precondition(appState.isNoteBrowserTranscriptionModeAvailable(.apiStandard))
            precondition(appState.isNoteBrowserTranscriptionModeAvailable(.apiRealtime))
            precondition(
                appState.isNoteBrowserTranscriptionChoiceReady(
                    .apiStandard(modelID: AppState.defaultTranscriptionModel)
                )
            )
        }
    }

    private static func testRemovingAPIKeyPreservesSelectedAPIMode() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "global-key"
            appState.setNoteBrowserTranscriptionMode(.apiStandard)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)
            precondition(
                appState.isNoteBrowserTranscriptionChoiceReady(
                    appState.currentNoteBrowserTranscriptionChoice
                )
            )

            appState.apiKey = ""

            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)
            precondition(!appState.useLocalTranscription)
            precondition(
                !appState.isNoteBrowserTranscriptionChoiceReady(
                    appState.currentNoteBrowserTranscriptionChoice
                )
            )
        }
    }

    private static func testRemovingAPIKeyPreservesSelectedAPIModeWhileRecording() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "global-key"
            appState.setNoteBrowserTranscriptionMode(.apiRealtime)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiRealtime)

            appState.isRecording = true
            appState.apiKey = ""

            precondition(appState.currentNoteBrowserTranscriptionMode == .apiRealtime)
            precondition(!appState.useLocalTranscription)
            precondition(appState.realtimeStreamingEnabled)
            precondition(
                !appState.isNoteBrowserTranscriptionChoiceReady(
                    appState.currentNoteBrowserTranscriptionChoice
                )
            )
        }
    }

    private static func testSystemDefaultAndSystemAudioConvertsAPIRealtimeToStandard() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "global-key"
            appState.setNoteBrowserTranscriptionMode(.apiRealtime)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiRealtime)

            appState.selectedMicrophoneID = AudioInputDevice.systemDefaultAndSystemAudioID

            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)
            precondition(!appState.useLocalTranscription)
            precondition(!appState.realtimeStreamingEnabled)
        }
    }

    private static func testSystemDefaultAndSystemAudioTurnsOffWithoutReadyFallback() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.setNoteBrowserTranscriptionMode(.localAppleLive)
            appState.transcriptionEnabled = true
            precondition(appState.currentNoteBrowserTranscriptionMode == .localAppleLive)

            appState.selectedMicrophoneID = AudioInputDevice.systemDefaultAndSystemAudioID

            precondition(!appState.transcriptionEnabled)
            precondition(appState.currentNoteBrowserTranscriptionMode == .localAppleLive)
            precondition(appState.useLocalTranscription)
        }
    }

    private static func testSystemDefaultAndSystemAudioRejectsLiveModeSelections() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "global-key"
            appState.selectedMicrophoneID = AudioInputDevice.systemDefaultAndSystemAudioID
            precondition(!appState.isNoteBrowserTranscriptionModeAvailable(.apiRealtime))
            precondition(!appState.isNoteBrowserTranscriptionModeAvailable(.localAppleLive))
            precondition(appState.isNoteBrowserTranscriptionModeAvailable(.apiStandard))
            precondition(!appState.isNoteBrowserTranscriptionModeAvailable(.localWhisper))
            precondition(
                !appState.noteBrowserTranscriptionDisplay(
                    for: .apiRealtime(modelID: nil)
                ).isAvailable
            )
            precondition(
                !appState.noteBrowserTranscriptionDisplay(for: .appleLive).isAvailable
            )
            precondition(
                appState.noteBrowserTranscriptionDisplay(
                    for: .apiStandard(modelID: AppState.defaultTranscriptionModel)
                ).isAvailable
            )

            appState.setNoteBrowserTranscriptionMode(.apiRealtime)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)

            appState.setNoteBrowserTranscriptionMode(.localAppleLive)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)
        }
    }

    private static func testCombinedSourceDisabledWhenQueuedLiveOnlyChoiceNotRecording() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "global-key"
            appState.setNoteBrowserTranscriptionMode(.apiRealtime)
            appState.transcriptionEnabled = true
            precondition(!appState.isRecording)

            precondition(
                appState.isAudioSourceSelectable(.microphoneAndSystemAudio),
                "idle combined selection must remain available so transcription can normalize"
            )
            appState.selectAudioSource(.microphoneAndSystemAudio)
            precondition(
                appState.selectedMicrophoneID
                    == AudioInputDevice.systemDefaultAndSystemAudioID
            )
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)
            precondition(appState.isAudioSourceSelectable(.microphone))
            precondition(appState.isAudioSourceSelectable(.systemAudio))
        }
    }

    private static func testLegacyMicrophoneSelectionSeedsDevicePreference() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set("legacy-device-uid", forKey: "selected_microphone_id")

        await MainActor.run {
            let appState = makeAppState()
            precondition(appState.selectedMicrophoneDeviceID == "legacy-device-uid")
            precondition(appState.selectedMicrophoneID == "legacy-device-uid")
            precondition(appState.selectedAudioSourceID == AudioInputDevice.defaultMicrophoneID)
            precondition(
                UserDefaults.standard.string(forKey: "selected_microphone_device_id")
                    == "legacy-device-uid"
            )
        }
    }

    private static func testMicrophoneSelectionPersistsAcrossSourceChanges() async {
        resetDefaults()

        await MainActor.run {
            let appState = makeAppState()
            appState.transcriptionEnabled = false
            appState.selectMicrophoneDevice("external-device-uid")
            precondition(appState.selectedMicrophoneDeviceID == "external-device-uid")
            precondition(appState.selectedMicrophoneID == "external-device-uid")

            appState.selectAudioSource(.systemAudio)
            precondition(appState.selectedMicrophoneID == AudioInputDevice.systemAudioID)
            precondition(appState.selectedMicrophoneDeviceID == "external-device-uid")

            appState.selectAudioSource(.microphoneAndSystemAudio)
            precondition(
                appState.selectedMicrophoneID
                    == AudioInputDevice.systemDefaultAndSystemAudioID
            )
            precondition(appState.selectedMicrophoneDeviceID == "external-device-uid")

            appState.selectAudioSource(.microphone)
            precondition(appState.selectedMicrophoneID == "external-device-uid")
            precondition(appState.selectedAudioSourceID == AudioInputDevice.defaultMicrophoneID)
            precondition(
                UserDefaults.standard.string(forKey: "selected_microphone_device_id")
                    == "external-device-uid"
            )
        }
    }

    private static func testSystemDefaultAndSystemAudioNormalizesStoredAPIRealtimeOnStartup() async throws {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(AudioInputDevice.systemDefaultAndSystemAudioID, forKey: "selected_microphone_id")
        defaults.set(false, forKey: "use_local_transcription")
        defaults.set(true, forKey: "realtime_streaming_enabled")
        try credentialStore.save(
            "global-key",
            account: "groq_api_key"
        )

        await MainActor.run {
            let appState = makeAppState()

            precondition(appState.currentNoteBrowserTranscriptionMode == .apiStandard)
            precondition(!appState.useLocalTranscription)
            precondition(!appState.realtimeStreamingEnabled)
        }
    }

    private static func testSystemDefaultAndSystemAudioStartupTurnsOffStoredRealtimeWithoutKey() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(AudioInputDevice.systemDefaultAndSystemAudioID, forKey: "selected_microphone_id")
        defaults.set(false, forKey: "use_local_transcription")
        defaults.set(true, forKey: "realtime_streaming_enabled")

        await MainActor.run {
            let appState = makeAppState()

            precondition(!appState.transcriptionEnabled)
            precondition(appState.currentNoteBrowserTranscriptionMode == .apiRealtime)
            precondition(!appState.useLocalTranscription)
            precondition(appState.realtimeStreamingEnabled)
        }
    }

    private static func testSystemDefaultAndSystemAudioStartupTurnsOffStoredAppleLiveWithoutWhisper() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(AudioInputDevice.systemDefaultAndSystemAudioID, forKey: "selected_microphone_id")
        defaults.set(true, forKey: "use_local_transcription")
        defaults.set("apple-speech", forKey: "local_transcription_model")

        await MainActor.run {
            let appState = makeAppState()

            precondition(!appState.transcriptionEnabled)
            precondition(appState.currentNoteBrowserTranscriptionMode == .localAppleLive)
            precondition(appState.useLocalTranscription)
        }
    }

    private static func testSystemDefaultAndSystemAudioFallsBackFromStoredAppleLiveToInstalledNativeWhisperWithoutReentry() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(AudioInputDevice.systemDefaultAndSystemAudioID, forKey: "selected_microphone_id")
        defaults.set(true, forKey: "use_local_transcription")
        defaults.set("apple-speech", forKey: "local_transcription_model")
        defaults.set(false, forKey: "use_legacy_mlx_whisper")

        var dependencies = transcriptionTestDependencies(status: { _ in .ready })

        let finalState = await MainActor.run {
            let appState = makeAppState(dependencies: dependencies)
            let expectedChoice = TranscriptionBackendChoice.nativeWhisper(
                modelID: NativeWhisperModelCatalog.recommended.id
            )

            precondition(appState.currentNoteBrowserTranscriptionChoice == expectedChoice)
            precondition(appState.useLocalTranscription)
            precondition(!appState.realtimeStreamingEnabled)
            precondition(!appState.useLegacyMlxWhisper)
            precondition(appState.localTranscriptionModel.id == "mlx-community/whisper-large-v3-turbo")
            return (appState.localTranscriptionModel.id, appState.useLegacyMlxWhisper)
        }

        precondition(finalState.0 == "mlx-community/whisper-large-v3-turbo")
        precondition(!finalState.1)
        precondition(defaults.string(forKey: "local_transcription_model") == "mlx-community/whisper-large-v3-turbo")
        precondition(defaults.bool(forKey: "use_legacy_mlx_whisper") == false)
    }

    private static func testRepeatedNativeWhisperSelectionRemainsStable() async {
        resetDefaults()
        var dependencies = transcriptionTestDependencies(status: { _ in .ready })

        await MainActor.run {
            let appState = makeAppState(dependencies: dependencies)
            let nativeChoice = TranscriptionBackendChoice.nativeWhisper(
                modelID: NativeWhisperModelCatalog.recommended.id
            )

            appState.setNoteBrowserTranscriptionChoice(nativeChoice)
            appState.setNoteBrowserTranscriptionChoice(nativeChoice)

            precondition(appState.currentNoteBrowserTranscriptionChoice == nativeChoice)
            precondition(!appState.useLegacyMlxWhisper)
            precondition(appState.localTranscriptionModel.id == "mlx-community/whisper-large-v3-turbo")
        }
    }

    private static func testLegacyAndNativeWhisperTransitionsRemainStable() async {
        resetDefaults()
        let legacyModel = TranscriptionModel.find(id: "mlx-community/whisper-medium-mlx")
        let cacheRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-legacy-model-transition-\(UUID().uuidString)", isDirectory: true)
        let snapshot = legacyModel.cacheDirectory(in: cacheRoot)
            .appendingPathComponent("snapshots/revision", isDirectory: true)
        try! FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: snapshot.appendingPathComponent("weights.npz").path,
            contents: Data()
        )
        setenv("HUGGINGFACE_HUB_CACHE", cacheRoot.path, 1)
        defer {
            unsetenv("HUGGINGFACE_HUB_CACHE")
            try? FileManager.default.removeItem(at: cacheRoot)
        }

        var dependencies = transcriptionTestDependencies(status: { _ in .ready })

        await MainActor.run {
            let appState = makeAppState(dependencies: dependencies)
            let legacyChoice = TranscriptionBackendChoice.legacyMlxWhisper(model: legacyModel)
            let nativeChoice = TranscriptionBackendChoice.nativeWhisper(
                modelID: NativeWhisperModelCatalog.recommended.id
            )

            appState.setNoteBrowserTranscriptionChoice(legacyChoice)
            precondition(appState.currentNoteBrowserTranscriptionChoice == legacyChoice)
            precondition(appState.useLegacyMlxWhisper)

            appState.setNoteBrowserTranscriptionChoice(nativeChoice)
            precondition(appState.currentNoteBrowserTranscriptionChoice == nativeChoice)
            precondition(!appState.useLegacyMlxWhisper)

            appState.setNoteBrowserTranscriptionChoice(legacyChoice)
            precondition(appState.currentNoteBrowserTranscriptionChoice == legacyChoice)
            precondition(appState.useLegacyMlxWhisper)
        }
    }

    private static func testLegacyToAppleLiveClearsLegacyEnginePreference() async {
        resetDefaults()
        let legacyModel = TranscriptionModel.find(id: "mlx-community/whisper-medium-mlx")
        let cacheRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-legacy-to-apple-live-\(UUID().uuidString)", isDirectory: true)
        let snapshot = legacyModel.cacheDirectory(in: cacheRoot)
            .appendingPathComponent("snapshots/revision", isDirectory: true)
        try! FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: snapshot.appendingPathComponent("weights.npz").path,
            contents: Data()
        )
        setenv("HUGGINGFACE_HUB_CACHE", cacheRoot.path, 1)
        defer {
            unsetenv("HUGGINGFACE_HUB_CACHE")
            try? FileManager.default.removeItem(at: cacheRoot)
        }

        await MainActor.run {
            let appState = makeAppState()
            appState.useLocalTranscription = true
            appState.localTranscriptionModel = legacyModel
            appState.useLegacyMlxWhisper = true
            precondition(appState.currentNoteBrowserTranscriptionChoice == .legacyMlxWhisper(model: legacyModel))

            appState.setNoteBrowserTranscriptionChoice(.appleLive)

            precondition(appState.currentNoteBrowserTranscriptionChoice == .appleLive)
            precondition(appState.localTranscriptionModel.isAppleSpeech)
            precondition(!appState.useLegacyMlxWhisper)
        }
    }

    private static func testLegacyOnlyStoredConfigurationRemainsLegacyWithoutNativeWhisper() async {
        resetDefaults()
        let defaults = UserDefaults.standard
        let legacyModel = TranscriptionModel.find(id: "mlx-community/whisper-medium-mlx")
        let cacheRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-legacy-only-startup-\(UUID().uuidString)", isDirectory: true)
        let snapshot = legacyModel.cacheDirectory(in: cacheRoot)
            .appendingPathComponent("snapshots/revision", isDirectory: true)
        try! FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: snapshot.appendingPathComponent("weights.npz").path,
            contents: Data()
        )
        setenv("HUGGINGFACE_HUB_CACHE", cacheRoot.path, 1)
        defer {
            unsetenv("HUGGINGFACE_HUB_CACHE")
            try? FileManager.default.removeItem(at: cacheRoot)
        }

        defaults.set(true, forKey: "use_local_transcription")
        defaults.set(legacyModel.id, forKey: "local_transcription_model")
        defaults.set(true, forKey: "use_legacy_mlx_whisper")

        var dependencies = transcriptionTestDependencies(status: { _ in .notInstalled })

        await MainActor.run {
            let appState = makeAppState(dependencies: dependencies)

            precondition(appState.currentNoteBrowserTranscriptionChoice == .legacyMlxWhisper(model: legacyModel))
            precondition(appState.useLocalTranscription)
            precondition(appState.useLegacyMlxWhisper)
            precondition(appState.localTranscriptionModel == legacyModel)
        }
    }

    private static func testGoogleCalendarConnectionMetadataRestoresStartupState() throws {
        resetDefaults()
        let selectedCalendarIDs: Set<String> = ["primary"]
        UserDefaults.standard.set(try JSONEncoder().encode(Array(selectedCalendarIDs).sorted()), forKey: "google_calendar_selected_ids")
        UserDefaults.standard.set(Data(#"{"accountEmail":"user@example.com"}"#.utf8), forKey: "google_calendar_connection_metadata")

        let appState = makeAppState()

        // The connection from before #929 is the first account (#929).
        assert(appState.googleCalendarAccounts.map(\.id) == ["legacy"])
        assert(appState.googleCalendarAccounts.first?.email == "user@example.com")
        assert(appState.googleCalendarAccounts[0].selectedCalendarIDs == selectedCalendarIDs)
        assert(appState.googleCalendarAccounts[0].health.status == .unknown)
        assert(appState.googleCalendarAccounts[0].health.checkedAt == nil)
    }

    private static func testGoogleCalendarConnectionMetadataClearsCorruptValue() {
        resetDefaults()
        UserDefaults.standard.set(Data("not-json".utf8), forKey: "google_calendar_connection_metadata")

        let appState = makeAppState()

        assert(appState.googleCalendarAccounts.isEmpty)
        assert(UserDefaults.standard.data(forKey: "google_calendar_connection_metadata") == nil)
    }

    private static func testCalendarRecordingReminderLeadMinutesMigrateLegacyValue() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set(30, forKey: "calendar_recording_reminder_lead_minutes")
        defaults.removeObject(forKey: "calendar_recording_reminder_lead_minutes_list")

        let appState = makeAppState()

        assert(appState.calendarRecordingReminderLeadMinutes == [30])
        assert(defaults.array(forKey: "calendar_recording_reminder_lead_minutes_list") as? [Int] == [30])
    }

    private static func testCalendarRecordingReminderLeadMinutesNormalizesStoredSelection() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set([120, 14, 14], forKey: "calendar_recording_reminder_lead_minutes_list")

        let appState = makeAppState()

        assert(appState.calendarRecordingReminderLeadMinutes == [15, 60])
        assert(defaults.array(forKey: "calendar_recording_reminder_lead_minutes_list") as? [Int] == [15, 60])
    }

    private static func testCalendarRecordingReminderLeadMinutesDefaultsStoredEmptySelection() {
        resetDefaults()
        let defaults = UserDefaults.standard
        defaults.set([], forKey: "calendar_recording_reminder_lead_minutes_list")

        let appState = makeAppState()

        assert(appState.calendarRecordingReminderLeadMinutes == [CalendarRecordingReminderScheduler.defaultLeadMinutes])
        assert(defaults.array(forKey: "calendar_recording_reminder_lead_minutes_list") as? [Int] == [CalendarRecordingReminderScheduler.defaultLeadMinutes])
    }

    private static func testCalendarRecordingReminderLeadMinutesPersistNormalizedSelection() {
        resetDefaults()
        let defaults = UserDefaults.standard
        let appState = makeAppState()

        appState.calendarRecordingReminderLeadMinutes = [60, 5, 5, -1, 14, 500]

        assert(appState.calendarRecordingReminderLeadMinutes == [1, 5, 15, 60])
        assert(defaults.array(forKey: "calendar_recording_reminder_lead_minutes_list") as? [Int] == [1, 5, 15, 60])

        appState.calendarRecordingReminderLeadMinutes = []

        assert(appState.calendarRecordingReminderLeadMinutes == [CalendarRecordingReminderScheduler.defaultLeadMinutes])
        assert(defaults.array(forKey: "calendar_recording_reminder_lead_minutes_list") as? [Int] == [CalendarRecordingReminderScheduler.defaultLeadMinutes])
    }

    private static func testGoogleCalendarStoredCustomOAuthCredentialsAreIgnored() async {
        resetDefaults()
        let customClientID = "custom-client-id.apps.googleusercontent.com"
        UserDefaults.standard.set(customClientID, forKey: "google_calendar_client_id")

        let configuration = await MainActor.run {
            makeAppState().googleCalendarOAuthConfiguration
        }

        assert(!configuration.usesCustomCredentials)
        assert(configuration.clientID != customClientID)
    }

    private static func testGoogleCalendarRefreshMarksNeedsReconnectWhenTokenMissing() async {
        resetDefaults()
        let selectedCalendarIDs: Set<String> = ["primary"]
        UserDefaults.standard.set(try! JSONEncoder().encode(Array(selectedCalendarIDs).sorted()), forKey: "google_calendar_selected_ids")
        UserDefaults.standard.set(
            Data(#"{"accountEmail":"user@example.com"}"#.utf8),
            forKey: "google_calendar_connection_metadata"
        )
        let originalTokenLoader = AppState.googleCalendarTokenLoader
        defer {
            AppState.googleCalendarTokenLoader = originalTokenLoader
        }
        AppState.googleCalendarTokenLoader = { _, _ in nil }

        let appState = makeAppState()
        await appState.loadGoogleCalendars(force: true)

        assert(!appState.googleCalendarAccounts.isEmpty)
        assert(appState.googleCalendarAccounts.first?.email == "user@example.com")
        assert(appState.googleCalendarAccounts[0].selectedCalendarIDs == selectedCalendarIDs)
        assert(appState.googleCalendarAccounts[0].health.status == .needsReconnect)
        assert(appState.googleCalendarAccounts[0].health.affectedFeature == .calendarList)
    }

    /// A Keychain that can't be read right now (after wake, while locked)
    /// says nothing of the account: no reconnect notice (#1021).
    private static func testGoogleCalendarUnreadableKeychainIsNotReconnect() async {
        resetDefaults()
        let selectedCalendarIDs: Set<String> = ["primary"]
        UserDefaults.standard.set(try! JSONEncoder().encode(Array(selectedCalendarIDs).sorted()), forKey: "google_calendar_selected_ids")
        UserDefaults.standard.set(
            Data(#"{"accountEmail":"user@example.com"}"#.utf8),
            forKey: "google_calendar_connection_metadata"
        )
        let originalTokenLoader = AppState.googleCalendarTokenLoader
        defer {
            AppState.googleCalendarTokenLoader = originalTokenLoader
        }
        AppState.googleCalendarTokenLoader = { _, _ in
            throw GoogleCalendarTokenStore.Locked(status: -25308)
        }

        let appState = makeAppState()
        await appState.loadGoogleCalendars(force: true)

        assert(!appState.googleCalendarAccounts.isEmpty)
        assert(appState.googleCalendarAccounts[0].health.status != .needsReconnect, "an unreadable Keychain isn't a reason to reconnect")
        assert(GoogleCalendarFetchFailure.of(GoogleCalendarTokenStore.Locked(status: -25308), isOnline: { true }) == .cancelled)
        assert(appState.googleCalendarAccounts[0].health.status != .offline, "a locked Keychain isn't the network")
        // Only a locked Keychain passes; a save failure is still a failure.
        assert(GoogleCalendarTokenStore.isLockedStatus(-25308) && !GoogleCalendarTokenStore.isLockedStatus(-128))
        assert(GoogleCalendarFetchFailure.of(GoogleCalendarTokenStore.KeychainError(status: -25299), isOnline: { true }) == .failed)
    }

    private static func testGoogleCalendarRefreshMarksNeedsReconnectWhenRefreshTokenIsMissing() async {
        resetDefaults()
        UserDefaults.standard.set("client-id.apps.googleusercontent.com", forKey: "google_calendar_client_id")
        UserDefaults.standard.set(
            Data(#"{"accountEmail":"user@example.com"}"#.utf8),
            forKey: "google_calendar_connection_metadata"
        )
        let originalTokenLoader = AppState.googleCalendarTokenLoader
        defer {
            AppState.googleCalendarTokenLoader = originalTokenLoader
        }
        AppState.googleCalendarTokenLoader = { _, _ in
            GoogleCalendarOAuthToken(accessToken: "expired-token", refreshToken: nil, expiresAt: Date(timeIntervalSince1970: 0), accountEmail: "user@example.com")
        }

        let appState = makeAppState()
        await appState.loadGoogleCalendars(force: true)

        assert(!appState.googleCalendarAccounts.isEmpty)
        assert(appState.googleCalendarAccounts[0].health.status == .needsReconnect)
        assert(appState.googleCalendarAccounts[0].health.affectedFeature == .calendarList)
    }

    private static func testGoogleCalendarReconnectErrorClassificationSeparatesClientConfigurationFailures() {
        assert(AppState.isGoogleCalendarReconnectError(GoogleCalendarAuthService.OAuthError.response("invalid_grant", "Bad refresh token")))
        assert(!AppState.isGoogleCalendarReconnectError(GoogleCalendarAuthService.OAuthError.response("invalid_client", "Bad client")))
        assert(!AppState.isGoogleCalendarReconnectError(GoogleCalendarAuthService.OAuthError.response("unauthorized_client", "Unauthorized client")))
    }

    private static func testGoogleCalendarHealthyDoesNotClearDifferentFeatureFailure() async {
        resetDefaults()
        UserDefaults.standard.set(
            Data(#"{"accountEmail":"user@example.com"}"#.utf8),
            forKey: "google_calendar_connection_metadata"
        )
        let appState = makeAppState()
        await MainActor.run {
            appState.markGoogleCalendarTemporarilyUnavailable(
                accountKey: appState.googleCalendarAccounts[0].id,
                feature: .recordingReminders,
                message: "Reminder refresh failed"
            )
            appState.markGoogleCalendarHealthy(accountKey: appState.googleCalendarAccounts[0].id, feature: .recordingMatch)
        }

        assert(appState.googleCalendarAccounts[0].health.status == .temporaryFailure)
        assert(appState.googleCalendarAccounts[0].health.affectedFeature == .recordingReminders)
        assert(appState.googleCalendarAccounts[0].lastErrorMessage == "Reminder refresh failed")
    }

    private static func testGoogleCalendarHealthCheckRunsForConnectedMetadataWithoutSelectedCalendars() async {
        resetDefaults()
        UserDefaults.standard.set(
            Data(#"{"accountEmail":"user@example.com"}"#.utf8),
            forKey: "google_calendar_connection_metadata"
        )
        let originalTokenLoader = AppState.googleCalendarTokenLoader
        defer {
            AppState.googleCalendarTokenLoader = originalTokenLoader
        }
        AppState.googleCalendarTokenLoader = { _, _ in nil }

        let appState = makeAppState()
        await appState.startGoogleCalendarHealthCheck()
        await waitUntil { appState.googleCalendarAccounts[0].health.status == .needsReconnect }

        assert(appState.googleCalendarAccounts[0].health.status == .needsReconnect)
    }

    private static func testGoogleCalendarRefreshMarksTemporaryFailureWhenCalendarListFails() async {
        resetDefaults()
        UserDefaults.standard.set("client-id.apps.googleusercontent.com", forKey: "google_calendar_client_id")
        UserDefaults.standard.set(
            Data(#"{"accountEmail":"user@example.com"}"#.utf8),
            forKey: "google_calendar_connection_metadata"
        )
        let originalTokenLoader = AppState.googleCalendarTokenLoader
        let originalServiceFactory = AppState.googleCalendarServiceFactory
        defer {
            AppState.googleCalendarTokenLoader = originalTokenLoader
            AppState.googleCalendarServiceFactory = originalServiceFactory
        }
        AppState.googleCalendarTokenLoader = { _, _ in
            GoogleCalendarOAuthToken(accessToken: "access-token", refreshToken: "refresh-token", expiresAt: Date().addingTimeInterval(3600), accountEmail: "user@example.com")
        }
        AppState.googleCalendarServiceFactory = {
            GoogleCalendarService { _ in throw CalendarListFailure() }
        }

        let appState = makeAppState()
        await appState.loadGoogleCalendars(force: true)

        assert(!appState.googleCalendarAccounts.isEmpty)
        assert(appState.googleCalendarAccounts[0].health.status == .temporaryFailure)
        assert(appState.googleCalendarAccounts[0].health.affectedFeature == .calendarList)
    }

    private static func testGoogleCalendarRefreshMarksHealthyWhenCalendarListLoads() async {
        resetDefaults()
        UserDefaults.standard.set("client-id.apps.googleusercontent.com", forKey: "google_calendar_client_id")
        UserDefaults.standard.set(
            Data(#"{"accountEmail":"user@example.com"}"#.utf8),
            forKey: "google_calendar_connection_metadata"
        )
        let originalTokenLoader = AppState.googleCalendarTokenLoader
        let originalServiceFactory = AppState.googleCalendarServiceFactory
        defer {
            AppState.googleCalendarTokenLoader = originalTokenLoader
            AppState.googleCalendarServiceFactory = originalServiceFactory
        }
        AppState.googleCalendarTokenLoader = { _, _ in
            GoogleCalendarOAuthToken(accessToken: "access-token", refreshToken: "refresh-token", expiresAt: Date().addingTimeInterval(3600), accountEmail: "user@example.com")
        }
        AppState.googleCalendarServiceFactory = {
            GoogleCalendarService { request in
                let data = Data("""
                {"items":[{"id":"primary","summary":"Work","primary":true,"accessRole":"owner"}]}
                """.utf8)
                return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }

        let appState = makeAppState()
        await appState.loadGoogleCalendars(force: true)

        assert(!appState.googleCalendarAccounts.isEmpty)
        assert(appState.googleCalendarAccounts[0].health.status == .healthy)
        assert(appState.googleCalendarAccounts[0].health.affectedFeature == .calendarList)
        assert(appState.googleCalendarAccounts[0].lastErrorMessage == nil)
        assert(appState.availableGoogleCalendarsByAccount.values.flatMap { $0 }.map(\.id) == ["primary"])
    }

    private static func requireHistoryItem(
        withID id: UUID,
        in history: [PipelineHistoryItem]
    ) throws -> PipelineHistoryItem {
        guard let item = history.first(where: { $0.id == id }) else {
            throw AppStateTranscriptionConfigurationTestError.missingHistoryItem
        }
        return item
    }

    private static func waitUntil(
        timeoutNanoseconds: UInt64 = 1_000_000_000,
        condition: @escaping () -> Bool
    ) async {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        assertionFailure("Timed out waiting for condition")
    }

    private enum AppStateTranscriptionConfigurationTestError: Error {
        case missingHistoryItem
    }

    private struct CalendarListFailure: Error {}

    private static func connectGoogleForTest(
        transport: @escaping GoogleCalendarService.Transport
    ) -> () -> Void {
        resetDefaults()
        UserDefaults.standard.set("client-id.apps.googleusercontent.com", forKey: "google_calendar_client_id")
        UserDefaults.standard.set(
            Data(#"{"accountEmail":"user@example.com"}"#.utf8),
            forKey: "google_calendar_connection_metadata"
        )
        let originalTokenLoader = AppState.googleCalendarTokenLoader
        let originalServiceFactory = AppState.googleCalendarServiceFactory
        AppState.googleCalendarTokenLoader = { _, _ in
            GoogleCalendarOAuthToken(accessToken: "access-token", refreshToken: "refresh-token", expiresAt: Date().addingTimeInterval(3600), accountEmail: "user@example.com")
        }
        AppState.googleCalendarServiceFactory = { GoogleCalendarService(transport: transport) }
        return {
            AppState.googleCalendarTokenLoader = originalTokenLoader
            AppState.googleCalendarServiceFactory = originalServiceFactory
        }
    }

    /// A connection from before #929 learns its account from its first
    /// calendar list: one row under the address, the same selection, the
    /// token moved to the address's Keychain item and the old one deleted.
    private static func testLegacyConnectionIsFiledUnderItsAccount() async {
        let restore = connectGoogleForTest { request in
            let body = Data(#"{"items":[{"id":"User@Example.com","summary":"Me","primary":true},{"id":"team-cal","summary":"Team"}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        defer { restore() }
        UserDefaults.standard.set(Data(#"["team-cal"]"#.utf8), forKey: "google_calendar_selected_ids")
        let appState = makeAppState()
        final class Calls: @unchecked Sendable { var items: [String] = [] }
        let calls = Calls()
        AppState.googleCalendarTokenKeychain = GoogleCalendarTokenKeychain(
            save: { _, account in calls.items.append("save \(account)") },
            delete: { account in calls.items.append("delete \(account)") }
        )
        assert(appState.googleCalendarAccounts.map(\.id) == ["legacy"])
        await appState.loadGoogleCalendars(force: true)
        let (ids, selected, calendars) = await MainActor.run {
            (appState.googleCalendarAccounts.map(\.id),
             appState.googleCalendarAccounts.first?.selectedCalendarIDs,
             appState.availableGoogleCalendars(accountKey: "user@example.com").map(\.id))
        }
        assert(ids == ["user@example.com"], "\(ids)")
        assert(selected == ["team-cal"])
        assert(calendars == ["User@Example.com", "team-cal"])
        assert(calls.items == ["save oauth-token.user@example.com", "delete oauth-token"], "\(calls.items)")
        assert(GoogleCalendarAccountRecord.load(from: .standard)?.map(\.id) == ["user@example.com"])
    }

    /// A calendar-list read that started before a new sign-in for the same
    /// account and failed after it leaves the new sign-in's status alone
    /// (#929 review).
    private static func testStaleListReadDoesNotOverwriteNewSignIn() async {
        let (entered, enter) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        let restore = connectGoogleForTest { _ in
            enter.yield()
            for await _ in released { break }
            throw URLError(.badServerResponse)
        }
        defer { restore() }
        let record = GoogleCalendarAccountRecord(id: "user@example.com", email: "user@example.com", selectedCalendarIDs: ["user@example.com"])
        GoogleCalendarAccountRecord.save([record], to: .standard)
        let appState = makeAppState()
        let load = Task { await appState.loadGoogleCalendars(accountKey: "user@example.com", force: true) }
        for await _ in entered { break }
        await MainActor.run {
            let token = GoogleCalendarOAuthToken(accessToken: "new-access", refreshToken: "synthetic-refresh", expiresAt: Date().addingTimeInterval(3600), accountEmail: "user@example.com")
            let calendars = [GoogleCalendarInfo(id: "user@example.com", summary: "Me", summaryOverride: nil, primary: true, accessRole: "owner")]
            try? appState.adoptGoogleSignIn(token: token, calendars: calendars, accountKey: "user@example.com", email: "user@example.com", replacing: "user@example.com", isSignIn: true)
        }
        release.finish()
        await load.value
        let health = await MainActor.run { appState.googleCalendarAccounts[0].health.status }
        assert(health == .healthy, "the older read's failure must not replace the new sign-in's status, got \(health)")
        let signIns = await MainActor.run { appState.googleSignInCount }
        assert(signIns == 1, "a finished sign-in is counted, so the import sheet reads again")
    }

    /// A token refreshed while its account was disconnected must not put
    /// the Keychain item back (#929 review).
    private static func testRefreshedTokenIsNotSavedAfterDisconnect() async {
        let restore = connectGoogleForTest { request in
            let body = Data(#"{"items":[{"id":"user@example.com","summary":"Me","primary":true}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let originalLoader = AppState.googleCalendarTokenLoader
        let originalRefresher = AppState.googleCalendarTokenRefresher
        let originalSaver = AppState.googleCalendarRefreshedTokenSaver
        defer {
            restore()
            AppState.googleCalendarTokenLoader = originalLoader
            AppState.googleCalendarTokenRefresher = originalRefresher
            AppState.googleCalendarRefreshedTokenSaver = originalSaver
        }
        AppState.googleCalendarTokenLoader = { _, _ in
            GoogleCalendarOAuthToken(accessToken: "old-access", refreshToken: "synthetic-refresh", expiresAt: Date(timeIntervalSince1970: 0), accountEmail: nil)
        }
        let (entered, enter) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        AppState.googleCalendarTokenRefresher = { token, _ in
            enter.yield()
            for await _ in released { break }
            return GoogleCalendarOAuthToken(accessToken: "new-access", refreshToken: token.refreshToken, expiresAt: Date().addingTimeInterval(3600), accountEmail: nil)
        }
        final class Saves: @unchecked Sendable { var keys: [String] = [] }
        let saves = Saves()
        AppState.googleCalendarRefreshedTokenSaver = { _, accountKey, _ in saves.keys.append(accountKey) }
        let appState = makeAppState()
        let key = await MainActor.run { appState.googleCalendarAccounts[0].id }
        let load = Task { await appState.loadGoogleCalendars(force: true) }
        for await _ in entered { break }
        await MainActor.run { appState.disconnectGoogleCalendar(accountKey: key) }
        release.finish()
        await load.value
        assert(saves.keys.isEmpty, "a disconnected account's refreshed token is dropped, got \(saves.keys)")
        assert(appState.googleCalendarAccounts.isEmpty)
    }

    struct KeychainRefused: Error {}

    /// A Keychain that won't delete the token leaves the account listed
    /// with a note, so Disconnect can be tried again (CodeRabbit #930).
    private static func testDisconnectKeepsTheAccountWhenTheTokenStays() async {
        let restore = connectGoogleForTest { _ in throw URLError(.notConnectedToInternet) }
        defer { restore() }
        let appState = makeAppState()
        AppState.googleCalendarTokenKeychain = GoogleCalendarTokenKeychain(save: { _, _ in }, delete: { _ in throw KeychainRefused() })
        let key = await MainActor.run { appState.googleCalendarAccounts[0].id }
        // A sign-in note, which shows under the row beside any status
        // message, unlike the account's own error (CodeRabbit #930).
        await MainActor.run { appState.disconnectGoogleCalendar(accountKey: key) }
        let (ids, message) = await MainActor.run { (appState.googleCalendarAccounts.map(\.id), appState.googleSignInMessage) }
        assert(ids == [key], "the account stays while its token does, got \(ids)")
        assert(message == GoogleSignInMessage(accountKey: key, text: "Quill couldn't remove this account's sign-in from the Keychain. Try Disconnect again."), "\(String(describing: message))")
        AppState.googleCalendarTokenKeychain = GoogleCalendarTokenKeychain(save: { _, _ in }, delete: { _ in })
    }

    /// A sign-in that lands while the old token is being read makes that
    /// token's refresh out of date, so it can't overwrite the new one
    /// (CodeRabbit #930).
    private static func testRefreshOfTokenReadBeforeSignInIsNotSaved() async {
        let restore = connectGoogleForTest { request in
            let body = Data(#"{"items":[{"id":"user@example.com","summary":"Me","primary":true}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let originalLoader = AppState.googleCalendarTokenLoader
        let originalRefresher = AppState.googleCalendarTokenRefresher
        let originalSaver = AppState.googleCalendarRefreshedTokenSaver
        defer {
            restore()
            AppState.googleCalendarTokenLoader = originalLoader
            AppState.googleCalendarTokenRefresher = originalRefresher
            AppState.googleCalendarRefreshedTokenSaver = originalSaver
        }
        let record = GoogleCalendarAccountRecord(id: "user@example.com", email: "user@example.com", selectedCalendarIDs: ["user@example.com"])
        GoogleCalendarAccountRecord.save([record], to: .standard)
        let appState = makeAppState()
        final class State: @unchecked Sendable { var signedIn = false; var saves: [String] = [] }
        let state = State()
        // The new sign-in finishes while the old token is read.
        AppState.googleCalendarTokenLoader = { _, _ in
            if !state.signedIn {
                state.signedIn = true
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        let token = GoogleCalendarOAuthToken(accessToken: "new-access", refreshToken: "new-refresh", expiresAt: Date().addingTimeInterval(3600), accountEmail: "user@example.com")
                        let calendars = [GoogleCalendarInfo(id: "user@example.com", summary: "Me", summaryOverride: nil, primary: true, accessRole: "owner")]
                        try? appState.adoptGoogleSignIn(token: token, calendars: calendars, accountKey: "user@example.com", email: "user@example.com", replacing: "user@example.com", isSignIn: true)
                    }
                }
            }
            return GoogleCalendarOAuthToken(accessToken: "old-access", refreshToken: "old-refresh", expiresAt: Date(timeIntervalSince1970: 0), accountEmail: nil)
        }
        AppState.googleCalendarTokenRefresher = { token, _ in
            GoogleCalendarOAuthToken(accessToken: "refreshed-old", refreshToken: token.refreshToken, expiresAt: Date().addingTimeInterval(3600), accountEmail: nil)
        }
        AppState.googleCalendarRefreshedTokenSaver = { _, accountKey, _ in state.saves.append(accountKey) }
        await appState.loadGoogleCalendars(accountKey: "user@example.com", force: true)
        assert(state.signedIn)
        assert(state.saves.isEmpty, "the old token's refresh must not replace the new sign-in, got \(state.saves)")
    }

    private static func testGoogleCalendarRefreshMarksOfflineWithoutNetwork() async {
        let restore = connectGoogleForTest { _ in throw URLError(.notConnectedToInternet) }
        defer { restore() }
        let appState = makeAppState()
        await appState.loadGoogleCalendars(force: true)
        assert(appState.googleCalendarAccounts[0].health.status == .offline)
        assert(appState.googleCalendarAccounts[0].lastErrorMessage == nil, "offline is not an error to show")
    }

    private static func testGoogleCalendarSuccessClearsOffline() async {
        resetDefaults()
        // Status is kept per account (#929).
        UserDefaults.standard.set(Data(#"{"accountEmail":"user@example.com"}"#.utf8), forKey: "google_calendar_connection_metadata")
        let appState = makeAppState()
        await MainActor.run {
            appState.markGoogleCalendarOffline(accountKey: appState.googleCalendarAccounts[0].id, feature: .recordingReminders)
            appState.markGoogleCalendarHealthy(accountKey: appState.googleCalendarAccounts[0].id, feature: .calendarList)
        }
        assert(appState.googleCalendarAccounts[0].health.status == .healthy, "any success means the network is back")
    }

    /// Offline didn't check anything: "Last checked" stays the last time
    /// Google was actually read.
    private static func testGoogleCalendarOfflineKeepsLastCheckedTime() async {
        resetDefaults()
        // Status is kept per account (#929).
        UserDefaults.standard.set(Data(#"{"accountEmail":"user@example.com"}"#.utf8), forKey: "google_calendar_connection_metadata")
        let appState = makeAppState()
        await MainActor.run { appState.markGoogleCalendarHealthy(accountKey: appState.googleCalendarAccounts[0].id, feature: .calendarList) }
        let checkedAt = appState.googleCalendarAccounts[0].health.checkedAt
        assert(checkedAt != nil)
        try? await Task.sleep(nanoseconds: 20_000_000)
        await MainActor.run { appState.markGoogleCalendarOffline(accountKey: appState.googleCalendarAccounts[0].id, feature: .recordingReminders) }
        assert(appState.googleCalendarAccounts[0].health.status == .offline)
        assert(appState.googleCalendarAccounts[0].health.checkedAt == checkedAt)
    }

    /// Opening the Calendar tab reads the calendar list only when it
    /// hasn't been read yet; after that the scheduled refresh and the
    /// refresh button keep it current.
    private static func testCalendarTabLoadsGoogleCalendarsOnlyOnce() async {
        final class Counter: @unchecked Sendable { var requests = 0 }
        let counter = Counter()
        let restore = connectGoogleForTest { request in
            // Only list reads: events fetched by the reminder refresh it
            // schedules aren't what this counts.
            if request.url?.path.contains("calendarList") == true { counter.requests += 1 }
            let body = Data(#"{"items":[{"id":"primary","summary":"Work"}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        defer { restore() }
        let appState = makeAppState()
        await appState.loadGoogleCalendarsIfNeeded()
        let afterFirst = counter.requests
        assert(afterFirst > 0, "the first visit reads the list")
        assert(!appState.availableGoogleCalendarsByAccount.values.flatMap { $0 }.isEmpty)
        await appState.loadGoogleCalendarsIfNeeded()
        assert(counter.requests == afterFirst, "a later visit doesn't ask Google again")
    }

    /// A problem shown for Google is checked again when the tab opens.
    private static func testCalendarTabRechecksGoogleAfterAProblem() async {
        final class Counter: @unchecked Sendable { var requests = 0 }
        let counter = Counter()
        let restore = connectGoogleForTest { request in
            if request.url?.path.contains("calendarList") == true { counter.requests += 1 }
            let body = Data(#"{"items":[{"id":"primary","summary":"Work"}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        defer { restore() }
        let appState = makeAppState()
        await appState.loadGoogleCalendarsIfNeeded()
        let afterFirst = counter.requests
        await MainActor.run { appState.markGoogleCalendarOffline(accountKey: appState.googleCalendarAccounts[0].id, feature: .calendarList) }
        await appState.loadGoogleCalendarsIfNeeded()
        assert(counter.requests == afterFirst + 1, "a problem is checked again")
        assert(appState.googleCalendarAccounts[0].health.status == .healthy)
    }

    /// When the sign-in can't be renewed, the saved Google events aren't
    /// reused: they were never confirmed after that.
    private static func testFailedTokenDropsSavedGoogleEvents() async {
        final class Counter: @unchecked Sendable { var requests = 0 }
        let counter = Counter()
        let restore = connectGoogleForTest { request in
            counter.requests += 1
            let body = Data(#"{"items":[]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let start = Date(), end = Date().addingTimeInterval(3600)
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        assert(counter.requests == 1)
        let loader = AppState.googleCalendarTokenLoader
        AppState.googleCalendarTokenLoader = { _, _ in nil }
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        AppState.googleCalendarTokenLoader = loader
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end, reusingGoogleEvents: true)
        assert(counter.requests == 2, "the Apple-only refresh asks Google rather than reusing unconfirmed events")
    }

    /// A problem another feature hit isn't cleared by reading the list,
    /// so opening the tab doesn't ask Google for it every time.
    private static func testCalendarTabSkipsProblemsAListReadCantClear() async {
        final class Counter: @unchecked Sendable { var requests = 0 }
        let counter = Counter()
        let restore = connectGoogleForTest { request in
            if request.url?.path.contains("calendarList") == true { counter.requests += 1 }
            let body = Data(#"{"items":[{"id":"primary","summary":"Work"}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        defer { restore() }
        let appState = makeAppState()
        await appState.loadGoogleCalendarsIfNeeded()
        let afterFirst = counter.requests
        await MainActor.run {
            appState.markGoogleCalendarTemporarilyUnavailable(accountKey: appState.googleCalendarAccounts[0].id, feature: .recordingMatch, message: "Synthetic failure")
        }
        await appState.loadGoogleCalendarsIfNeeded()
        assert(counter.requests == afterFirst, "a list read can't clear a recording-match problem")
    }

    /// After a failed attempt, offline has no real check time to show.
    private static func testOfflineAfterAFailureShowsNoCheckTime() async {
        resetDefaults()
        // Status is kept per account (#929).
        UserDefaults.standard.set(Data(#"{"accountEmail":"user@example.com"}"#.utf8), forKey: "google_calendar_connection_metadata")
        let appState = makeAppState()
        await MainActor.run {
            appState.markGoogleCalendarTemporarilyUnavailable(accountKey: appState.googleCalendarAccounts[0].id, feature: .recordingReminders, message: "Synthetic failure")
            appState.markGoogleCalendarOffline(accountKey: appState.googleCalendarAccounts[0].id, feature: .recordingReminders)
        }
        assert(appState.googleCalendarAccounts[0].health.status == .offline)
        assert(appState.googleCalendarAccounts[0].health.checkedAt == nil, "a failed attempt isn't a check")
    }

    /// A reminder refresh replaced by a newer one is cancelled mid-fetch;
    /// it must not flash a refresh issue (#474).
    private static func testCancelledReminderFetchLeavesHealthAlone() async {
        let restore = connectGoogleForTest { _ in throw URLError(.cancelled) }
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let before = appState.googleCalendarAccounts[0].health
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: Date(), timeMax: Date().addingTimeInterval(3600))
        assert(appState.googleCalendarAccounts[0].health == before)
    }

    /// Refreshing after an Apple Calendar change reuses the Google events
    /// just fetched instead of asking Google again.
    private static func testAppleOnlyRefreshReusesGoogleEvents() async {
        final class Counter: @unchecked Sendable { var requests = 0 }
        let counter = Counter()
        let restore = connectGoogleForTest { request in
            counter.requests += 1
            let body = Data(#"{"items":[]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let start = Date(), end = Date().addingTimeInterval(3600)
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        assert(counter.requests == 1)
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end, reusingGoogleEvents: true)
        assert(counter.requests == 1, "an Apple-only refresh doesn't ask Google")
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        assert(counter.requests == 2, "the next regular refresh does")
    }

    final class GoogleTransportStub: @unchecked Sendable {
        var requests = 0
        var fails = false
        var transport: GoogleCalendarService.Transport {
            { [self] request in
                requests += 1
                let status = fails ? 500 : 200
                return (Data(#"{"items":[]}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
        }
    }

    /// Google events saved for another selection aren't reused: a newly
    /// ticked calendar must get its reminders.
    private static func testReusedGoogleEventsMustMatchTheSelection() async {
        let stub = GoogleTransportStub()
        let restore = connectGoogleForTest(transport: stub.transport)
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let start = Date(), end = Date().addingTimeInterval(3600)
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        await MainActor.run { appState.setGoogleCalendarSelection(["primary", "work"], accountKey: appState.googleCalendarAccounts[0].id) }
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end, reusingGoogleEvents: true)
        assert(stub.requests == 3, "both calendars are fetched")
    }

    /// Events from a fetch that failed aren't complete, so they aren't reused.
    private static func testFailedGoogleFetchIsNotReused() async {
        let stub = GoogleTransportStub()
        stub.fails = true
        let restore = connectGoogleForTest(transport: stub.transport)
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let start = Date(), end = Date().addingTimeInterval(3600)
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        stub.fails = false
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end, reusingGoogleEvents: true)
        assert(stub.requests == 2, "Google is asked again")
    }

    /// Offline, the reminder refresh keeps the selected Google calendars'
    /// reminders already scheduled rather than replacing them with Apple
    /// events alone (#929: kept by calendar, not by failing the refresh).
    private static func testOfflineReminderFetchKeepsExistingReminders() async {
        let restore = connectGoogleForTest { _ in throw URLError(.notConnectedToInternet) }
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let offline = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: Date(), timeMax: Date().addingTimeInterval(3600))
        assert(offline?.keptCalendarIDs == ["primary"], "an offline refresh must not replace reminders with Apple events alone")
    }

    /// A fresh fetch that didn't complete drops the saved events, so an
    /// Apple-only refresh can't bring back older Google data.
    private static func testIncompleteFetchDropsTheCache() async {
        let stub = GoogleTransportStub()
        let restore = connectGoogleForTest(transport: stub.transport)
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let start = Date(), end = Date().addingTimeInterval(3600)
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        stub.fails = true
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        stub.fails = false
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end, reusingGoogleEvents: true)
        assert(stub.requests == 3, "the older snapshot isn't reused")
    }

    /// Calendars that couldn't be read keep their reminders: one calendar
    /// of an account, or every account with Apple Calendar off, which must
    /// still let go of calendars no longer connected (#929 review).
    private static func testUnreadGoogleCalendarsKeepTheirReminders() async {
        final class Network: @unchecked Sendable { var failing: Set<String> = [] }
        let network = Network()
        let restore = connectGoogleForTest { request in
            let path = request.url!.absoluteString
            if network.failing.contains(where: { path.contains("/calendars/\($0)/") }) {
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!)
            }
            let body = Data(#"{"items":[{"id":"e1","summary":"Synthetic sync","start":{"dateTime":"2030-01-01T10:00:00Z"},"end":{"dateTime":"2030-01-01T11:00:00Z"}}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary", "team"], accountKey: appState.googleCalendarAccounts[0].id) }
        let start = Date(timeIntervalSince1970: 1_893_484_800)
        let end = start.addingTimeInterval(6 * 3600)
        network.failing = ["team"]
        let partial = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        assert(partial?.events.count == 1)
        assert(partial?.keptCalendarIDs == ["team"], "the calendar that failed keeps its reminders, got \(String(describing: partial?.keptCalendarIDs))")
        network.failing = ["primary", "team"]
        let none = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        assert(none != nil, "nothing read still answers, so other calendars' reminders can go")
        assert(none?.events.isEmpty == true)
        assert(none?.keptCalendarIDs == ["primary", "team"])
        // The import sheet doesn't count Google as readable when none of
        // its calendars was read (CodeRabbit #930).
        let day = await appState.calendarDayEvents(on: start)
        assert(!day.hasReadableSource, "nothing read is nothing to choose from")
        assert(day.googleFailed)
    }

    /// Offline, the last complete Google events stand in at any age, so an
    /// Apple Calendar change still reaches the reminders (#491).
    private static func testOfflineReminderRefreshUsesSavedGoogleEvents() async {
        final class Network: @unchecked Sendable { var offline = false; var requests = 0 }
        let network = Network()
        let restore = connectGoogleForTest { request in
            network.requests += 1
            if network.offline { throw URLError(.notConnectedToInternet) }
            let body = Data(#"{"items":[{"id":"e1","summary":"Synthetic sync","start":{"dateTime":"2030-01-01T10:00:00Z"},"end":{"dateTime":"2030-01-01T11:00:00Z"}}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let start = Date(timeIntervalSince1970: 1_893_484_800) // 2030-01-01 08:00 UTC
        let end = start.addingTimeInterval(6 * 3600)
        let fresh = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        assert(fresh?.events.count == 1)
        network.offline = true
        do {
            let offline = try await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
            assert(offline.events.map(\.title) == ["Synthetic sync"], "the saved Google events stand in")
        } catch {
            assertionFailure("an offline refresh with saved Google events must not fail")
        }
        let requestsWhileOffline = network.requests
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end, reusingGoogleEvents: true)
        assert(network.requests == requestsWhileOffline, "offline doesn't drop the saved events")
        // Beyond what was saved, the account's calendars keep the reminders
        // already scheduled rather than dropping later Google meetings.
        let later = start.addingTimeInterval(3 * 24 * 3600)
        let beyond = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: later, timeMax: later.addingTimeInterval(6 * 3600))
        assert(beyond?.events.isEmpty == true, "saved events that don't cover the window must not stand in")
        assert(beyond?.keptCalendarIDs == ["primary"], "its reminders are kept")
    }

    /// A dropped connection while the network path still looks up brings no
    /// network-return notice, so Google is checked again soon (#491).
    private static func testDroppedConnectionOnALiveNetworkIsCheckedAgain() async {
        final class Counter: @unchecked Sendable { var requests = 0 }
        let counter = Counter()
        let restore = connectGoogleForTest { request in
            guard request.url?.path.contains("calendarList") == true else {
                return (Data(#"{"items":[]}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            counter.requests += 1
            if counter.requests == 1 { throw URLError(.networkConnectionLost) }
            let body = Data(#"{"items":[{"id":"primary","summary":"Work"}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let delays = AppState.googleCalendarNetworkRecheckDelays
        let isEnabled = AppState.googleCalendarOfflineRecheckIsEnabled
        AppState.googleCalendarNetworkRecheckDelays = [10_000_000, 10_000_000]
        AppState.googleCalendarOfflineRecheckIsEnabled = { true }
        defer {
            AppState.googleCalendarNetworkRecheckDelays = delays
            AppState.googleCalendarOfflineRecheckIsEnabled = isEnabled
            restore()
        }
        let appState = makeAppState()
        await appState.loadGoogleCalendars(force: true)
        assert(appState.googleCalendarAccounts[0].health.status == .offline)
        await waitUntil { appState.googleCalendarAccounts[0].health.status == .healthy }
        assert(counter.requests == 2, "checked again once, without waiting for the timer")
    }

    /// A calendar-list read with a token that has no email keeps the
    /// account already known, so saved events still match it.
    private static func testListReadWithoutEmailKeepsTheAccount() async {
        let restore = connectGoogleForTest { request in
            let body = Data(#"{"items":[{"id":"primary","summary":"Work"}]}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let loader = AppState.googleCalendarTokenLoader
        AppState.googleCalendarTokenLoader = { _, _ in
            GoogleCalendarOAuthToken(accessToken: "access-token", refreshToken: "refresh-token", expiresAt: Date().addingTimeInterval(3600), accountEmail: nil)
        }
        defer {
            AppState.googleCalendarTokenLoader = loader
            restore()
        }
        let appState = makeAppState()
        await appState.loadGoogleCalendars(force: true)
        assert(appState.googleCalendarAccounts.first?.email == "user@example.com")
    }

    /// Saved Google events carry the connection's account, so a token
    /// without an email doesn't stop an Apple-only refresh reusing them.
    private static func testSavedGoogleEventsUseTheConnectionsAccount() async {
        let stub = GoogleTransportStub()
        let restore = connectGoogleForTest(transport: stub.transport)
        defer { restore() }
        let loader = AppState.googleCalendarTokenLoader
        AppState.googleCalendarTokenLoader = { _, _ in
            GoogleCalendarOAuthToken(accessToken: "access-token", refreshToken: "refresh-token", expiresAt: Date().addingTimeInterval(3600), accountEmail: nil)
        }
        defer { AppState.googleCalendarTokenLoader = loader }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        assert(appState.googleCalendarAccounts.first?.email == "user@example.com")
        let start = Date(), end = Date().addingTimeInterval(3600)
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end)
        let afterFetch = stub.requests
        _ = try? await appState.fetchCalendarRecordingReminderEvents(timeMin: start, timeMax: end, reusingGoogleEvents: true)
        assert(stub.requests == afterFetch, "an Apple-only refresh reuses them")
    }

    /// When the network may be back, reminders that failed offline are
    /// refreshed even while another feature's problem is shown (#491).
    private static func testNetworkRecheckRetriesRemindersBehindAnotherProblem() {
        assert(GoogleCalendarNetworkRecheck.next(isConnected: true, status: .temporaryFailure, remindersAwaitNetwork: true) == .reminders)
        assert(GoogleCalendarNetworkRecheck.next(isConnected: true, status: .offline, remindersAwaitNetwork: true) == .calendarList)
        assert(GoogleCalendarNetworkRecheck.next(isConnected: true, status: .healthy, remindersAwaitNetwork: false) == .nothing)
        assert(GoogleCalendarNetworkRecheck.next(isConnected: false, status: .offline, remindersAwaitNetwork: true) == .nothing)
    }

    /// Before the network monitor's first path update the network is
    /// unknown, so a Google timeout then reads as offline, not a failure.
    private static func testUnknownNetworkTimeoutIsOffline() {
        assert(!NetworkMonitor.shared.isMonitoring, "tests never start the monitor")
        assert(GoogleCalendarFetchFailure.of(URLError(.timedOut), isOnline: AppState.googleCalendarNetworkIsOnline) == .offline)
    }

    private static func testOfflineDoesNotHideAnotherFeaturesFailure() async {
        resetDefaults()
        // Status is kept per account (#929).
        UserDefaults.standard.set(Data(#"{"accountEmail":"user@example.com"}"#.utf8), forKey: "google_calendar_connection_metadata")
        let appState = makeAppState()
        await MainActor.run {
            appState.markGoogleCalendarTemporarilyUnavailable(accountKey: appState.googleCalendarAccounts[0].id, feature: .recordingMatch, message: "Server error")
            appState.markGoogleCalendarOffline(accountKey: appState.googleCalendarAccounts[0].id, feature: .recordingReminders)
        }
        assert(appState.googleCalendarAccounts[0].health.status == .temporaryFailure, "a real failure stays visible")
    }

    /// A day's events cut short by a cancelled fetch don't read as complete.
    private static func testCancelledDayFetchIsNotComplete() async {
        let restore = connectGoogleForTest { _ in throw URLError(.cancelled) }
        defer { restore() }
        let appState = makeAppState()
        await MainActor.run { appState.setGoogleCalendarSelection(["primary"], accountKey: appState.googleCalendarAccounts[0].id) }
        let result = await appState.calendarDayEvents(on: Date())
        assert(result.googleFailed)
    }

    private static func testStoppedTranscriptionSettingsSnapshotCapturesHistoryMetadata() {
        let snapshot = StoppedTranscriptionSettingsSnapshot(
            customVocabulary: "team terms",
            customSystemPrompt: "custom prompt",
            useLocalTranscription: true,
            usesJobStore: false,
            historyLocalTranscriptionModelID: "apple-speech",
            localTranscriptionModel: .find(id: "apple-speech"),
            transcriptionLanguage: .find(code: "en"),
            usedContextCapture: true,
            usedPostProcessing: false
        )

        precondition(snapshot.customVocabulary == "team terms")
        precondition(snapshot.customSystemPrompt == "custom prompt")
        precondition(snapshot.useLocalTranscription)
        precondition(snapshot.localTranscriptionModel.id == "apple-speech")
        precondition(snapshot.transcriptionLanguage.code == "en")
        precondition(snapshot.usedContextCapture)
        precondition(!snapshot.usedPostProcessing)
    }

    private static func testRetryAvailabilityRequiresStoredAudio() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            let item = retryHistoryItem(audioFileName: nil)
            precondition(appState.noteBrowserStoredAudioURL(for: item) == nil)
            precondition(appState.noteBrowserRetryAvailability(for: item) == .noAudio)
        }
    }

    private static func testRetryAvailabilityOffersSelectableCloudAlternative() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            let fileName = "retry-model-setup-\(UUID().uuidString).wav"
            let audioURL = appState.storageLayout.audioDirectory.appendingPathComponent(fileName)
            try! Data([0]).write(to: audioURL)
            defer { try? FileManager.default.removeItem(at: audioURL) }
            let item = retryHistoryItem(audioFileName: fileName)

            appState.useLocalTranscription = true
            appState.realtimeStreamingEnabled = false
            appState.useLegacyMlxWhisper = false
            appState.localTranscriptionModel = .find(
                id: "mlx-community/whisper-large-v3-turbo"
            )
            precondition(appState.currentNoteBrowserTranscriptionChoice.mode == .localWhisper)
            precondition(
                appState.noteBrowserRetryAvailability(for: item)
                    == .needsModelSelection
            )
        }
    }

    private static func testRetryAvailabilityRequiresModelSelection() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "test-api-key"
            appState.setNoteBrowserTranscriptionChoice(.appleLive)
            let fileName = "retry-model-selection-\(UUID().uuidString).wav"
            let audioURL = appState.storageLayout.audioDirectory.appendingPathComponent(fileName)
            try! Data([0]).write(to: audioURL)
            defer { try? FileManager.default.removeItem(at: audioURL) }
            let item = retryHistoryItem(audioFileName: fileName)

            precondition(appState.currentNoteBrowserTranscriptionChoice == .appleLive)
            precondition(appState.noteBrowserRetryAvailability(for: item) == .needsModelSelection)
        }
    }

    private static func testRetryAvailabilityRequiresProviderConfiguration() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "whisper-large-v3")
            )
            let fileName = "retry-provider-setup-\(UUID().uuidString).wav"
            let audioURL = appState.storageLayout.audioDirectory.appendingPathComponent(fileName)
            try! Data([0]).write(to: audioURL)
            defer { try? FileManager.default.removeItem(at: audioURL) }
            let item = retryHistoryItem(audioFileName: fileName)

            precondition(
                appState.noteBrowserRetryAvailability(for: item)
                    == .needsProviderConfiguration
            )
        }
    }

    private static func testRetryAvailabilityAsksForModelWhenTranscriptionIsOff() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "test-api-key"
            appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "whisper-large-v3")
            )
            let fileName = "retry-off-\(UUID().uuidString).wav"
            let audioURL = appState.storageLayout.audioDirectory.appendingPathComponent(fileName)
            try! Data([0]).write(to: audioURL)
            defer { try? FileManager.default.removeItem(at: audioURL) }
            let item = retryHistoryItem(audioFileName: fileName)

            precondition(appState.noteBrowserRetryAvailability(for: item) == .ready)
            appState.transcriptionEnabled = false
            // Off is record-only: the stored model is not used silently.
            precondition(appState.noteBrowserRetryAvailability(for: item) == .needsModelSelection)
            let options = appState.noteBrowserRetryOptions(for: item)
            precondition(options?.isChoiceReady(.apiStandard(modelID: "whisper-large-v3")) == true)
            precondition(appState.transcriptionEnabled == false)
        }
    }

    private static func testResolvedRetryChoiceFollowsTranscriptionOffPolicy() {
        let stored = TranscriptionBackendChoice.apiStandard(modelID: "whisper-large-v3")
        let picked = TranscriptionBackendChoice.localAI(modelID: "qwen3-asr-0.6b")
        let supported = [stored, picked]

        // On: the selected model runs, unless a model was picked for this note.
        precondition(AppState.resolvedRetryChoice(
            picked: nil, stored: stored, transcriptionEnabled: true, supportedChoices: supported
        ) == stored)
        precondition(AppState.resolvedRetryChoice(
            picked: picked, stored: stored, transcriptionEnabled: true, supportedChoices: supported
        ) == picked)
        // Off: never the stored model; only a picked one.
        precondition(AppState.resolvedRetryChoice(
            picked: nil, stored: stored, transcriptionEnabled: false, supportedChoices: supported
        ) == nil)
        precondition(AppState.resolvedRetryChoice(
            picked: picked, stored: stored, transcriptionEnabled: false, supportedChoices: supported
        ) == picked)
        // A model that can't transcribe the file is rejected.
        precondition(AppState.resolvedRetryChoice(
            picked: .appleLive, stored: stored, transcriptionEnabled: false, supportedChoices: supported
        ) == nil)
    }

    private static func testPickedRetryModelLeavesTranscriptionSettingsUnchanged() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            let rawTranscript = "선택한 모델로 전사한 문장"
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.makeRetryCloudTranscriptionDependencies = {
                successfulCloudDependencies(transcript: rawTranscript)
            }
            let fileName = "retry-picked-\(UUID().uuidString).wav"
            try writeTestWAV(
                at: environment.storageLayout.audioDirectory.appendingPathComponent(fileName)
            )
            let originalItem = retryHistoryItem(audioFileName: fileName)
            _ = try store.append(originalItem, maxCount: 10)

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await MainActor.run {
                appState.transcriptionAPIKey = "transcription-key"
                appState.transcriptionAPIURL = "https://api.example.com/openai/v1"
                appState.setNoteBrowserTranscriptionChoice(.appleLive)
                appState.transcriptionEnabled = false
                precondition(
                    appState.noteBrowserRetryAvailability(for: originalItem)
                        == .needsModelSelection
                )
                // Pick the Cloud row the picker offers for this note.
                guard let picked = appState.noteBrowserRetryOptions(for: originalItem)?
                    .supportedChoices.first(where: \.usesCloudAPI) else {
                    preconditionFailure("The picker offers a ready Cloud model")
                }
                appState.retryTranscription(item: originalItem, choice: picked)
                precondition(
                    appState.retryingItemIDs.contains(originalItem.id),
                    "A picked model starts the retry while transcription is Off"
                )
            }

            await waitUntil {
                !appState.retryingItemIDs.contains(originalItem.id)
            }
            let item = try requireHistoryItem(
                withID: originalItem.id,
                in: store.loadAllHistory()
            )
            precondition(item.rawTranscript == rawTranscript, "The picked Cloud model ran")
            await MainActor.run {
                precondition(appState.transcriptionEnabled == false, "The picker leaves transcription Off")
                precondition(appState.currentNoteBrowserTranscriptionChoice == .appleLive)
            }
        }
    }

    /// #784: only a model picked for the note is saved with the job, so a
    /// resume after a relaunch runs it; a retry on the selected model saves
    /// none, and models that keep no job save none.
    private static func testPickedRetrySavesItsModelWithTheJob() throws {
        let completion = TranscriptionCompletionSnapshot(
            postProcessingEnabled: true,
            outputLanguage: "",
            pressEnterCommandEnabled: false
        )
        let cloud = TranscriptionExecutionSnapshot.cloud(
            try CloudTranscriptionExecutionSnapshot(
                baseURL: "https://api.example.invalid/openai/v1",
                apiKey: "synthetic-key",
                model: "picked-cloud-model",
                language: nil,
                encodedUploadCeilingBytes: 20_000_000
            ),
            completion
        )
        let nativeWhisper = TranscriptionExecutionSnapshot.local(
            LocalTranscriptionExecutionSnapshot(
                model: .default,
                localWhisperPath: nil,
                useLegacyMlxWhisper: false,
                language: .find(code: "en")
            ),
            completion
        )
        let picked = TranscriptionBackendChoice.apiStandard(modelID: "picked-cloud-model")
        let selected = TranscriptionBackendChoice.apiStandard(modelID: "selected-cloud-model")
        precondition(AppState.retryPickedModelID(
            choice: picked, selected: selected, execution: cloud
        ) == "picked-cloud-model")
        precondition(AppState.retryPickedModelID(choice: nil, selected: selected, execution: cloud) == nil)
        precondition(
            AppState.retryPickedModelID(choice: picked, selected: picked, execution: cloud) == nil,
            "picking the selected model follows settings like any selected-model job"
        )
        precondition(AppState.retryPickedModelID(
            choice: .nativeWhisper(modelID: "base"),
            selected: selected,
            execution: nativeWhisper
        ) == nil)
    }

    /// The one-time sheet lists every Cloud model the Settings picker lists,
    /// and a Cloud model other than the saved one transcribes with that
    /// model and is saved with its job, so a resume runs it too.
    private static func testOneTimeSheetRunsAndSavesAnyCloudModel() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            defer { resetDefaults() }
            let rawTranscript = "synthetic other cloud model transcript"
            let otherModel = "whisper-large-v3-turbo"
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            let jobStore = CloudTranscriptionJobStore(
                jobsDirectory: environment.storageLayout.cloudTranscriptionJobsDirectory,
                temporaryRoot: environment.rootDirectory
                    .appendingPathComponent("cloud-transcription/tmp", isDirectory: true)
            )
            let fileName = "retry-other-cloud-\(UUID().uuidString).wav"
            // Over the upload ceiling, so it runs as a saved, chunked job.
            try writeChunkedTestWAV(
                at: environment.storageLayout.audioDirectory.appendingPathComponent(fileName)
            )
            let originalItem = retryHistoryItem(audioFileName: fileName)
            _ = try store.append(originalItem, maxCount: 10)
            let uploads = UploadedModelRecorder()
            let savedPicks = UploadedModelRecorder()
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.makeRetryCloudTranscriptionDependencies = {
                recordingCloudDependencies(
                    transcript: rawTranscript,
                    modelIDs: ["whisper-large-v3", otherModel],
                    uploads: uploads,
                    onUpload: {
                        let record = try? jobStore.load(historyID: originalItem.id)
                        savedPicks.record(record?.resumeModel.pickedModelID ?? "none")
                    }
                )
            }

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await MainActor.run {
                appState.transcriptionAPIKey = "transcription-key"
                // Groq's models are listed only on its address (#910); the
                // transport is stubbed, so nothing is sent.
                appState.transcriptionAPIURL = CloudProviderURL.defaultBaseURL
                appState.disablePostProcessing = true
                appState.setNoteBrowserTranscriptionChoice(
                    .apiStandard(modelID: "whisper-large-v3")
                )
                appState.transcriptionEnabled = false
                guard let options = appState.noteBrowserRetryOptions(for: originalItem) else {
                    preconditionFailure("the note's audio is on this Mac")
                }
                let cloudChoices = options.displayRows
                    .filter(\.choice.usesCloudAPI)
                    .map(\.choice)
                precondition(
                    cloudChoices == appState.standardAPIModelIDs.map {
                        .apiStandard(modelID: $0)
                    },
                    "the sheet lists the Settings picker's Cloud models"
                )
                precondition(cloudChoices.count > 1)
                precondition(
                    options.defaultChoice == .apiStandard(modelID: "whisper-large-v3"),
                    "the saved model stays the default"
                )
                let picked = TranscriptionBackendChoice.apiStandard(modelID: otherModel)
                precondition(options.isChoiceReady(picked))
                appState.retryTranscription(item: originalItem, choice: picked)
                precondition(appState.retryingItemIDs.contains(originalItem.id))
            }

            // A chunked job takes longer than the default wait.
            await waitUntil(timeoutNanoseconds: 30_000_000_000) {
                !appState.retryingItemIDs.contains(originalItem.id)
            }
            let item = try requireHistoryItem(
                withID: originalItem.id,
                in: store.loadAllHistory()
            )
            precondition(item.rawTranscript.contains(rawTranscript), "the picked Cloud model ran")
            precondition(
                !uploads.bodies.isEmpty
                    && uploads.bodies.allSatisfy { $0 == otherModel },
                "the audio went to the picked model, not the saved one"
            )
            precondition(
                !savedPicks.bodies.isEmpty
                    && savedPicks.bodies.allSatisfy { $0 == otherModel },
                "the job saved the picked model for a resume"
            )
            await MainActor.run {
                precondition(appState.transcriptionModel == "whisper-large-v3")
                precondition(appState.transcriptionEnabled == false)
            }

            // A saved job on that model offers it to the next retry; before,
            // only the saved model's row existed, so it was dropped.
            let laterID = UUID()
            let laterFileName = "\(laterID.uuidString).wav"
            let laterAudioURL = environment.storageLayout.audioDirectory
                .appendingPathComponent(laterFileName)
            try writeTestWAV(at: laterAudioURL)
            let laterRecord = try makeResumableCloudRecord(
                historyID: laterID,
                audioURL: laterAudioURL,
                model: otherModel,
                pickedModelID: otherModel
            )
            let laterSession = jobStore.beginSession(historyID: laterID)
            try jobStore.create(laterRecord, session: laterSession)
            jobStore.invalidateSession(historyID: laterID)
            let laterItem = PipelineHistoryItem(
                id: laterID,
                timestamp: Date(timeIntervalSince1970: 3),
                rawTranscript: "",
                postProcessedTranscript: "",
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: PipelineHistoryItem.cloudTranscribingStatus,
                aiProcessingOutcome: "succeeded",
                debugStatus: "Cloud transcription in progress",
                customVocabulary: "",
                audioFileName: laterFileName,
                usedLocalTranscription: false,
                usedContextCapture: false,
                usedPostProcessing: false,
                transcriptionLanguageCode: "ko"
            )
            await MainActor.run {
                precondition(
                    appState.savedJobPickedChoice(for: laterItem)
                        == .apiStandard(modelID: otherModel),
                    "a saved job's picked Cloud model is offered again"
                )
            }
        }
    }

    /// An import sheet pick of a Cloud model other than the saved one runs
    /// that model and saves it with the job, like a one-time retry (#784).
    private static func testImportSavesAPickedCloudModelWithTheJob() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            defer { resetDefaults() }
            let rawTranscript = "synthetic imported transcript"
            let otherModel = "whisper-large-v3-turbo"
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            let jobStore = CloudTranscriptionJobStore(
                jobsDirectory: environment.storageLayout.cloudTranscriptionJobsDirectory,
                temporaryRoot: environment.rootDirectory
                    .appendingPathComponent("cloud-transcription/tmp", isDirectory: true)
            )
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            let sourceURL = environment.rootDirectory.appendingPathComponent(
                "import-other-cloud-\(UUID().uuidString).wav"
            )
            try writeChunkedTestWAV(at: sourceURL)
            let uploads = UploadedModelRecorder()
            let savedPicks = UploadedModelRecorder()
            let originalImportDependencies =
                AppState.audioImportCloudTranscriptionDependenciesFactory
            defer {
                AppState.audioImportCloudTranscriptionDependenciesFactory =
                    originalImportDependencies
            }
            AppState.audioImportCloudTranscriptionDependenciesFactory = {
                recordingCloudDependencies(
                    transcript: rawTranscript,
                    modelIDs: ["whisper-large-v3", otherModel],
                    uploads: uploads,
                    onUpload: {
                        for item in store.loadAllHistory() {
                            if let record = try? jobStore.load(historyID: item.id) {
                                savedPicks.record(record.resumeModel.pickedModelID ?? "none")
                            }
                        }
                    }
                )
            }

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await MainActor.run {
                appState.transcriptionAPIKey = "transcription-key"
                // Groq's models are listed only on its address (#910); the
                // transport is stubbed, so nothing is sent.
                appState.transcriptionAPIURL = CloudProviderURL.defaultBaseURL
                appState.disablePostProcessing = true
                appState.setNoteBrowserTranscriptionChoice(
                    .apiStandard(modelID: "whisper-large-v3")
                )
                appState.importAudioFile(
                    sourceURL,
                    choice: .apiStandard(modelID: otherModel)
                )
            }

            await waitUntil(timeoutNanoseconds: 30_000_000_000) {
                store.loadAllHistory().contains { !$0.rawTranscript.isEmpty }
            }
            precondition(
                store.loadAllHistory().contains { !$0.rawTranscript.isEmpty },
                "the import finished"
            )
            precondition(
                !uploads.bodies.isEmpty
                    && uploads.bodies.allSatisfy { $0 == otherModel },
                "the import went to the picked model"
            )
            precondition(
                !savedPicks.bodies.isEmpty
                    && savedPicks.bodies.allSatisfy { $0 == otherModel },
                "the import job saved the picked model for a resume"
            )
            await MainActor.run {
                precondition(appState.transcriptionModel == "whisper-large-v3")
            }
        }
    }

    private static func testImportPickedModelIDFollowsTheRetryRule() {
        let saved = "whisper-large-v3"
        let selected = TranscriptionBackendChoice.apiStandard(modelID: saved)
        precondition(AppState.importPickedModelID(
            choice: .apiStandard(modelID: "whisper-large-v3-turbo"),
            selected: selected,
            savedCloudModelID: saved
        ) == "whisper-large-v3-turbo")
        precondition(AppState.importPickedModelID(
            choice: selected,
            selected: selected,
            savedCloudModelID: saved
        ) == nil, "the selected model follows settings")
        precondition(AppState.importPickedModelID(
            choice: .apiStandard(modelID: saved),
            selected: .apiRealtime(modelID: "synthetic-realtime-model"),
            savedCloudModelID: saved
        ) == nil, "the saved Cloud model follows settings while Realtime is selected")
        precondition(AppState.importPickedModelID(
            choice: .localAI(modelID: "synthetic-local-model"),
            selected: selected,
            savedCloudModelID: saved
        ) == "synthetic-local-model")
        precondition(AppState.importPickedModelID(
            choice: .nativeWhisper(modelID: "base"),
            selected: selected,
            savedCloudModelID: saved
        ) == nil, "Native Whisper keeps no job")
    }

    /// #784: a cloud job interrupted while running a model picked for its
    /// note resumes at startup on that model, while settings select another
    /// model and stay unchanged. A job saved without a picked model (before
    /// #784) still waits when its model isn't the selected one.
    private static func testStartupResumesAPickedCloudJobWithItsModel() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            defer { resetDefaults() }
            let pickedModel = "picked-transcribe-model"
            let rawTranscript = "synthetic picked model transcript"
            let pickedID = UUID()
            let olderID = UUID()
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            let uploadedModels = UploadedModelRecorder()
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.makeRetryCloudTranscriptionDependencies = {
                var cloud = successfulCloudDependencies(transcript: rawTranscript)
                let upload = cloud.upload
                cloud = CloudTranscriptionDependencies(
                    encodedUploadCeilingBytes: cloud.encodedUploadCeilingBytes,
                    upload: { request, body in
                        uploadedModels.record(String(decoding: body, as: UTF8.self))
                        return try await upload(request, body)
                    },
                    checkpointStore: cloud.checkpointStore,
                    progress: cloud.progress,
                    temporaryRoot: cloud.temporaryRoot,
                    sleep: cloud.sleep
                )
                return cloud
            }
            let jobStore = CloudTranscriptionJobStore(
                jobsDirectory: environment.storageLayout.cloudTranscriptionJobsDirectory,
                temporaryRoot: environment.rootDirectory
                    .appendingPathComponent("cloud-transcription/tmp", isDirectory: true)
            )
            for (historyID, picked) in [(pickedID, true), (olderID, false)] {
                let fileName = "\(historyID.uuidString).wav"
                let audioURL = environment.storageLayout.audioDirectory
                    .appendingPathComponent(fileName)
                try writeTestWAV(at: audioURL)
                _ = try store.append(PipelineHistoryItem(
                    id: historyID,
                    timestamp: Date(timeIntervalSince1970: picked ? 1 : 2),
                    rawTranscript: "",
                    postProcessedTranscript: "",
                    postProcessingPrompt: nil,
                    contextSummary: "",
                    contextScreenshotDataURL: nil,
                    contextScreenshotStatus: "No screenshot",
                    postProcessingStatus: PipelineHistoryItem.cloudTranscribingStatus,
                    aiProcessingOutcome: "succeeded",
                    debugStatus: "Cloud transcription in progress",
                    customVocabulary: "",
                    audioFileName: fileName,
                    usedLocalTranscription: false,
                    usedContextCapture: false,
                    usedPostProcessing: false,
                    transcriptionLanguageCode: "ko"
                ), maxCount: 10)
                let record = try makeResumableCloudRecord(
                    historyID: historyID,
                    audioURL: audioURL,
                    model: pickedModel,
                    pickedModelID: picked ? pickedModel : nil
                )
                let session = jobStore.beginSession(historyID: historyID)
                try jobStore.create(record, session: session)
                jobStore.invalidateSession(historyID: historyID)
            }

            let defaults = UserDefaults.standard
            defaults.set(true, forKey: "hasCompletedSetup")
            defaults.set(true, forKey: "transcription_enabled")
            defaults.set(false, forKey: "use_local_transcription")
            defaults.set(true, forKey: "disable_post_processing")
            defaults.set("whisper-large-v3", forKey: "transcription_model")
            defaults.set("ko", forKey: "transcription_language")
            let credentialStore = CredentialStore(
                layout: environment.dependencies.credentialStorageLayout
            )
            try credentialStore.save("transcription-key", account: "transcription_api_key")
            try credentialStore.save("http://127.0.0.1:1", account: "transcription_api_url")

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await waitUntil(timeoutNanoseconds: 3_000_000_000) {
                store.loadAllHistory().contains {
                    $0.id == pickedID && $0.debugStatus == "Resumed after relaunch"
                }
            }
            let resumed = try requireHistoryItem(withID: pickedID, in: store.loadAllHistory())
            precondition(resumed.rawTranscript == rawTranscript, "the picked job resumed")
            precondition(
                !uploadedModels.bodies.isEmpty
                    && uploadedModels.bodies.allSatisfy { $0.contains(pickedModel) }
                    && !uploadedModels.bodies.contains { $0.contains("whisper-large-v3") },
                "the picked job ran its own model, not the selected one"
            )
            let older = try requireHistoryItem(withID: olderID, in: store.loadAllHistory())
            precondition(
                older.debugStatus != "Resumed after relaunch",
                "a job saved without a picked model waits as before"
            )
            precondition(
                (try? jobStore.load(historyID: olderID)) != nil,
                "the older job stays saved for a retry"
            )
            // A retry without a pick continues a saved one-time job on its
            // picked model; an older job without one uses the selected model.
            let laterID = UUID()
            let laterFileName = "\(laterID.uuidString).wav"
            let laterAudioURL = environment.storageLayout.audioDirectory
                .appendingPathComponent(laterFileName)
            try writeTestWAV(at: laterAudioURL)
            let laterRecord = try makeResumableCloudRecord(
                historyID: laterID,
                audioURL: laterAudioURL,
                pickedModelID: "whisper-large-v3"
            )
            let laterSession = jobStore.beginSession(historyID: laterID)
            try jobStore.create(laterRecord, session: laterSession)
            jobStore.invalidateSession(historyID: laterID)
            let laterItem = PipelineHistoryItem(
                id: laterID,
                timestamp: Date(timeIntervalSince1970: 3),
                rawTranscript: "",
                postProcessedTranscript: "",
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: PipelineHistoryItem.cloudTranscribingStatus,
                aiProcessingOutcome: "succeeded",
                debugStatus: "Cloud transcription in progress",
                customVocabulary: "",
                audioFileName: laterFileName,
                usedLocalTranscription: false,
                usedContextCapture: false,
                usedPostProcessing: false,
                transcriptionLanguageCode: "ko"
            )
            await MainActor.run {
                precondition(
                    appState.savedJobPickedChoice(for: laterItem)
                        == .apiStandard(modelID: "whisper-large-v3"),
                    "a saved one-time job offers its picked model to a retry"
                )
                precondition(
                    appState.savedJobPickedChoice(for: older) == nil,
                    "an older job without a pick retries on the selected model"
                )
                precondition(
                    appState.transcriptionModel == "whisper-large-v3",
                    "resuming never changes the selected model"
                )
            }
            precondition(defaults.string(forKey: "transcription_model") == "whisper-large-v3")
        }
    }

    private static func testRetryAvailabilityAcceptsConfiguredAPIStandard() async {
        resetDefaults()
        await MainActor.run {
            let appState = makeAppState()
            appState.apiKey = "test-api-key"
            appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "whisper-large-v3")
            )
            let fileName = "retry-ready-\(UUID().uuidString).wav"
            let audioURL = appState.storageLayout.audioDirectory.appendingPathComponent(fileName)
            try! Data([0]).write(to: audioURL)
            defer { try? FileManager.default.removeItem(at: audioURL) }
            let item = retryHistoryItem(audioFileName: fileName)

            precondition(appState.noteBrowserStoredAudioURL(for: item) == audioURL)
            precondition(appState.noteBrowserRetryAvailability(for: item) == .ready)
        }
    }

    private static func testRetryPreservesMeetingSummaryMetadata() async throws {
        resetDefaults()
        let store = PipelineHistoryStore(inMemory: true)
        let rootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "quill-retry-summary-metadata-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: rootDirectory) }
        let storageLayout = AppStateStorageLayout(rootDirectory: rootDirectory)
        try FileManager.default.createDirectory(
            at: storageLayout.audioDirectory,
            withIntermediateDirectories: true
        )
        let fileName = "retry-summary-metadata-\(UUID().uuidString).wav"
        let audioURL = storageLayout.audioDirectory.appendingPathComponent(fileName)
        try Data([0]).write(to: audioURL)

        let attempt = MeetingSummaryAttempt(
            occurredAt: Date(timeIntervalSince1970: 2_100),
            outcome: .failed,
            backendKind: .cloud,
            modelID: "summary/model",
            providerHost: "api.example.com",
            language: MeetingSummaryLanguageContext(
                requestedOutputLanguage: "",
                appliedLanguageCode: "ko",
                resolutionSource: .engineDetected
            ),
            issue: QuillUserIssueRecord(code: .meetingSummaryUnavailable)
        )
        let item = retryHistoryItem(
            audioFileName: fileName,
            spokenLanguageCode: "ko",
            spokenLanguageResolution: .engineDetected,
            meetingSummaryAttempt: attempt
        )
        _ = try store.append(item, maxCount: 10)

        var dependencies = transcriptionTestDependencies()
        dependencies.storageLayout = storageLayout
        dependencies.makePipelineHistoryStore = { _ in store }
        let configuredDependencies = dependencies
        let appState = await MainActor.run {
            AppState(dependencies: configuredDependencies)
        }

        await MainActor.run {
            appState.transcriptionAPIKey = "test-api-key"
            appState.transcriptionAPIURL = "http://127.0.0.1:1"
            appState.setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: "whisper-large-v3")
            )
            precondition(appState.noteBrowserRetryAvailability(for: item) == .ready)
            appState.retryTranscription(item: item)
        }

        await waitUntil { !appState.retryingItemIDs.contains(item.id) }

        let updated = try requireHistoryItem(withID: item.id, in: appState.pipelineHistory)
        precondition(updated.spokenLanguageCode == "ko")
        precondition(updated.spokenLanguageResolution == .engineDetected)
        precondition(updated.meetingSummaryAttempt == attempt)

        let persisted = try requireHistoryItem(
            withID: item.id,
            in: store.loadAllHistory()
        )
        precondition(persisted.spokenLanguageCode == "ko")
        precondition(persisted.spokenLanguageResolution == .engineDetected)
        precondition(persisted.meetingSummaryAttempt == attempt)
    }

    private static func testAudioImportTimeoutPreservesRawTranscriptAndFailedOutcome() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            let rawTranscript = "가져온 원본 전사문"
            let replacementTranscript = "뒤늦게 설치된 다른 전사문"
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            let sourceURL = environment.rootDirectory.appendingPathComponent(
                "import-timeout-\(UUID().uuidString).wav"
            )
            try writeTestWAV(at: sourceURL)

            let originalImportDependencies =
                AppState.audioImportCloudTranscriptionDependenciesFactory
            let originalTransport = AppState.postProcessingTransport
            defer {
                AppState.audioImportCloudTranscriptionDependenciesFactory =
                    originalImportDependencies
                AppState.postProcessingTransport = originalTransport
            }
            AppState.audioImportCloudTranscriptionDependenciesFactory = {
                successfulCloudDependencies(transcript: rawTranscript)
            }
            AppState.postProcessingTransport = { _ in
                throw URLError(.timedOut)
            }

            let configuredDependencies = dependencies
        let appState = await MainActor.run {
            AppState(dependencies: configuredDependencies)
        }
            await MainActor.run {
                appState.apiKey = "post-processing-key"
                appState.transcriptionAPIKey = "transcription-key"
                appState.transcriptionAPIURL = "https://api.example.com/openai/v1"
                appState.postProcessingBackendChoice = .cloud(
                    modelID: "provider/model"
                )
                appState.importAudioFile(
                    sourceURL,
                    choice: .apiStandard(modelID: "whisper-large-v3")
                )
                AppState.audioImportCloudTranscriptionDependenciesFactory = {
                    successfulCloudDependencies(
                        transcript: replacementTranscript
                    )
                }
                AppState.postProcessingTransport = { request in
                    let data = try JSONSerialization.data(withJSONObject: [
                        "choices": [[
                            "message": ["content": replacementTranscript]
                        ]]
                    ])
                    return (
                        data,
                        HTTPURLResponse(
                            url: request.url!,
                            statusCode: 200,
                            httpVersion: nil,
                            headerFields: nil
                        )!
                    )
                }
            }

            await waitUntil {
                appState.pipelineHistory.contains {
                    !$0.rawTranscript.isEmpty
                }
            }
            guard let item = appState.pipelineHistory.first(where: {
                !$0.rawTranscript.isEmpty
            }) else {
                throw AppStateTranscriptionConfigurationTestError
                    .missingHistoryItem
            }
            try assertTimeoutFallbackHistory(
                item,
                rawTranscript: rawTranscript
            )
            let persisted = try requireHistoryItem(
                withID: item.id,
                in: store.loadAllHistory()
            )
            try assertTimeoutFallbackHistory(
                persisted,
                rawTranscript: rawTranscript
            )
        }
    }

    private static func testRetryTimeoutPreservesRawTranscriptAndFailedOutcome() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            let rawTranscript = "재시도 원본 전사문"
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.makeRetryCloudTranscriptionDependencies = {
                successfulCloudDependencies(transcript: rawTranscript)
            }
            let fileName = "retry-timeout-\(UUID().uuidString).wav"
            let audioURL = environment.storageLayout.audioDirectory
                .appendingPathComponent(fileName)
            try writeTestWAV(at: audioURL)
            let originalItem = retryHistoryItem(
                audioFileName: fileName,
                aiProcessingOutcome: "failed:previous-processing-error"
            )
            _ = try store.append(originalItem, maxCount: 10)

            let originalTransport = AppState.postProcessingTransport
            defer {
                AppState.postProcessingTransport = originalTransport
            }
            AppState.postProcessingTransport = { _ in
                throw URLError(.timedOut)
            }

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await MainActor.run {
                appState.apiKey = "post-processing-key"
                appState.transcriptionAPIKey = "transcription-key"
                appState.transcriptionAPIURL = "https://api.example.com/openai/v1"
                appState.postProcessingBackendChoice = .cloud(
                    modelID: "provider/model"
                )
                appState.setNoteBrowserTranscriptionChoice(
                    .apiStandard(modelID: "whisper-large-v3")
                )
                precondition(
                    appState.noteBrowserRetryAvailability(for: originalItem)
                        == .ready
                )
                appState.retryTranscription(item: originalItem)
                precondition(
                    appState.retryingItemIDs.contains(originalItem.id)
                )
            }

            await waitUntil {
                !appState.retryingItemIDs.contains(originalItem.id)
            }
            let item = try requireHistoryItem(
                withID: originalItem.id,
                in: store.loadAllHistory()
            )
            try assertTimeoutFallbackHistory(
                item,
                rawTranscript: rawTranscript
            )
            await MainActor.run {
                precondition(
                    appState.lastTranscript == rawTranscript,
                    "Manual fallback delivers the durable transcript through the AppState adapter"
                )
                precondition(
                    appState.noteRetryGeneration(for: originalItem.id) == 1,
                    "durable Manual fallback advances the warning generation"
                )
            }
        }
    }

    private static func testCreatedAppStateKeepsItsRetryDependencySnapshot() async throws {
        try await AppStateTestStorage.withIsolatedStorage { firstEnvironment in
            try await AppStateTestStorage.withIsolatedStorage { secondEnvironment in
                resetDefaults()
                let firstTranscript = "첫 인스턴스의 재시도 전사문"
                let secondTranscript = "두 번째 인스턴스의 재시도 전사문"
                let firstStore = PipelineHistoryStore(
                    storeURL: firstEnvironment.storageLayout.historyStoreURL
                )
                let secondStore = PipelineHistoryStore(
                    storeURL: secondEnvironment.storageLayout.historyStoreURL
                )
                var dependencies = firstEnvironment.dependencies
                dependencies.makePipelineHistoryStore = { _ in firstStore }
                dependencies.makeRetryCloudTranscriptionDependencies = {
                    successfulCloudDependencies(transcript: firstTranscript)
                }
                let firstItem = try retryHistoryItem(
                    in: firstEnvironment.storageLayout,
                    filePrefix: "first-retry-dependency"
                )
                _ = try firstStore.append(firstItem, maxCount: 10)

                let firstDependencies = dependencies
                let firstState = await MainActor.run {
                    AppState(dependencies: firstDependencies)
                }

                dependencies.storageLayout = secondEnvironment.storageLayout
                dependencies.makePipelineHistoryStore = { _ in secondStore }
                dependencies.makeRetryCloudTranscriptionDependencies = {
                    successfulCloudDependencies(transcript: secondTranscript)
                }
                let secondItem = try retryHistoryItem(
                    in: secondEnvironment.storageLayout,
                    filePrefix: "second-retry-dependency"
                )
                _ = try secondStore.append(secondItem, maxCount: 10)
                let secondDependencies = dependencies
                let secondState = await MainActor.run {
                    AppState(dependencies: secondDependencies)
                }

                await MainActor.run {
                    for (appState, item) in [
                        (firstState, firstItem),
                        (secondState, secondItem)
                    ] {
                        appState.transcriptionAPIKey = "transcription-key"
                        appState.transcriptionAPIURL = "https://api.example.com/openai/v1"
                        appState.setNoteBrowserTranscriptionChoice(
                            .apiStandard(modelID: "whisper-large-v3")
                        )
                        appState.disablePostProcessing = true
                        precondition(
                            appState.noteBrowserRetryAvailability(for: item)
                                == .ready
                        )
                        appState.retryTranscription(item: item)
                        precondition(
                            appState.retryingItemIDs.contains(item.id)
                        )
                    }
                }

                await waitUntil {
                    !firstState.retryingItemIDs.contains(firstItem.id)
                        && !secondState.retryingItemIDs.contains(secondItem.id)
                }
                let firstPersisted = try requireHistoryItem(
                    withID: firstItem.id,
                    in: firstStore.loadAllHistory()
                )
                let secondPersisted = try requireHistoryItem(
                    withID: secondItem.id,
                    in: secondStore.loadAllHistory()
                )
                precondition(firstPersisted.rawTranscript == firstTranscript)
                precondition(secondPersisted.rawTranscript == secondTranscript)
            }
        }
    }

    private static func retryHistoryItem(
        in storageLayout: AppStateStorageLayout,
        filePrefix: String
    ) throws -> PipelineHistoryItem {
        try FileManager.default.createDirectory(
            at: storageLayout.audioDirectory,
            withIntermediateDirectories: true
        )
        let fileName = "\(filePrefix)-\(UUID().uuidString).wav"
        try writeTestWAV(
            at: storageLayout.audioDirectory.appendingPathComponent(fileName)
        )
        return retryHistoryItem(audioFileName: fileName)
    }

    /// The custom title bar areas do what the system title bar would on a
    /// double-click (#388). No real defaults are read.
    private static func testTitleBarDoubleClickFollowsSystemSetting() {
        let resolve = TitleBarDoubleClickAction.resolve
        precondition(resolve("Maximize", false) == .zoom)
        precondition(resolve("Fill", false) == .zoom)
        precondition(resolve("Minimize", false) == .minimize)
        precondition(resolve("None", true) == .none)
        precondition(resolve(nil, false) == .zoom, "Missing setting zooms, the system default")
        precondition(resolve(nil, true) == .minimize, "Older minimize flag is honored")
        precondition(resolve("Unexpected", false) == .zoom)
        precondition(resolve("Unexpected", true) == .zoom, "The older flag applies only when the setting is missing")
    }

    /// Settings shares the Note Browser's unified title bar (#399).
    private static func testSettingsWindowUsesUnifiedTitleBar() throws {
        let appDelegate = try String(contentsOfFile: "Sources/AppDelegate.swift", encoding: .utf8)
        let settingsWindow = sourceBlock(
            in: appDelegate,
            from: "private func presentSettingsWindow() {",
            to: "private func makeSetupWindow("
        )
        for expected in [
            ".fullSizeContentView",
            "window.titleVisibility = .hidden",
            "window.titlebarAppearsTransparent = true",
            "window.titlebarSeparatorStyle = .none",
            "window.toolbarStyle = .unified",
            "window.title = AppName.displayName"
        ] {
            precondition(settingsWindow.contains(expected), "Missing Settings title bar setup: \(expected)")
        }
        let settings = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        precondition(settings.contains("settingsContent(titleBarHeight: proxy.safeAreaInsets.top)"))
        precondition(settings.contains(".ignoresSafeArea(.container, edges: .top)"))
        // Drag areas cover only empty space, never a page's top buttons: the
        // sidebar strip above its first row, and the page's title band,
        // which pages start below.
        precondition(settings.contains("WindowDragArea()\n                    .frame(height: max(0, titleBarHeight - 24) + 10)"))
        precondition(settings.contains(".topScrollFade(height: Self.topFadeHeight)"), "scrolled content dissolves at the top")
        let noteBrowserFade = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        precondition(noteBrowserFade.components(separatedBy: ".topScrollFade(height: Self.contentTopFadeHeight)").count == 3, "the note transcript and summary dissolve under the header too")
        precondition(settings.contains(".environment(\\.settingsPageTopInset, Self.topFadeHeight - 8)"))
        precondition(settings.contains("private static let topFadeHeight: CGFloat = 24"))
        precondition(settings.contains("struct SettingsPageScrollView<Content: View>: View"))
        precondition(!settings.contains("WindowDragArea()\n                    .frame(height: 16)"), "no drag strip over scrollable page content")
        precondition(settings.components(separatedBy: "\n        ScrollView {\n").count == 2, "every Settings page scrolls under the title band; only the shared page scroll view uses ScrollView directly")
        precondition(!settings.contains("WindowDragArea()\n                .frame(height: titleBarHeight)"))
        let dragArea = try String(contentsOfFile: "Sources/WindowDragArea.swift", encoding: .utf8)
        precondition(dragArea.contains("switch TitleBarDoubleClickAction.current {"))
        precondition(!dragArea.contains("if event.clickCount == 2 {\n                window?.performZoom(nil)"))
    }

    /// Clearing the transcript while a cleanup retry runs: the result,
    /// cleaned from the old text, must not bring it back.
    private static func testRetryPostProcessingDropsAResultAfterTheTranscriptChanged() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            resetDefaults()
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            let originalItem = PipelineHistoryItem(
                timestamp: Date(timeIntervalSince1970: 1),
                rawTranscript: "Original words",
                postProcessedTranscript: "Original words",
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: QuillUserIssueRecord(
                    code: .postProcessingFailed,
                    context: QuillUserIssueContext(
                        operation: .postProcessing,
                        postProcessingFailureReason: .serviceRequestFailed
                    )
                ).persistedStatus,
                debugStatus: "Done",
                customVocabulary: "",
                usedLocalTranscription: true
            )
            _ = try store.append(originalItem, maxCount: 10)

            let gate = CleanupRetryGate()
            let originalTransport = AppState.postProcessingTransport
            defer { AppState.postProcessingTransport = originalTransport }
            AppState.postProcessingTransport = { request in
                await gate.markEntered()
                while !(await gate.isOpen) {
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
                let data = try JSONSerialization.data(withJSONObject: [
                    "choices": [["message": ["content": "Cleaned original words."]]]
                ])
                return (
                    data,
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            }

            let configuredDependencies = dependencies
            let appState = await MainActor.run { AppState(dependencies: configuredDependencies) }
            await MainActor.run {
                appState.apiKey = "post-processing-key"
                appState.postProcessingBackendChoice = .cloud(modelID: "provider/model")
                appState.retryPostProcessing(item: originalItem)
                precondition(appState.retryingItemIDs.contains(originalItem.id))
            }
            // Clear only once the cleanup request is in flight.
            var waited = 0
            while !(await gate.hasEntered) {
                waited += 1
                precondition(waited < 500, "The cleanup request never started")
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            await MainActor.run {
                appState.updateTranscript(id: originalItem.id, text: "")
            }
            await gate.open()
            await waitUntil(timeoutNanoseconds: 5_000_000_000) {
                !appState.retryingItemIDs.contains(originalItem.id)
            }
            let item = try requireHistoryItem(withID: originalItem.id, in: store.loadAllHistory())
            precondition(
                item.postProcessedTranscript.isEmpty && item.rawTranscript.isEmpty,
                "A cleanup retry that finishes after a clear must not bring the text back"
            )
        }
    }

    /// A cleanup that keeps one part raw stores the cleaned text as cleaned,
    /// with its warning. Retrying it never trades that text for the original:
    /// a retry that fails leaves the note, and one that cleans it all ends
    /// the warning.
    private static func testRetryPostProcessingKeepsAPartlyCleanedNote() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            resetDefaults()
            let first = "um the synthetic team reviewed the plan together"
            let second = "um the synthetic team ordered 42 chairs for the office"
            let third = "um the synthetic team booked 7 rooms for the event"
            let cleanedFirst = "The synthetic team reviewed the plan together."
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            let originalItem = PipelineHistoryItem(
                timestamp: Date(timeIntervalSince1970: 1),
                rawTranscript: first + "\n\n" + second + "\n\n" + third,
                postProcessedTranscript: first + "\n\n" + second + "\n\n" + third,
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: QuillUserIssueRecord(
                    code: .postProcessingFailed,
                    context: QuillUserIssueContext(operation: .postProcessing)
                ).persistedStatus,
                debugStatus: "Done",
                customVocabulary: "",
                usedLocalTranscription: true
            )
            _ = try store.append(originalItem, maxCount: 10)
            let configuredDependencies = dependencies
            let appState = await MainActor.run { AppState(dependencies: configuredDependencies) }
            let originalTransport = AppState.postProcessingTransport
            defer { AppState.postProcessingTransport = originalTransport }

            func retry(status: Int, secondReply: String, thirdReply: String = "The synthetic team booked 7 rooms for the event.") async throws -> PipelineHistoryItem {
                AppState.postProcessingTransport = { request in
                    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                    let data = try JSONSerialization.data(withJSONObject: [
                        "choices": [["message": ["content": body.contains("reviewed the plan")
                            ? cleanedFirst : body.contains("ordered 42") ? secondReply : thirdReply]]]
                    ])
                    return (
                        data,
                        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
                    )
                }
                let item = try requireHistoryItem(withID: originalItem.id, in: store.loadAllHistory())
                await MainActor.run {
                    appState.apiKey = "post-processing-key"
                    appState.postProcessingBackendChoice = .cloud(modelID: "provider/model")
                    appState.disablePostProcessing = false
                    appState.retryPostProcessing(item: item)
                    precondition(appState.retryingItemIDs.contains(item.id))
                }
                await waitUntil(timeoutNanoseconds: 5_000_000_000) {
                    !appState.retryingItemIDs.contains(item.id)
                }
                return try requireHistoryItem(withID: originalItem.id, in: store.loadAllHistory())
            }

            let worse = try await retry(
                status: 200, secondReply: "The synthetic team ordered chairs for the office.",
                thirdReply: "The synthetic team booked rooms for the event."
            )
            precondition(worse.userIssueRecord?.context.originalChunkCount == 2)
            let partial = try await retry(status: 200, secondReply: "The synthetic team ordered chairs for the office.")
            precondition(partial.postProcessedTranscript == cleanedFirst + "\n\n" + second + "\n\n" + "The synthetic team booked 7 rooms for the event.", "fewer originals replace more")
            precondition(partial.aiProcessingOutcome == "succeeded" && partial.usedPostProcessing, "it counts as cleaned")
            precondition(partial.userIssueRecord?.keepsPartOfOriginal == true, "and says part is the original")
            precondition(partial.userIssueRecord?.recoveryAction == .retryPostProcessing)

            let kept = try await retry(
                status: 200, secondReply: "The synthetic team ordered chairs for the office.",
                thirdReply: "The synthetic team booked rooms for the event."
            )
            precondition(kept.postProcessedTranscript == partial.postProcessedTranscript, "more originals don't replace fewer")
            precondition(kept.postProcessingStatus == partial.postProcessingStatus)

            let failed = try await retry(status: 400, secondReply: "")
            precondition(failed.postProcessedTranscript == partial.postProcessedTranscript, "a failed retry keeps it")
            precondition(failed.postProcessingStatus == partial.postProcessingStatus, "with its warning")

            let whole = try await retry(status: 200, secondReply: "The synthetic team ordered 42 chairs for the office.")
            precondition(whole.postProcessedTranscript.contains("The synthetic team ordered 42 chairs for the office."))
            precondition(whole.userIssueRecord == nil, "a whole cleanup ends the warning")
        }
    }

    /// Cleanup starts from the original, so a retry would replace what the
    /// person typed: no retry after an edit, for any cleanup warning.
    private static func testRetryPostProcessingNeverReplacesAnEdit() async throws {
        for context in [
            QuillUserIssueContext(operation: .postProcessing, originalChunkCount: 1),
            QuillUserIssueContext(operation: .postProcessing, postProcessingFailureReason: .serviceRequestFailed),
        ] {
            try await AppStateTestStorage.withIsolatedStorage { environment in
                resetDefaults()
                let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
                var dependencies = environment.dependencies
                dependencies.makePipelineHistoryStore = { _ in store }
                let item = PipelineHistoryItem(
                    timestamp: Date(timeIntervalSince1970: 1),
                    rawTranscript: "um synthetic words",
                    postProcessedTranscript: "Synthetic words",
                    postProcessingPrompt: nil,
                    contextSummary: "",
                    contextScreenshotDataURL: nil,
                    contextScreenshotStatus: "No screenshot",
                    postProcessingStatus: QuillUserIssueRecord(
                        code: context.originalChunkCount == nil ? .postProcessingFailed : .postProcessingGuardFallback,
                        context: context
                    ).persistedStatus,
                    debugStatus: "Done",
                    customVocabulary: "",
                    usedLocalTranscription: true
                )
                _ = try store.append(item, maxCount: 10)
                let configuredDependencies = dependencies
                let appState = await MainActor.run { AppState(dependencies: configuredDependencies) }
                try await MainActor.run {
                    appState.disablePostProcessing = false
                    precondition(item.userIssueRecord?.recoveryAction == .retryPostProcessing)
                    precondition(appState.postProcessingRetryBlocker(for: item) == nil, "an unedited note can retry")
                    appState.updateHistoryItemTitle(id: item.id, title: "Synthetic title")
                    precondition(appState.postProcessingRetryBlocker(for: item) == nil, "a title isn't the transcript")
                    appState.updateTranscript(id: item.id, text: "Synthetic words, edited")
                    let edited = try requireHistoryItem(withID: item.id, in: store.loadAllHistory())
                    precondition(appState.postProcessingRetryBlocker(for: edited) == .transcriptEdited)
                    appState.retryPostProcessing(item: edited)
                    precondition(!appState.retryingItemIDs.contains(item.id), "nothing starts")
                    let presentation = NoteBrowserRecoveryPresentation.presentation(
                        for: edited.userIssueRecord!,
                        actionState: NoteBrowserActionState(
                            hasStoredAudio: false, transcript: "Synthetic", retryAvailability: .noAudio
                        ),
                        isTranscriptEdited: true
                    )
                    precondition(presentation.recoveryAction == .none, "the banner stays without Retry")
                }
            }
        }
    }

    private static func testRetryPostProcessingCleansStoredTranscriptWithoutTranscribing() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            resetDefaults()
            // Engines often end the original with a line break; the retry
            // still saves its result for it.
            let rawTranscript = "그럼 다음 주 목요일에 다시 확인해요\n"
            let cleanedTranscript = "그럼 다음 주 목요일에 다시 확인해요."
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            // No audio file: a cleanup retry must not need or touch the audio.
            let transcriptFileName = "retry-post-processing-note.txt"
            let transcriptDirectory = environment.storageLayout.transcriptDirectory
            try FileManager.default.createDirectory(
                at: transcriptDirectory,
                withIntermediateDirectories: true
            )
            let transcriptFileURL = transcriptDirectory.appendingPathComponent(transcriptFileName)
            try rawTranscript.write(to: transcriptFileURL, atomically: true, encoding: .utf8)
            let originalItem = PipelineHistoryItem(
                timestamp: Date(timeIntervalSince1970: 1),
                rawTranscript: rawTranscript,
                postProcessedTranscript: rawTranscript,
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: QuillUserIssueRecord(
                    code: .postProcessingFailed,
                    context: QuillUserIssueContext(
                        operation: .postProcessing,
                        postProcessingFailureReason: .serviceRequestFailed
                    )
                ).persistedStatus,
                debugStatus: "Done",
                customVocabulary: "",
                usedLocalTranscription: true,
                transcriptFileName: transcriptFileName
            )
            _ = try store.append(originalItem, maxCount: 10)

            let originalTransport = AppState.postProcessingTransport
            defer { AppState.postProcessingTransport = originalTransport }
            AppState.postProcessingTransport = { request in
                let data = try JSONSerialization.data(withJSONObject: [
                    "choices": [["message": ["content": cleanedTranscript]]]
                ])
                return (
                    data,
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            }

            let configuredDependencies = dependencies
            let appState = await MainActor.run { AppState(dependencies: configuredDependencies) }
            await MainActor.run {
                appState.apiKey = "post-processing-key"
                appState.postProcessingBackendChoice = .cloud(modelID: "provider/model")
                let issue = originalItem.userIssueRecord
                precondition(issue?.recoveryAction == .retryPostProcessing)

                // With post-processing off, the note explains instead of the
                // button silently doing nothing, and nothing starts.
                appState.disablePostProcessing = true
                precondition(appState.postProcessingRetryBlocker(for: originalItem) == .postProcessingOff)
                appState.retryPostProcessing(item: originalItem)
                precondition(!appState.retryingItemIDs.contains(originalItem.id))
                appState.disablePostProcessing = false

                let emptyItem = PipelineHistoryItem(
                    timestamp: Date(timeIntervalSince1970: 2),
                    rawTranscript: "  ",
                    postProcessedTranscript: "",
                    postProcessingPrompt: nil,
                    contextSummary: "",
                    contextScreenshotDataURL: nil,
                    contextScreenshotStatus: "No screenshot",
                    postProcessingStatus: originalItem.postProcessingStatus,
                    debugStatus: "Done",
                    customVocabulary: "",
                    usedLocalTranscription: true
                )
                precondition(appState.postProcessingRetryBlocker(for: emptyItem) == .noTranscript)

                precondition(appState.postProcessingRetryBlocker(for: originalItem) == nil)
                appState.retryPostProcessing(item: originalItem)
                precondition(appState.retryingItemIDs.contains(originalItem.id))
                precondition(appState.postProcessingNoteIDs.contains(originalItem.id))
            }

            await waitUntil(timeoutNanoseconds: 5_000_000_000) {
                !appState.retryingItemIDs.contains(originalItem.id)
            }
            let item = try requireHistoryItem(withID: originalItem.id, in: store.loadAllHistory())
            precondition(item.rawTranscript == rawTranscript, "The raw transcript is kept")
            precondition(item.postProcessedTranscript == cleanedTranscript, "Only the cleaned text is replaced")
            precondition(item.userIssueRecord == nil, "A successful cleanup clears the warning")
            let storedTranscriptFile = try String(contentsOf: transcriptFileURL, encoding: .utf8)
            precondition(
                storedTranscriptFile == cleanedTranscript,
                "The transcript file is kept in step with the cleaned text"
            )
            await MainActor.run {
                precondition(!appState.postProcessingNoteIDs.contains(originalItem.id))
            }
        }
    }

    private static func testRetryTranscriptionFailurePreservesExistingAIOutcome() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            let previousOutcome = "failed:previous-processing-error"
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.makeRetryCloudTranscriptionDependencies = {
                failingCloudDependencies()
            }
            let fileName = "retry-failure-\(UUID().uuidString).wav"
            let audioURL = environment.storageLayout.audioDirectory
                .appendingPathComponent(fileName)
            try writeTestWAV(at: audioURL)
            let originalItem = retryHistoryItem(
                audioFileName: fileName,
                aiProcessingOutcome: previousOutcome
            )
            _ = try store.append(originalItem, maxCount: 10)

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await MainActor.run {
                appState.transcriptionAPIKey = "transcription-key"
                appState.transcriptionAPIURL =
                    "https://api.example.com/openai/v1"
                appState.setNoteBrowserTranscriptionChoice(
                    .apiStandard(modelID: "whisper-large-v3")
                )
                precondition(
                    appState.noteBrowserRetryAvailability(for: originalItem)
                        == .ready
                )
                appState.retryTranscription(item: originalItem)
                precondition(
                    appState.retryingItemIDs.contains(originalItem.id)
                )
            }

            await waitUntil {
                !appState.retryingItemIDs.contains(originalItem.id)
            }
            let item = try requireHistoryItem(
                withID: originalItem.id,
                in: store.loadAllHistory()
            )
            precondition(item.aiProcessingOutcome == previousOutcome)
        }
    }

    private static func testTranscriptEditInvalidatesActiveRetryAfterDurableSave()
        async throws
    {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            let store = PipelineHistoryStore(
                storeURL: environment.storageLayout.historyStoreURL
            )
            let upload = ControlledRetryCloudUpload(
                transcript: "late provider transcript"
            )
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.makeRetryCloudTranscriptionDependencies = {
                upload.dependencies()
            }
            let fileName = "retry-edit-\(UUID().uuidString).wav"
            try writeTestWAV(
                at: environment.storageLayout.audioDirectory
                    .appendingPathComponent(fileName)
            )
            let item = retryHistoryItem(audioFileName: fileName)
            _ = try store.append(item, maxCount: 10)

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await MainActor.run {
                appState.transcriptionAPIKey = "transcription-key"
                appState.transcriptionAPIURL =
                    "https://api.example.com/openai/v1"
                appState.setNoteBrowserTranscriptionChoice(
                    .apiStandard(modelID: "whisper-large-v3")
                )
                appState.disablePostProcessing = true
                appState.retryTranscription(item: item)
            }
            await waitUntil(timeoutNanoseconds: 3_000_000_000) {
                upload.hasEnteredUpload
            }

            let editedTranscript = "Edited while Retry was running."
            await MainActor.run {
                appState.updateTranscript(
                    id: item.id,
                    text: editedTranscript
                )
                precondition(
                    !appState.retryingItemIDs.contains(item.id),
                    "durable transcript edit clears active Retry state"
                )
            }
            upload.release()
            await waitUntil(timeoutNanoseconds: 3_000_000_000) {
                upload.hasFinishedUpload
            }

            let persisted = try requireHistoryItem(
                withID: item.id,
                in: store.loadAllHistory()
            )
            precondition(persisted.postProcessedTranscript == editedTranscript)
            await MainActor.run {
                precondition(
                    appState.pipelineHistory.first?.postProcessedTranscript
                        == editedTranscript,
                    "late Retry completion does not overwrite a durable edit"
                )
            }
        }
    }

    private static func testDeleteFailureCancelsActiveRetryWithoutResurrection()
        async throws
    {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            var shouldFailSave = false
            let store = PipelineHistoryStore(
                storeURL: environment.storageLayout.historyStoreURL,
                persistentStoreLoader:
                    PipelineHistoryStore.loadPersistentStoresSynchronously,
                contextSaver: { context in
                    if shouldFailSave {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    try context.save()
                }
            )
            let upload = ControlledRetryCloudUpload(
                transcript: "late deleted-note transcript"
            )
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.makeRetryCloudTranscriptionDependencies = {
                upload.dependencies()
            }
            let fileName = "retry-delete-failure-\(UUID().uuidString).wav"
            try writeTestWAV(
                at: environment.storageLayout.audioDirectory
                    .appendingPathComponent(fileName)
            )
            let item = retryHistoryItem(audioFileName: fileName)
            _ = try store.append(item, maxCount: 10)

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await MainActor.run {
                appState.transcriptionAPIKey = "transcription-key"
                appState.transcriptionAPIURL =
                    "https://api.example.com/openai/v1"
                appState.setNoteBrowserTranscriptionChoice(
                    .apiStandard(modelID: "whisper-large-v3")
                )
                appState.disablePostProcessing = true
                appState.retryTranscription(item: item)
            }
            await waitUntil(timeoutNanoseconds: 3_000_000_000) {
                upload.hasEnteredUpload
            }

            shouldFailSave = true
            await MainActor.run {
                appState.deleteHistoryEntry(id: item.id)
                precondition(appState.pipelineHistory.map(\.id) == [item.id])
                precondition(
                    !appState.retryingItemIDs.contains(item.id),
                    "failed durable delete still cancels the active Retry"
                )
            }
            upload.release()
            await waitUntil(timeoutNanoseconds: 3_000_000_000) {
                upload.hasFinishedUpload
            }

            await MainActor.run {
                let current = appState.pipelineHistory[0]
                precondition(current.rawTranscript == item.rawTranscript)
                precondition(
                    current.postProcessedTranscript
                        == item.postProcessedTranscript,
                    "late Retry completion cannot resurrect after delete failure"
                )
            }
        }
    }

    private static func testRetryWorkflowMutationRoutes() throws {
        let source = try String(
            contentsOfFile: "Sources/AppState.swift",
            encoding: .utf8
        )
        let update = sourceBlock(
            in: source,
            from: "func updateTranscript(id: UUID, text: String)",
            to: "\n    @MainActor\n    func importAudioFile"
        )
        let clear = sourceBlock(
            in: source,
            from: "func clearPipelineHistory()",
            to: "\n    @MainActor\n    func deleteHistoryEntry"
        )
        let delete = sourceBlock(
            in: source,
            from: "func deleteHistoryEntry(id: UUID)",
            to: "\n    @MainActor\n    func updateHistoryItemTitle"
        )
        let cleanup = sourceBlock(
            in: source,
            from: "private func cleanupDeletedPipelineHistoryAssets(",
            to: "\n    static func normalizeInterruptedHistoryItem"
        )
        let replacement = sourceBlock(
            in: source,
            from: "private func applyHistoryRuntimeReplacement(",
            to: "\n    @MainActor\n    private func recoveryOperationMessage"
        )

        guard let updateSave = update.range(
            of: "try pipelineHistoryStore.update(updated, requiresDurableStore: isCleared)"
        ), let updateInvalidation = update.range(
            of: "transcriptionRetryWorkflow.invalidate(noteID: id)"
        ) else {
            preconditionFailure("Expected transcript-edit Retry invalidation")
        }
        precondition(updateSave.lowerBound < updateInvalidation.lowerBound)

        guard let clearCancel = clear.range(
            of: "transcriptionRetryWorkflow.cancel(noteID: historyID)"
        ), let clearSave = clear.range(
            of: "try pipelineHistoryStore.clearAll("
        ), let clearForget = clear.range(
            of: "transcriptionRetryWorkflow.forgetAll()"
        ) else {
            preconditionFailure("Expected clear Retry cancellation and forget")
        }
        precondition(clearCancel.lowerBound < clearSave.lowerBound)
        precondition(clearSave.lowerBound < clearForget.lowerBound)

        guard let deleteCancel = delete.range(
            of: "transcriptionRetryWorkflow.cancel(noteID: id)"
        ), let deleteSave = delete.range(
            of: "try pipelineHistoryStore.delete("
        ) else {
            preconditionFailure("Expected delete Retry cancellation")
        }
        precondition(deleteCancel.lowerBound < deleteSave.lowerBound)
        precondition(
            cleanup.contains(
                "transcriptionRetryWorkflow.forget(noteID: assets.historyID)"
            )
        )
        guard let freshCase = replacement.range(of: "case .fresh(let runtime):"),
              let freshForget = replacement.range(
                of: "transcriptionRetryWorkflow.forgetAll()",
                range: freshCase.upperBound..<replacement.endIndex
              ),
              let storeReplacement = replacement.range(
                of: "pipelineHistoryStore = runtime.historyStore",
                range: freshForget.upperBound..<replacement.endIndex
              ) else {
            preconditionFailure("Expected fresh archive runtime Retry reset")
        }
        precondition(freshForget.lowerBound < storeReplacement.lowerBound)
    }

    private static func testRetryUsesCurrentPostProcessingAndAudioOnlyMetadata() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let retryRequest = sourceBlock(
            in: source,
            from: "private func transcriptionRetryWorkflowRequest(",
            to: "\n    @MainActor\n    private func transcriptionRetryWorkflowRuntime"
        )

        // The note's context, vocabulary, and prompt are restored by a helper
        // shared with post-processing retry.
        let restoredInputs = sourceBlock(
            in: source,
            from: "private func restoredRetryInputs(",
            to: "func retryPostProcessing(item: PipelineHistoryItem)"
        )
        assert(retryRequest.contains("let restored = restoredRetryInputs(for: item)"))
        assert(restoredInputs.contains("let isAudioOnly = item.machineStatus == .audioOnly"))
        assert(retryRequest.contains("postProcessingEnabled: !disablePostProcessing"))
        assert(!retryRequest.contains("item.usedPostProcessing"))
        assert(restoredInputs.contains("? customVocabulary"))
        assert(restoredInputs.contains(": item.customVocabulary"))
        assert(restoredInputs.contains("? customSystemPrompt"))
        assert(restoredInputs.contains(": item.customSystemPrompt"))
        // Retry no longer injects the stored contextSummary unconditionally:
        // it is gated by the current context toggle and by whether the
        // stored summary is actually usable (see
        // testRetryRequestGatesStoredContextByCurrentToggleAndUsability).
        assert(restoredInputs.contains("let usesStoredContext = !isAudioOnly && !disableContextCapture"))
        assert(
            restoredInputs.contains(
                "currentActivity: storedContextIsUsable ? item.contextSummary : \"\""
            )
        )
        guard let macroCapture = retryRequest.range(
            of: "let capturedMacros = voiceMacros"
        ), let processingStart = retryRequest.range(
            of: "let processing = TranscriptionRetryProcessingBehavior"
        ), let requestStart = retryRequest.range(
            of: "return TranscriptionRetryWorkflowRequest("
        ) else {
            preconditionFailure("Expected immutable Retry processing capture")
        }
        assert(macroCapture.lowerBound < processingStart.lowerBound)
        let processingBody = String(
            retryRequest[processingStart.lowerBound..<requestStart.lowerBound]
        )
        assert(!processingBody.contains("self."))
        assert(processingBody.contains("voiceMacros: capturedMacros"))
    }

    private static func testAudioOnlyRetryCreatesTranscriptFileAndPreservesMetadata() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let request = sourceBlock(
            in: source,
            from: "private func transcriptionRetryWorkflowRequest(",
            to: "\n    @MainActor\n    private func transcriptionRetryWorkflowRuntime"
        )
        let runtime = sourceBlock(
            in: source,
            from: "private func transcriptionRetryWorkflowRuntime()",
            to: "\n    @MainActor\n    private static func processRetryTranscription"
        )

        assert(source.contains("let isAudioOnly = item.machineStatus == .audioOnly"))
        assert(request.contains("let restored = restoredRetryInputs(for: item)"))
        assert(request.contains("initialItem: item"))
        assert(request.contains("TranscriptionRetryHistoryMetadata("))
        assert(runtime.contains("TranscriptionRetryAssetAccess("))
        assert(runtime.contains("assetStore.saveTranscript("))
        assert(runtime.contains("assetStore.deleteTranscript(fileName: fileName)"))
        assert(!runtime.contains("saveTranscriptFile("))
    }

    private static func testHistoryReconstructionPreservesMeetingSummaryMetadata() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let paths = [
            sourceBlock(
                in: source,
                from: "func updateTranscript(id: UUID, text: String)",
                to: "\n    @MainActor\n    func importAudioFile"
            ),
            sourceBlock(
                in: source,
                from: "private func updateLiveNoteTranscript(",
                to: "\n    static func resolvedSystemPrompt"
            ),
            sourceBlock(
                in: source,
                from: "private func recordPipelineHistoryEntry(",
                to: "\n    private func startRealtimeStreamingIfEnabled"
            )
        ]

        for path in paths {
            assert(path.contains("spokenLanguageCode:"))
            assert(path.contains("spokenLanguageResolution:"))
            assert(path.contains("meetingSummaryAttempt:"))
        }

        let finalRecording = paths[2]
        assert(
            finalRecording.contains(
                "let effectiveSpokenLanguage = spokenLanguage ??"
            )
        )
        assert(
            finalRecording.contains(
                "spokenLanguageCode: effectiveSpokenLanguage?.languageCode"
            )
        )
        assert(
            finalRecording.contains(
                "spokenLanguageResolution: effectiveSpokenLanguage?.source"
            )
        )
    }

    private static func testSuccessfulTranscriptionHistoryReceivesSpokenLanguage() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let importedAudioPath = sourceBlock(
            in: source,
            from: "func importAudioFile(_ fileURL: URL, choice: TranscriptionBackendChoice)",
            to: "\n    @MainActor\n    func noteBrowserStoredAudioURL"
        )
        let retry = sourceBlock(
            in: source,
            from: "private static func processRetryTranscription(",
            to: "\n    func updatePermissionStatus"
        )
        let stoppedRecording = sourceBlock(
            in: source,
            from: "private func runSuccessfulStoppedTranscriptionCompletionPipeline(",
            to: "\n    @MainActor\n    private func updateForegroundUIForStoppedTranscriptionCompletion"
        )
        let history = sourceBlock(
            in: source,
            from: "private func recordPipelineHistoryEntry(",
            to: "\n    private func startRealtimeStreamingIfEnabled"
        )
        for successfulPath in [importedAudioPath, retry] {
            precondition(successfulPath.contains("spokenLanguage: transcription.spokenLanguage"))
        }
        precondition(stoppedRecording.contains("spokenLanguage: completion.spokenLanguage"))
        precondition(history.contains("let effectiveSpokenLanguage = spokenLanguage ??"))
        precondition(history.contains("spokenLanguageCode: effectiveSpokenLanguage?.languageCode"))
        precondition(history.contains("spokenLanguageResolution: effectiveSpokenLanguage?.source"))
    }

    private static func testResumedRetryPersistsAIOutcomeAndCommandFallbackWhitespace() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            defer { resetDefaults() }
            let rawTranscript = "재실행 후 복구된 원본 전사문"
            let commandFallback = "  들여쓴 선택 영역\n"
            let historyID = UUID()
            let commandHistoryID = UUID()
            let fileName = "\(historyID.uuidString).wav"
            let commandFileName = "\(commandHistoryID.uuidString).wav"
            let audioURL = environment.storageLayout.audioDirectory
                .appendingPathComponent(fileName)
            let commandAudioURL = environment.storageLayout.audioDirectory
                .appendingPathComponent(commandFileName)
            try writeTestWAV(at: audioURL)
            try writeTestWAV(at: commandAudioURL)

            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            dependencies.makeRetryCloudTranscriptionDependencies = {
                successfulCloudDependencies(transcript: rawTranscript)
            }
            let originalItem = PipelineHistoryItem(
                id: historyID,
                timestamp: Date(timeIntervalSince1970: 1),
                rawTranscript: "",
                postProcessedTranscript: "",
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: PipelineHistoryItem
                    .cloudTranscribingStatus,
                aiProcessingOutcome: "succeeded",
                debugStatus: "Cloud transcription in progress",
                customVocabulary: "",
                audioFileName: fileName,
                usedLocalTranscription: false,
                usedContextCapture: false,
                usedPostProcessing: true,
                transcriptionLanguageCode: "ko"
            )
            let commandItem = PipelineHistoryItem(
                intent: .commandManual,
                selectedText: commandFallback,
                id: commandHistoryID,
                timestamp: Date(timeIntervalSince1970: 2),
                rawTranscript: "",
                postProcessedTranscript: "",
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: PipelineHistoryItem
                    .cloudTranscribingStatus,
                aiProcessingOutcome: "succeeded",
                debugStatus: "Cloud transcription in progress",
                customVocabulary: "",
                audioFileName: commandFileName,
                usedLocalTranscription: false,
                usedContextCapture: false,
                usedPostProcessing: true,
                transcriptionLanguageCode: "ko"
            )
            _ = try store.append(originalItem, maxCount: 10)
            _ = try store.append(commandItem, maxCount: 10)

            let jobStore = CloudTranscriptionJobStore(
                jobsDirectory: environment.storageLayout.cloudTranscriptionJobsDirectory,
                temporaryRoot: environment.rootDirectory
                    .appendingPathComponent(
                        "cloud-transcription/tmp",
                        isDirectory: true
                    )
            )
            let record = try makeResumableCloudRecord(
                historyID: historyID,
                audioURL: audioURL
            )
            let commandRecord = try makeResumableCloudRecord(
                historyID: commandHistoryID,
                audioURL: commandAudioURL
            )
            let session = jobStore.beginSession(historyID: historyID)
            try jobStore.create(record, session: session)
            jobStore.invalidateSession(historyID: historyID)
            let commandSession = jobStore.beginSession(
                historyID: commandHistoryID
            )
            try jobStore.create(commandRecord, session: commandSession)
            jobStore.invalidateSession(historyID: commandHistoryID)

            let defaults = UserDefaults.standard
            defer {
                defaults.removeObject(forKey: "output_language")
                defaults.removeObject(forKey: "disable_post_processing")
                defaults.removeObject(
                    forKey: "meeting_summary_output_language"
                )
                defaults.removeObject(
                    forKey: "meeting_summary_settings_initialized"
                )
            }
            defaults.set(true, forKey: "hasCompletedSetup")
            defaults.set(true, forKey: "meeting_summary_settings_initialized")
            defaults.set("", forKey: "meeting_summary_output_language")
            defaults.set(true, forKey: "transcription_enabled")
            defaults.set(false, forKey: "use_local_transcription")
            defaults.set(true, forKey: "disable_post_processing")
            defaults.set("English", forKey: "output_language")
            defaults.set(true, forKey: "press_enter_voice_command_enabled")
            defaults.set("whisper-large-v3", forKey: "transcription_model")
            defaults.set("ko", forKey: "transcription_language")
            AIProcessingBackendChoiceStore.save(
                .cloud(modelID: "provider/model"),
                defaults: defaults,
                key: "post_processing_backend_choice"
            )
            // AppState will be constructed with `environment.dependencies`, so
            // fixture credentials must be written through the same explicit
            // credentialStorageLayout it will actually read from, not the
            // transcription suite's separate credential layout.
            let credentialStore = CredentialStore(
                layout: environment.dependencies.credentialStorageLayout
            )
            try credentialStore.save(
                "post-processing-key",
                account: "groq_api_key"
            )
            try credentialStore.save(
                "transcription-key",
                account: "transcription_api_key"
            )
            try credentialStore.save(
                "http://127.0.0.1:1",
                account: "api_base_url"
            )
            try credentialStore.save(
                "http://127.0.0.1:1",
                account: "transcription_api_url"
            )

            let originalTransport = AppState.postProcessingTransport
            defer {
                AppState.postProcessingTransport = originalTransport
            }
            AppState.postProcessingTransport = { _ in
                throw URLError(.timedOut)
            }

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            await waitUntil(timeoutNanoseconds: 3_000_000_000) {
                let history = store.loadAllHistory()
                return [historyID, commandHistoryID].allSatisfy { id in
                    history.contains {
                        $0.id == id
                            && $0.debugStatus == "Resumed after relaunch"
                    }
                }
            }

            let inMemory = try requireHistoryItem(
                withID: historyID,
                in: appState.pipelineHistory
            )
            let persisted = try requireHistoryItem(
                withID: historyID,
                in: store.loadAllHistory()
            )
            for item in [inMemory, persisted] {
                try assertTimeoutFallbackHistory(
                    item,
                    rawTranscript: rawTranscript
                )
                precondition(item.debugStatus == "Resumed after relaunch")
            }
            let commandInMemory = try requireHistoryItem(
                withID: commandHistoryID,
                in: appState.pipelineHistory
            )
            let commandPersisted = try requireHistoryItem(
                withID: commandHistoryID,
                in: store.loadAllHistory()
            )
            for item in [commandInMemory, commandPersisted] {
                precondition(item.rawTranscript == rawTranscript)
                precondition(
                    item.postProcessedTranscript == commandFallback,
                    "startup Resume must preserve whitespace-sensitive command fallback text"
                )
                precondition(
                    item.aiProcessingOutcome == "failed:request-timed-out"
                )
                let issue = try QuillUserIssueRecord.decodePersistedStatus(
                    item.postProcessingStatus
                )
                precondition(issue.code == .requestTimedOut)
                precondition(issue.context.operation == .commandTransform)
                precondition(item.debugStatus == "Resumed after relaunch")
            }
            await MainActor.run {
                precondition(
                    appState.lastTranscript.isEmpty,
                    "startup Resume remains history-only"
                )
                precondition(
                    appState.noteRetryGeneration(for: historyID) == 1,
                    "durable startup Resume advances warning generation"
                )
                precondition(
                    appState.noteRetryGeneration(for: commandHistoryID) == 1,
                    "command Resume advances warning generation"
                )
                precondition(
                    appState.stoppedCloudTranscriptionIDs.isDisjoint(
                        with: [historyID, commandHistoryID]
                    ),
                    "a cloud transcription startup resumed is never shown as stopped"
                )
            }
        }
    }

    /// A note left cloud-transcribing by the last run that startup can't
    /// resume (here, no API key) shows as stopped, not as still resuming,
    /// and keeps its stored status so a later launch can resume it (#195).
    private static func testUnresumedCloudTranscriptionShowsAsStopped() async throws {
        try await AppStateTestStorage.withIsolatedStorage { environment in
            try FileManager.default.createDirectory(
                at: environment.storageLayout.audioDirectory,
                withIntermediateDirectories: true
            )
            resetDefaults()
            defer { resetDefaults() }
            let historyID = UUID()
            let fileName = "\(historyID.uuidString).wav"
            try writeTestWAV(
                at: environment.storageLayout.audioDirectory.appendingPathComponent(fileName)
            )
            let store = PipelineHistoryStore(storeURL: environment.storageLayout.historyStoreURL)
            var dependencies = environment.dependencies
            dependencies.makePipelineHistoryStore = { _ in store }
            let item = PipelineHistoryItem(
                id: historyID,
                timestamp: Date(timeIntervalSince1970: 1),
                rawTranscript: "",
                postProcessedTranscript: "",
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: PipelineHistoryItem.cloudTranscribingStatus,
                debugStatus: "Cloud transcription in progress",
                customVocabulary: "",
                audioFileName: fileName,
                usedLocalTranscription: false,
                usedContextCapture: false,
                usedPostProcessing: false,
                transcriptionLanguageCode: "ko"
            )
            _ = try store.append(item, maxCount: 10)
            UserDefaults.standard.set(true, forKey: "hasCompletedSetup")
            UserDefaults.standard.set(false, forKey: "use_local_transcription")

            let configuredDependencies = dependencies
            let appState = await MainActor.run {
                AppState(dependencies: configuredDependencies)
            }
            var isStopped = false
            for _ in 0..<300 where !isStopped {
                isStopped = await MainActor.run {
                    appState.stoppedCloudTranscriptionIDs.contains(historyID)
                }
                if !isStopped { try? await Task.sleep(nanoseconds: 10_000_000) }
            }
            precondition(isStopped, "the unresumed cloud transcription shows as stopped")
            await MainActor.run {
                let current = appState.pipelineHistory.first { $0.id == historyID }
                precondition(current?.machineStatus == .cloudTranscribing)
                precondition(current.map(appState.isCloudTranscriptionStopped) == true)
                precondition(
                    !appState.retryingItemIDs.contains(historyID),
                    "no work runs for the stopped note"
                )
            }
            precondition(
                store.loadAllHistory().first { $0.id == historyID }?.postProcessingStatus
                    == PipelineHistoryItem.cloudTranscribingStatus,
                "the stored status stays, so a later launch can resume it"
            )
        }
    }

    private static func testHistoryDeletionForgetsSummaryGenerationStateAfterPersistence() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let clear = sourceBlock(
            in: source,
            from: "func clearPipelineHistory()",
            to: "\n    @MainActor\n    func deleteHistoryEntry"
        )
        let delete = sourceBlock(
            in: source,
            from: "func deleteHistoryEntry(id: UUID)",
            to: "\n    @MainActor\n    func updateHistoryItemTitle"
        )
        let retryEvents = sourceBlock(
            in: source,
            from: "private func applyTranscriptionRetryWorkflowEvent(",
            to: "\n    @MainActor\n    private func applyTranscriptionRetryWorkflowState"
        )

        assert(clear.contains("try pipelineHistoryStore.clearAll("))
        assert(clear.contains("requiresDurableStore: true"))
        assert(clear.contains("pipelineHistory = []"))
        assert(clear.contains("meetingSummaryWorkflow.forgetAll()"))
        assert(
            clear.range(of: "pipelineHistory = []")!.lowerBound
                < clear.range(of: "meetingSummaryWorkflow.forgetAll()")!.lowerBound
        )
        assert(delete.contains("try pipelineHistoryStore.delete("))
        assert(delete.contains("requiresDurableStore: true"))
        assert(delete.contains("pipelineHistory.remove(at: index)"))
        assert(delete.contains("meetingSummaryWorkflow.forget(noteID: id)"))
        assert(
            delete.range(of: "pipelineHistory.remove(at: index)")!.lowerBound
                < delete.range(
                    of: "meetingSummaryWorkflow.forget(noteID: id)"
                )!.lowerBound
        )
        assert(retryEvents.contains("case .itemPersisted(let item, let effects):"))
        assert(retryEvents.contains("incrementNoteRetryGeneration(for: item.id)"))
        assert(retryEvents.contains("invalidateMeetingSummaryWork(noteID: item.id)"))
        assert(
            retryEvents.range(
                of: "case .itemPersisted(let item, let effects):"
            )!.lowerBound
                < retryEvents.range(
                    of: "invalidateMeetingSummaryWork(noteID: item.id)"
                )!.lowerBound
        )
    }

    private static func testRealtimeConfiguredLanguageUsesOneRequestAndResolutionValue() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let start = sourceBlock(
            in: source,
            from: "private func startRealtimeStreamingIfEnabled()",
            to: "\n    private func tearDownRealtimeService"
        )
        let completion = sourceBlock(
            in: source,
            from: "let activeRealtime = self.realtimeService",
            to: "\n                    try Task.checkCancellation()"
        )

        assert(start.contains(
            "let realtimeLanguageConfiguration = RealtimeTranscriptionLanguageConfiguration("
        ))
        assert(start.contains(
            "language: realtimeLanguageConfiguration.requestLanguage"
        ))
        assert(completion.contains(
            "let activeRealtimeLanguageConfiguration = self.realtimeLanguageConfiguration"
        ))
        assert(completion.contains(
            "requestedLanguageCode: activeRealtimeLanguageConfiguration?.requestedLanguageCode"
        ))
    }

    private static func testAudioOnlyRetryDeletesNewTranscriptFileWhenStale() throws {
        let source = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let retry = sourceBlock(
            in: source,
            from: "func retryTranscription(",
            to: "\n    @MainActor\n    private func copyRetryTranscriptToPasteboardIfNeeded"
        )
        let runtime = sourceBlock(
            in: source,
            from: "private func transcriptionRetryWorkflowRuntime()",
            to: "\n    @MainActor\n    private static func processRetryTranscription"
        )

        assert(retry.contains("transcriptionRetryWorkflow.startManual("))
        assert(retry.contains("runtime: transcriptionRetryWorkflowRuntime()"))
        assert(runtime.contains("deleteTranscript: { fileName in"))
        assert(runtime.contains("assetStore.deleteTranscript(fileName: fileName)"))
        assert(!runtime.contains("Self.deleteTranscriptFile"))
    }

    private static func makeResumableCloudRecord(
        historyID: UUID,
        audioURL: URL,
        model: String = "whisper-large-v3",
        pickedModelID: String? = nil
    ) throws -> CloudTranscriptionJobRecord {
        let layout = try CanonicalPCM16WAV.validateFile(at: audioURL)
        let source = try CloudTranscriptionSourceIdentityBuilder.make(
            fileURL: audioURL,
            layout: layout
        )
        let multipart = CloudTranscriptionMultipartLayout(
            model: model,
            responseFormat: CloudTranscriptionUpload.responseFormat(forModel: model),
            language: "ko"
        )
        let plan = try CloudTranscriptionChunkPlanner().plan(
            fileURL: audioURL,
            source: source,
            wavLayout: layout,
            multipart: multipart,
            encodedUploadCeilingBytes: 20_000_000
        )
        let runtime = try CloudTranscriptionExecutionSnapshot(
            baseURL: "http://127.0.0.1:1",
            apiKey: "transcription-key",
            model: model,
            language: "ko",
            encodedUploadCeilingBytes: 20_000_000
        )
        return CloudTranscriptionJobRecord(
            schemaVersion: CloudTranscriptionJobRecord.currentSchemaVersion,
            historyID: historyID,
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 2),
            phase: .interrupted,
            identity: CloudTranscriptionJobIdentity(
                providerID: runtime.providerID,
                model: runtime.model,
                language: runtime.language,
                responseFormat: runtime.responseFormat,
                source: source,
                planID: plan.planID
            ),
            plan: plan,
            completedChunks: [],
            firstIncompleteChunkIndex: 0,
            lastFailure: nil,
            completionPolicy: CloudTranscriptionCompletionPolicy(
                postProcessingEnabled: true,
                outputLanguage: "",
                pressEnterCommandEnabled: false
            ),
            pickedModelID: pickedModelID
        )
    }

    /// Silent canonical WAV just over the 20MB upload ceiling, so a cloud
    /// transcription chunks it and keeps a job.
    private static func writeChunkedTestWAV(at url: URL) throws {
        let dataByteCount = 20_480_000
        var data = try CanonicalPCM16WAV.header(dataByteCount: UInt32(dataByteCount))
        data.append(Data(count: dataByteCount))
        try data.write(to: url)
    }

    private static func writeTestWAV(at url: URL) throws {
        var data = try CanonicalPCM16WAV.header(dataByteCount: 8)
        for sample: Int16 in [1, 1, 2, 2] {
            var littleEndian = sample.littleEndian
            withUnsafeBytes(of: &littleEndian) {
                data.append(contentsOf: $0)
            }
        }
        try data.write(to: url)
    }

    private static func successfulCloudDependencies(
        transcript: String
    ) -> CloudTranscriptionDependencies {
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "quill-timeout-history-\(UUID().uuidString)"
            )
        return CloudTranscriptionDependencies(
            encodedUploadCeilingBytes: 20_000_000,
            upload: { request, _ in
                try await Task.sleep(nanoseconds: 10_000_000)
                let data = try JSONSerialization.data(withJSONObject: [
                    "text": transcript,
                    "language": "ko",
                    "segments": []
                ])
                return (
                    data,
                    HTTPURLResponse(
                        url: request.url!,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: nil
                    )!
                )
            },
            checkpointStore: InMemoryCloudTranscriptionCheckpointStore(),
            progress: { _ in },
            temporaryRoot: temporaryRoot,
            sleep: { _ in }
        )
    }

    /// A synthetic upload that records which of `modelIDs` each request's
    /// model field names, and calls `onUpload` before it answers.
    private static func recordingCloudDependencies(
        transcript: String,
        modelIDs: [String],
        uploads: UploadedModelRecorder,
        onUpload: @escaping @Sendable () -> Void
    ) -> CloudTranscriptionDependencies {
        let cloud = successfulCloudDependencies(transcript: transcript)
        let upload = cloud.upload
        return CloudTranscriptionDependencies(
            encodedUploadCeilingBytes: cloud.encodedUploadCeilingBytes,
            upload: { request, body in
                let named = modelIDs.first {
                    body.range(of: Data("\r\n\r\n\($0)\r\n".utf8)) != nil
                }
                uploads.record(named ?? "unknown")
                onUpload()
                return try await upload(request, body)
            },
            checkpointStore: cloud.checkpointStore,
            progress: cloud.progress,
            temporaryRoot: cloud.temporaryRoot,
            sleep: cloud.sleep
        )
    }

    private static func failingCloudDependencies() -> CloudTranscriptionDependencies {
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "quill-retry-failure-\(UUID().uuidString)"
            )
        return CloudTranscriptionDependencies(
            encodedUploadCeilingBytes: 20_000_000,
            upload: { _, _ in
                try await Task.sleep(nanoseconds: 10_000_000)
                throw URLError(.cannotConnectToHost)
            },
            checkpointStore: InMemoryCloudTranscriptionCheckpointStore(),
            progress: { _ in },
            temporaryRoot: temporaryRoot,
            sleep: { _ in }
        )
    }

    private static func assertTimeoutFallbackHistory(
        _ item: PipelineHistoryItem,
        rawTranscript: String
    ) throws {
        precondition(
            item.rawTranscript == rawTranscript,
            "Expected raw transcript \(rawTranscript), got \(item.rawTranscript); status=\(item.postProcessingStatus) outcome=\(item.aiProcessingOutcome)"
        )
        precondition(item.postProcessedTranscript == rawTranscript)
        precondition(
            item.aiProcessingOutcome == "failed:request-timed-out"
        )
        let issue = try QuillUserIssueRecord.decodePersistedStatus(
            item.postProcessingStatus
        )
        precondition(issue.code == .requestTimedOut)
        precondition(issue.context.operation == .postProcessing)
    }

    private static func retryHistoryItem(
        audioFileName: String?,
        aiProcessingOutcome: String = "succeeded",
        spokenLanguageCode: String? = nil,
        spokenLanguageResolution: SpokenLanguageResolutionSource? = nil,
        meetingSummaryAttempt: MeetingSummaryAttempt? = nil
    ) -> PipelineHistoryItem {
        PipelineHistoryItem(
            timestamp: Date(timeIntervalSince1970: 1),
            rawTranscript: "",
            postProcessedTranscript: "",
            postProcessingPrompt: nil,
            contextSummary: "",
            contextScreenshotDataURL: nil,
            contextScreenshotStatus: "No screenshot",
            postProcessingStatus: QuillUserIssueRecord(code: .localModelMissing).persistedStatus,
            aiProcessingOutcome: aiProcessingOutcome,
            debugStatus: "Failed",
            customVocabulary: "",
            audioFileName: audioFileName,
            usedLocalTranscription: true,
            spokenLanguageCode: spokenLanguageCode,
            spokenLanguageResolution: spokenLanguageResolution,
            meetingSummaryAttempt: meetingSummaryAttempt
        )
    }

    private static func resetDefaults() {
        resetCredentialStore()
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("app_state_transcription_test_") {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: "hasCompletedSetup")
        defaults.removeObject(forKey: "groq_dropped_models_migrated")
        defaults.removeObject(forKey: "mcp_server_enabled")
        defaults.removeObject(forKey: "transcription_enabled")
        defaults.removeObject(forKey: "first_install_defaults_version")
        defaults.removeObject(forKey: "disable_auto_paste")
        defaults.removeObject(forKey: "recording_overlay_layout")
        defaults.removeObject(forKey: "overlay_waveform_display_mode")
        defaults.removeObject(forKey: "press_enter_voice_command_enabled")
        defaults.removeObject(forKey: "use_local_transcription")
        defaults.removeObject(forKey: "use_legacy_mlx_whisper")
        defaults.removeObject(forKey: "show_legacy_mlx_whisper_options")
        defaults.removeObject(forKey: "local_transcription_model")
        defaults.removeObject(forKey: "local_ai_transcription_model")
        defaults.removeObject(forKey: "transcription_language")
        defaults.removeObject(forKey: "context_model")
        defaults.removeObject(forKey: "post_processing_backend_choice")
        defaults.removeObject(forKey: "post_processing_fallback_choice")
        defaults.removeObject(forKey: "post_processing_fallback_choice_user_selected")
        defaults.removeObject(forKey: "post_processing_fallback_cloud_consent_scope")
        defaults.removeObject(forKey: "meeting_summary_fallback_choice")
        defaults.removeObject(forKey: "meeting_summary_fallback_choice_user_selected")
        defaults.removeObject(forKey: "meeting_summary_fallback_cloud_consent_scope")
        defaults.removeObject(forKey: "context_backend_choice")
        defaults.removeObject(forKey: "preserve_exact_wording")
        defaults.removeObject(forKey: "note_browser_enabled")
        defaults.removeObject(forKey: "selected_microphone_id")
        defaults.removeObject(forKey: "selected_microphone_device_id")
        defaults.removeObject(forKey: "realtime_streaming_enabled")
        defaults.removeObject(forKey: "hold_shortcut")
        defaults.removeObject(forKey: "toggle_shortcut")
        defaults.removeObject(forKey: "recording_cancel_shortcut")
        defaults.removeObject(forKey: "copy_again_shortcut")
        defaults.removeObject(forKey: "saved_hold_custom_shortcut")
        defaults.removeObject(forKey: "saved_toggle_custom_shortcut")
        defaults.removeObject(forKey: "saved_recording_cancel_custom_shortcut")
        defaults.removeObject(forKey: "saved_copy_again_custom_shortcut")
        defaults.removeObject(forKey: "command_mode_enabled")
        defaults.removeObject(forKey: "command_mode_style")
        defaults.removeObject(forKey: "command_mode_manual_modifier")
        defaults.removeObject(forKey: "google_calendar_client_id")
        defaults.removeObject(forKey: "google_calendar_selected_ids")
        defaults.removeObject(forKey: "calendar_recording_reminders_enabled")
        defaults.removeObject(forKey: "calendar_recording_reminder_lead_minutes")
        defaults.removeObject(forKey: "calendar_recording_reminder_lead_minutes_list")
        defaults.removeObject(forKey: "calendar_recording_reminder_refresh_interval_minutes")
        defaults.removeObject(forKey: "google_calendar_connection_metadata")
        defaults.removeObject(forKey: "google_calendar_accounts")
    }

    private static func sourceBlock(in source: String, from startMarker: String, to endMarker: String) -> String {
        guard let start = source.range(of: startMarker),
              let end = source.range(of: endMarker, range: start.upperBound..<source.endIndex) else {
            preconditionFailure("Expected source block from \(startMarker) to \(endMarker)")
        }
        return String(source[start.lowerBound..<end.lowerBound])
    }

    private static func markerNativeWhisperExecution(
        modelID: String
    ) -> NativeWhisperExecutionSnapshot {
        NativeWhisperExecutionSnapshot(
            modelID: modelID,
            modelIsReady: { true },
            modelURL: { URL(fileURLWithPath: "/tmp/\(modelID).bin") },
            validateRunnerAndModel: { _ in },
            prepareAudio: { .init(fileURL: $0, cleanup: {}) },
            transcribe: { _, _, _ in
                TranscriptionResult(
                    text: modelID,
                    spokenLanguage: SpokenLanguageResolver.resolve(
                        requestedLanguageCode: "auto",
                        engineLanguageCode: nil,
                        transcript: modelID
                    )
                )
            }
        )
    }

    private static func mirroredCompleteTranscriptionConfiguration(
        _ service: TranscriptionService
    ) -> (
        apiKey: String,
        baseURL: String,
        useLocalTranscription: Bool,
        localTranscriptionModelID: String,
        transcriptionLanguageCode: String,
        localWhisperPath: String?,
        useLegacyMlxWhisper: Bool,
        transcriptionModel: String,
        language: String?,
        encodedUploadCeilingBytes: UInt64
    ) {
        let mirror = Mirror(reflecting: service)
        let dependencies = mirror.descendant("cloudDependencies")
            as? CloudTranscriptionDependencies
        return (
            mirror.descendant("apiKey") as? String ?? "",
            (mirror.descendant("baseURL") as? URL)?.absoluteString ?? "",
            mirror.descendant("useLocalTranscription") as? Bool ?? false,
            (mirror.descendant("localTranscriptionModel") as? TranscriptionModel)?.id
                ?? "",
            (mirror.descendant("transcriptionLanguage") as? TranscriptionLanguage)?.code
                ?? "",
            mirror.descendant("localWhisperPath") as? String,
            mirror.descendant("useLegacyMlxWhisper") as? Bool ?? false,
            mirror.descendant("transcriptionModel") as? String ?? "",
            mirror.descendant("language") as? String,
            dependencies?.encodedUploadCeilingBytes ?? 0
        )
    }

    private static func mirroredTranscriptionConfiguration(_ service: TranscriptionService) -> (
        useLocalTranscription: Bool,
        localTranscriptionModelID: String,
        transcriptionLanguageCode: String,
        localWhisperPath: String?,
        useLegacyMlxWhisper: Bool
    ) {
        let mirror = Mirror(reflecting: service)
        let useLocalTranscription = mirror.descendant("useLocalTranscription") as? Bool ?? false
        let localTranscriptionModel = mirror.descendant("localTranscriptionModel") as? TranscriptionModel ?? .default
        let transcriptionLanguage = mirror.descendant("transcriptionLanguage") as? TranscriptionLanguage ?? .auto
        let localWhisperPath = mirror.descendant("localWhisperPath") as? String
        let useLegacyMlxWhisper = mirror.descendant("useLegacyMlxWhisper") as? Bool ?? false
        return (useLocalTranscription, localTranscriptionModel.id, transcriptionLanguage.code, localWhisperPath, useLegacyMlxWhisper)
    }
}

private final class LocalAIStatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: LocalAIInstallStatus
    init(_ value: LocalAIInstallStatus) { stored = value }
    var value: LocalAIInstallStatus {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

private final class LocalAICompletionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: ((Result<Void, LocalAIInstallerError>) -> Void)?
    func store(_ value: @escaping (Result<Void, LocalAIInstallerError>) -> Void) {
        lock.lock(); completion = value; lock.unlock()
    }
    func complete() {
        lock.lock(); let completion = completion; lock.unlock()
        completion?(.success(()))
    }
    func fail(_ error: LocalAIInstallerError) {
        lock.lock(); let completion = completion; lock.unlock()
        completion?(.failure(error))
    }
}

/// Holds a fake cleanup request until the test opens it.
private actor CleanupRetryGate {
    private(set) var hasEntered = false
    private(set) var isOpen = false
    func markEntered() { hasEntered = true }
    func open() { isOpen = true }
}

/// Request bodies a synthetic cloud upload saw (#784).
private final class UploadedModelRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    func record(_ body: String) {
        lock.lock()
        recorded.append(body)
        lock.unlock()
    }

    var bodies: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}
