import Foundation

@main
struct ModelsSettingsUIContractTests {
    static func main() throws {
        try testSettingsSwitchesFollowTheRule()
        let settings = try source("Sources/SettingsView.swift")
        let appDelegate = try source("Sources/AppDelegate.swift")
        let appState = try source("Sources/AppState.swift")
        let postProcessing = try source("Sources/PostProcessingService.swift")
        let context = try source("Sources/AppContextService.swift")
        let modelConfiguration = try source("Packages/QuillProviderCore/Sources/ModelConfiguration.swift")
        let modelDropdown = try source("Sources/ModelDropdownView.swift")
        let localAIModelRow = (try? source("Sources/LocalAIModelRowView.swift")) ?? ""
        let currentSpec = try source("docs/superpowers/specs/2026-07-17-model-first-settings-redesign.md")
        let aiTools = try source("Sources/AIToolsSettingsView.swift")
        let connections = try source("Sources/ConnectionsChoicesView.swift")
        let catalog = try source("Resources/Localization/Localizable.xcstrings")

        testUIOnlyBoundary(appState: appState)
        testModelPickersShareOneLook(localAIModelRow: localAIModelRow)
        testExistingProviderRoutingRemains(postProcessing: postProcessing, context: context)
        testExistingModelCatalogRemains(modelConfiguration)
        testLiveContextPickerRequiresVisionModels(settings)
        testVocabularyDraftRegistersForRecordingStart(settings)
        testExistingModelLifecycleRemains(settings)
        try testModelFirstTopLevelStructure(settings)
        testPromptControlsMovedOutOfModels(settings)
        testCloudAPIReadinessPresentation(settings)
        try testTranscriptionUsesNativePickerAndExistingChoiceAPI(settings)
        testNativeDropdownUsesPendingContextualManagement(settings)
        testNativeManagementRegressionGuards(settings: settings, appDelegate: appDelegate, appState: appState)
        testPendingLocalAISelectionsResetWithModelsView(settings: settings, appState: appState)
        testReviewRegressionGuards(settings)
        testPostProcessingUsesExplicitSwitchAndExistingState(settings)
        testContextUsesExplicitSwitchAndExistingState(settings)
        testAIToolsUsesSwitch(aiTools)
        try testConsentTextStatesPurposeAndCalendarFields(connections, catalog: catalog)
        testMeetingSummaryUsesIndependentCardAndSharedModelUX(settings)
        testAIProcessingBackendPickersAndLocalRows(
            settings: settings,
            appState: appState,
            modelDropdown: modelDropdown,
            localAIModelRow: localAIModelRow
        )
        try testAutoPasteLivesInShortcutsClipboard(settings)
        testTranscriptionDetailsAreManagementOnly(settings)
        testManagementRowsKeepSelectionAsDefaultBehavior(settings)
        try testTranscriptionCardHasIndependentToggle()
        try testMenuBarUsesRecordingCopyWhenTranscriptionIsOff()
        testCurrentSpecDocumentsCorrectedLayout(currentSpec)
        try testSettingsDraftsApplyImmediatelyWhenReadyOrOff(settings)
        try testSettingsDraftsSyncFromExternalAppStateChanges(settings)
        testVocabularyDraftCommitsOnFocusLoss(settings)
        try testNoteBrowserSharesStandardModelsAndGatesRealtime(appState)
        try testSettingsCustomControlsExposeAccessibilityState(settings)
        print("ModelsSettingsUIContractTests passed")
    }

    private static func testSettingsCustomControlsExposeAccessibilityState(_ settings: String) throws {
        let shortcuts = try source("Sources/ShortcutComponents.swift")

        let sidebar = block(in: settings, from: "ForEach(SettingsTab.orderedCases", to: "Spacer()")
        precondition(
            sidebar.contains(".accessibilityAddTraits(appState.selectedSettingsTab == tab ? .isSelected : [])"),
            "Settings sidebar tabs must expose the selected tab to VoiceOver"
        )

        let reminders = block(
            in: settings,
            from: "ForEach(CalendarRecordingReminderScheduler.leadMinuteOptions",
            to: "private func handleCalendarReminderNotificationAuthorization"
        )
        precondition(reminders.contains(".accessibilityValue(localizedCatalogString(isSelected ? \"Selected\" : \"Not selected\"))"))
        precondition(reminders.contains(".accessibilityAddTraits(isSelected ? .isSelected : [])"))

        // Single-choice rows read their state through OptionRowLabel (#625):
        // the check is hidden from VoiceOver, and the row exposes its value
        // and the selected trait.
        let optionRow = try source("Sources/OptionRow.swift")
        precondition(optionRow.contains(".accessibilityHidden(true)"))
        precondition(optionRow.contains(".accessibilityAddTraits(isSelected ? .isSelected : [])"))
        precondition(optionRow.contains(".accessibilityValue(localizedCatalogString(isSelected ? \"Selected\" : \"Not selected\"))"))
        let microphoneRow = block(in: settings, from: "struct MicrophoneOptionRow: View {", to: "// MARK: - Run Log")
        precondition(microphoneRow.contains(".optionRowAccessibility(isSelected: isSelected)"))

        let presetRow = block(in: shortcuts, from: "private struct ShortcutPresetRow: View {", to: "private struct ShortcutCaptureRow: View {")
        precondition(presetRow.contains("OptionRowLabel(isSelected: isSelected)"))
        precondition(presetRow.contains(".optionRowAccessibility(isSelected: isSelected)"))
        let captureRow = block(in: shortcuts, from: "private struct ShortcutCaptureRow: View {", to: "private func startCapture")
        precondition(captureRow.contains(".optionRowAccessibility(isSelected: isSelected)"))
        precondition(
            captureRow.contains(".onChange(of: captureHintKey)") && captureRow.contains(".announcementRequested"),
            "Starting shortcut capture must announce the instruction"
        )

        // Legacy mlx-whisper rows: cancel must not be hover-only, delete must be labeled.
        let legacyRow = block(in: settings, from: "struct ModelRowView: View {", to: "private var canceledDownloadView")
        precondition(!legacyRow.contains("if isHoveringDownloadProgress {"), "Legacy download cancel must not exist only while hovering")
        precondition(legacyRow.contains(".focused($isCancelDownloadFocused)"))
        precondition(legacyRow.contains(".accessibilityLabel(\"Cancel model download\")"))
        precondition(legacyRow.contains(".accessibilityLabel(\"Delete Model\")"))

        let nativeRow = block(in: settings, from: "private var actionView: some View {", to: "private var downloadProgressView")
        precondition(nativeRow.contains(".accessibilityLabel(\"Delete Model\")"), "Native Whisper delete button must be labeled")

        for rowSource in [legacyRow, nativeRow] {
            var remaining = rowSource[...]
            while let range = remaining.range(of: "Image(systemName: \"trash\")") {
                let following = remaining[range.upperBound...].prefix(120)
                precondition(following.contains(".accessibilityLabel("), "Icon-only delete buttons need a spoken label")
                remaining = remaining[range.upperBound...]
            }
        }
    }

    private static func testUIOnlyBoundary(appState: String) {
        for forbidden in [
            "postProcessingBackendStorageKey",
            "postProcessingFallbackBackendStorageKey",
            "contextBackendStorageKey",
            "localAIBaseURLStorageKey",
            "localAIAPIKeyStorageKey",
            "showLegacyTranscriptionOptionStorageKey"
        ] {
            precondition(!appState.contains(forbidden), "UI-only work added functional state: \(forbidden)")
        }

        for existing in [
            "@Published var disablePostProcessing: Bool",
            "@Published var disableContextCapture: Bool",
            "@Published var disableAutoPaste: Bool",
            "@Published var realtimeStreamingEnabled: Bool",
            "@Published var showRealtimeTranscriptionOption: Bool",
            "@Published var showLegacyMlxWhisperOptions: Bool",
            "func setNoteBrowserTranscriptionChoice(_ choice: TranscriptionBackendChoice)",
            "var standardAPIModelIDs: [String]",
            "ModelConfiguration.transcriptionModelIDs("
        ] {
            precondition(appState.contains(existing), "Missing existing state/action: \(existing)")
        }
    }

    private static func testExistingProviderRoutingRemains(
        postProcessing: String,
        context: String
    ) {
        precondition(postProcessing.contains("private let backendExecutor: AIProcessingBackendExecutor"))
        precondition(postProcessing.contains("preferredFallbackModel"))
        precondition(postProcessing.contains("cloudBaseURL: baseURL"))
        precondition(postProcessing.contains("cloudAPIKey: apiKey"))
        precondition(context.contains("private let backendExecutor: AIProcessingBackendExecutor"))
        precondition(context.contains("cloudBaseURL: baseURL"))
        precondition(context.contains("cloudAPIKey: apiKey"))
        precondition(context.contains("if !Task.isCancelled, backendExecutor.isConfigured {"))
    }

    private static func testExistingModelCatalogRemains(_ source: String) {
        for model in [
            "openai/gpt-oss-20b",
            "openai/gpt-oss-120b",
            "openai/gpt-oss-safeguard-20b",
            "qwen/qwen3.8-27b",
            "whisper-large-v3",
            "whisper-large-v3-turbo"
        ] {
            precondition(source.contains("\"\(model)\""), "Missing existing model: \(model)")
        }
    }

    private static func testLiveContextPickerRequiresVisionModels(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let context = block(
            in: models,
            from: "private var contextFeatureSection: some View",
            to: "private var meetingSummaryEnabled"
        )
        precondition(
            context.contains("aiProcessingChoicePicker(for: .context)"),
            "the visible Context Settings section uses the capability-filtered model picker"
        )
        precondition(
            context.contains("Screenshot analysis requires a model that accepts image input."),
            "the visible Context Settings section explains its image-input requirement"
        )
        precondition(
            !source.contains("struct ProviderSettingsFields"),
            "the unused legacy provider Settings view is removed"
        )
    }

    private static func testVocabularyDraftRegistersForRecordingStart(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        for expected in [
            "@State private var settingsDraftCommitRegistrationID: UUID?",
            "appState.registerSettingsDraftCommit",
            "commitCustomVocabulary()",
            "appState.unregisterSettingsDraftCommit"
        ] {
            precondition(
                models.contains(expected),
                "Vocabulary draft is registered for recording-start persistence: \(expected)"
            )
        }
    }

    private static func testExistingModelLifecycleRemains(_ settings: String) {
        let native = block(
            in: settings,
            from: "struct NativeWhisperModelRowView",
            to: "struct ModelRowView"
        )
        guard let legacyStart = settings.range(of: "struct ModelRowView") else {
            preconditionFailure("Unable to locate ModelRowView")
        }
        let legacy = String(settings[legacyStart.lowerBound...])

        for expected in [
            "Button(\"Download\")",
            "cancelNativeWhisperInstall()",
            "Delete Model",
            "deleteNativeWhisperModel()",
            "nativeWhisperInstallError"
        ] {
            precondition(native.contains(expected), "Missing Native lifecycle UI: \(expected)")
        }

        for expected in [
            "Button(\"Download\")",
            "cancelDownload()",
            "Delete Model",
            "deleteCache()",
            "onDeleted()",
            "QuillUserIssueView"
        ] {
            precondition(legacy.contains(expected), "Missing Legacy lifecycle UI: \(expected)")
        }
    }

    private static func testModelFirstTopLevelStructure(_ source: String) throws {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        guard let cloudProvider = models.range(of: "SettingsCard(\"Cloud Provider\""),
              let transcription = models.range(of: "SettingsCard(\"Transcription\""),
              let postProcessing = models.range(of: "SettingsCard(\"Post-processing\""),
              let context = models.range(of: "SettingsCard(\"Context\"") else {
            preconditionFailure("Missing peer Settings cards")
        }
        precondition(cloudProvider.lowerBound < transcription.lowerBound)
        precondition(transcription.lowerBound < postProcessing.lowerBound)
        precondition(postProcessing.lowerBound < context.lowerBound)
        precondition(!models.contains("SettingsCard(\"AI Models\""))
        precondition(!models.contains("SettingsCard(\"After Transcription\""))
        precondition(!models.contains("afterTranscriptionSection"))
        precondition(!models.contains("autoPasteEnabled"))
        precondition(!models.contains("Picker(\"Transcription Mode\""))
        precondition(!models.contains("@State private var showingLocalTranscriptionSettings"))
    }

    private static func testPromptControlsMovedOutOfModels(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let contextDetails = block(
            in: models,
            from: "private var contextDetails: some View",
            to: "\n    private var meetingSummaryDetails"
        )
        let screenshot = block(
            in: models,
            from: "private var contextScreenshotResolutionSection: some View",
            to: "\n    private var transcriptionLanguageSetting"
        )

        for removed in [
            "@State private var customSystemPromptInput",
            "@State private var customContextPromptInput",
            "systemPromptSection",
            "contextPromptSection",
            "instructionGuardSection",
            "runSystemPromptTest()",
            "runContextPromptTest()",
            "Test System Prompt",
            "Test Context Prompt"
        ] {
            precondition(!models.contains(removed), "Prompt behavior remains in Models: \(removed)")
        }

        precondition(contextDetails.contains("contextScreenshotResolutionSection"))
        precondition(screenshot.contains("Text(\"Screenshot Resolution\")"))
        precondition(screenshot.contains("selection: $appState.contextScreenshotMaxDimension"))
        precondition(screenshot.contains("AppState.contextScreenshotDimensionOptions"))
        precondition(screenshot.contains("appState.contextScreenshotMaxDimension = AppState.defaultContextScreenshotMaxDimension"))
    }

    private static func testCloudAPIReadinessPresentation(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let provider = block(
            in: models,
            from: "private var cloudProviderSection: some View",
            to: "\n    private var currentTranscriptionDisplay"
        )
        let transcription = block(
            in: models,
            from: "private var transcriptionFeatureSection: some View",
            to: "\n    private var postProcessingEnabled"
        )
        let postProcessing = block(
            in: models,
            from: "private var postProcessingFeatureSection: some View",
            to: "\n    private var contextEnabled"
        )
        let context = block(
            in: models,
            from: "private var contextFeatureSection: some View",
            to: "\n    private var postProcessingDetails"
        )
        let postProcessingDetails = block(
            in: models,
            from: "private var postProcessingDetails: some View",
            to: "\n    private var transcriptionLanguageSetting"
        )

        precondition(models.contains("private var hasConfiguredCloudAPIKey: Bool"))
        precondition(models.contains("!appState.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty"))
        precondition(!provider.contains("API Key not configured"))
        precondition(provider.contains("API Key configured"))
        precondition(provider.contains("Validating..."))
        precondition(models.contains("appState.hasTranscriptionAPIKey"))
        precondition(models.contains("Cloud transcription requires an API key. Add one in Cloud Provider or use the transcription override in Details."))
        precondition(models.contains("private func providerConfigurationWarning("))
        precondition(!models.contains("Button(\"Open Provider Settings\")"))
        precondition(!models.contains("appState.openProviderSettings()"))
        precondition(transcription.contains("providerConfigurationWarning("))
        precondition(postProcessing.contains("providerConfigurationWarning("))
        precondition(context.contains("providerConfigurationWarning("))

        precondition(!postProcessing.contains(".disabled(!hasConfiguredCloudAPIKey)"))
        precondition(!postProcessing.contains(".opacity(hasConfiguredCloudAPIKey ? 1 : 0.45)"))
        precondition(!context.contains(".disabled(!hasConfiguredCloudAPIKey)"))
        precondition(!context.contains(".opacity(hasConfiguredCloudAPIKey ? 1 : 0.45)"))
        precondition(postProcessing.contains("if postProcessingEnabledDraft && postProcessingUsesCloud"))
        precondition(context.contains("if contextEnabledDraft && contextUsesCloud"))
        precondition(models.contains("localizedCatalogString(message)"))
        precondition(!postProcessing.contains("Add an API key in Cloud Provider to enable Post-processing."))
        precondition(postProcessing.contains("Post-processing is on, but cloud processing is unavailable until an API key is configured."))
        precondition(!context.contains("Add an API key in Cloud Provider to enable Context."))
        precondition(context.contains("Context is on, but AI context analysis is unavailable until an API key is configured."))
        precondition(!postProcessingDetails.contains(".disabled(!hasConfiguredCloudAPIKey)"))
        precondition(!context.contains("contextPromptSection\n                    .disabled(!hasConfiguredCloudAPIKey)"))
    }

    private static func testTranscriptionUsesNativePickerAndExistingChoiceAPI(_ source: String) throws {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let picker = block(
            in: models,
            from: "private var transcriptionChoicePickerControl: some View",
            to: "\n    private var currentTranscriptionUsesAPI"
        )

        precondition(models.contains("private var transcriptionChoice: Binding<TranscriptionBackendChoice>"))
        precondition(models.contains("get: { settingsTranscriptionChoice }"))
        precondition(models.contains("set: { handleTranscriptionChoiceSelection($0) }"))
        precondition(models.contains("private var transcriptionChoiceDisplays: [TranscriptionChoiceDisplay]"))
        precondition(models.contains("appState.standardAPIModelIDs.map"))
        precondition(models.contains("appState.noteBrowserTranscriptionChoiceDisplays"))
        precondition(models.contains("appState.showRealtimeTranscriptionOption || appState.realtimeStreamingEnabled"))
        precondition(models.contains("appState.showLegacyMlxWhisperOptions"))
        precondition(models.contains("appState.noteBrowserTranscriptionDisplay(for: .apiStandard(modelID: modelID))"))
        precondition(picker.contains("transcriptionChoiceDisplays.filter { $0.section == section }"))
        precondition(picker.contains("if #available(macOS 14.0, *)"))
        precondition(picker.contains("Picker(\"Model\", selection: transcriptionChoice)"))
        precondition(picker.components(separatedBy: "ForEach([\"Cloud\", \"On This Mac\"]").count == 5)
        precondition(picker.components(separatedBy: "Section(localizedCatalogString(section))").count == 5)
        precondition(!picker.contains("Legacy mlx-whisper\"], id: \\.self"))
        precondition(picker.contains(".selectionDisabled(!canSelectTranscriptionDisplay(display))"))
        precondition(picker.contains("transcriptionChoiceMenuItem(display)"))
        precondition(picker.contains(".disabled(!canSelectTranscriptionDisplay(display))"))
        // Settings lets any local model be selected (temporary selection); it
        // must not gate selectability on the shared display availability the
        // way the Note Browser does. A cloud model needs a key first (#693).
        let canSelect = block(
            in: models,
            from: "private func canSelectTranscriptionDisplay(_ display: TranscriptionChoiceDisplay) -> Bool",
            to: "\n    private func transcriptionChoiceMenuLabel"
        )
        precondition(!canSelect.contains("return display.isAvailable"))
        precondition(canSelect.contains("!display.choice.usesCloudAPI || appState.hasTranscriptionAPIKey"))
        precondition(picker.contains(".pickerStyle(.menu)"))
        precondition(picker.contains(".frame(minWidth: 280, maxWidth: 320, alignment: .leading)"))
        precondition(picker.contains("Menu {"))
        precondition(!models.contains("Required · Always On"))
        precondition(models.contains("Toggle(\"Show Realtime transcription option\", isOn: $appState.showRealtimeTranscriptionOption)"))
        precondition(!models.contains("Toggle(\"Show Realtime transcription option\", isOn: $appState.realtimeStreamingEnabled)"))
    }

    private static func testNativeDropdownUsesPendingContextualManagement(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let transcription = block(
            in: models,
            from: "private var transcriptionFeatureSection: some View",
            to: "\n    private var postProcessingEnabled"
        )
        let legacyDetails = block(
            in: models,
            from: "private var legacyTranscriptionSettings: some View",
            to: "\n    private var outputLanguageSetting"
        )
        let nativeRow = block(
            in: source,
            from: "struct NativeWhisperModelRowView",
            to: "struct ModelRowView"
        )

        precondition(models.contains("@State private var pendingNativeModelID: String?"))
        precondition(!models.contains("@State private var nativeInstallAutoSelectModelID: String?"))
        precondition(models.contains("NativeWhisperModelCatalog.all.map"))
        precondition(models.contains("handleTranscriptionChoiceSelection($0)"))
        precondition(models.contains("pendingNativeModelID = modelID"))
        precondition(models.contains("appState.isNoteBrowserTranscriptionChoiceReady(choice)"))
        precondition(models.contains("appState.cancelNativeWhisperAutoSelection()"))
        precondition(models.contains("private var managedNativeModel: NativeWhisperModel?"))
        precondition(models.contains("private func transcriptionChoiceMenuLabel(_ display: TranscriptionChoiceDisplay) -> String"))
        precondition(models.contains("Download required"))
        precondition(models.contains("Downloading..."))
        precondition(transcription.contains("NativeWhisperModelRowView("))
        precondition(!transcription.contains("onDownloadStarted:"))
        precondition(!transcription.contains("nativeInstallAutoSelectModelID = model.id"))
        precondition(!models.contains(".onChange(of: appState.nativeWhisperInstallStatus)"))
        precondition(!legacyDetails.contains("NativeWhisperModelRowView("))
        precondition(legacyDetails.contains("DisclosureGroup(\"Advanced Legacy mlx-whisper\")"))
        precondition(legacyDetails.contains("isOn: $appState.showLegacyMlxWhisperOptions"))
        precondition(legacyDetails.contains("ForEach(TranscriptionModel.all.filter { !$0.isAppleSpeech })"))
        precondition(nativeRow.contains("let onDownloadStarted: () -> Void"))
        precondition(nativeRow.contains("onDownloadStarted: @escaping () -> Void = {}"))
        precondition(nativeRow.components(separatedBy: "onDownloadStarted()").count >= 3)
    }

    private static func testNativeManagementRegressionGuards(
        settings: String,
        appDelegate: String,
        appState: String
    ) {
        let models = block(
            in: settings,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let nativeRow = block(
            in: settings,
            from: "struct NativeWhisperModelRowView",
            to: "struct ModelRowView"
        )
        let settingsWindow = block(
            in: appDelegate,
            from: "private func presentSettingsWindow()",
            to: "\n\n    /// The window of one setup"
        )

        precondition(models.contains("initializeManagedNativeModel()"))
        precondition(models.contains("case .nativeWhisper(let modelID):"))
        precondition(models.contains("pendingNativeModelID = modelID"))
        precondition(!nativeRow.contains("refreshNativeWhisperInstallStatus()"))
        precondition(!settings.contains("cancelNativeWhisperInstallForSettingsClose()"))
        precondition(!appDelegate.contains("private final class SettingsWindowDelegate"))
        precondition(!appDelegate.contains("private final class SetupWindowDelegate"))
        precondition(!settingsWindow.contains("window.delegate = settingsWindowDelegate"))
        precondition(!appDelegate.contains("cancelNativeWhisperInstallForSettingsClose()"))
        precondition(!appDelegate.contains("cancelNativeWhisperInstallForSetupClose()"))
        precondition(appDelegate.contains("appState.requestTerminationAfterModelCleanup()"))
        precondition(!appDelegate.contains("requestTerminationWhileNativeWhisperInstalling()"))
        precondition(appState.contains("func requestTerminationAfterModelCleanup("))
        precondition(appState.contains("Quit while models are downloading?"))
        precondition(
            appState.contains(
                "Quill will cancel unfinished model downloads and delete partial files before quitting."
            )
        )
        precondition(appState.contains("Quit and Cancel Downloads"))

        precondition(nativeRow.contains("appState.cancelNativeWhisperInstall()"))
        precondition(nativeRow.contains("appState.willAutoSelectNativeWhisperWhenReady"))
        precondition(nativeRow.contains("Whisper will become active when the download finishes."))
        precondition(nativeRow.contains("Download continues in the background."))
        precondition(!models.contains("@State private var nativeInstallAutoSelectModelID"))
        precondition(models.contains("appState.cancelNativeWhisperAutoSelection()"))
    }

    private static func testPendingLocalAISelectionsResetWithModelsView(
        settings: String,
        appState: String
    ) {
        let models = block(
            in: settings,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        for draftState in [
            "@State private var transcriptionEnabledDraft = false",
            "@State private var transcriptionChoiceDraft: TranscriptionBackendChoice?",
            "@State private var postProcessingEnabledDraft = false",
            "@State private var postProcessingChoiceDraft: AIProcessingBackendChoice?",
            "@State private var contextEnabledDraft = false",
            "@State private var contextChoiceDraft: AIProcessingBackendChoice?"
        ] {
            precondition(models.contains(draftState))
        }
        precondition(models.contains(".onDisappear {"))
        precondition(models.contains("appState.commitModelSettingsDrafts("))
        precondition(appState.contains("func commitModelSettingsDrafts("))
    }

    private static func testReviewRegressionGuards(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let displays = block(
            in: models,
            from: "private var transcriptionChoiceDisplays: [TranscriptionChoiceDisplay]",
            to: "\n    private var transcriptionChoice"
        )
        let menuItem = block(
            in: models,
            from: "private func transcriptionChoiceMenuItem",
            to: "\n    private var transcriptionChoicePicker"
        )
        let outputLanguage = block(
            in: models,
            from: "private var outputLanguageSetting: some View",
            to: "\n    private func customStandardAPIModelDraft"
        )
        let validation = block(
            in: models,
            from: "private func validateAndSaveKey()",
            to: "\n}"
        )

        precondition(displays.contains("case .legacyMlxWhisper:"))
        precondition(displays.contains("return display.isAvailable"))
        precondition(!displays.contains("appState.showLegacyMlxWhisperOptions"))
        precondition(menuItem.contains("handleTranscriptionChoiceSelection(display.choice)"))
        precondition(!menuItem.contains("appState.setNoteBrowserTranscriptionChoice(display.choice)"))
        precondition(outputLanguage.contains("private var isOutputLanguageAvailable: Bool"))
        precondition(outputLanguage.contains("postProcessingEnabledDraft || appState.isCommandModeEnabled"))
        precondition(outputLanguage.contains(".disabled(!isOutputLanguageAvailable)"))
        precondition(outputLanguage.contains(".opacity(isOutputLanguageAvailable ? 1 : 0.55)"))
        precondition(outputLanguage.contains("Output Language is unavailable while Post-processing and Edit Mode are off."))
        precondition(validation.contains("appState.apiKey = key"))
        precondition(!validation.contains("setNoteBrowserTranscriptionMode(.apiStandard)"))
    }

    private static func testContextUsesExplicitSwitchAndExistingState(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let context = block(
            in: models,
            from: "private var contextFeatureSection: some View",
            to: "\n    private var postProcessingDetails"
        )

        for expected in [
            "get: { contextEnabledDraft }",
            "contextEnabledDraft = newValue",
            "customAIProcessingModelSetting(",
            "contextScreenshotResolutionSection",
            "selection: $appState.contextScreenshotMaxDimension"
        ] {
            precondition(models.contains(expected), "Missing Context binding/configuration: \(expected)")
        }
        for expected in [
            "Toggle(\"\", isOn: contextEnabled)",
            ".toggleStyle(.switch)",
            ".accessibilityLabel(\"Context\")"
        ] {
            precondition(context.contains(expected), "Missing Context switch presentation: \(expected)")
        }
        precondition(context.contains(".disabled(!contextEnabledDraft)"))
        precondition(context.contains(".opacity(contextEnabledDraft ? 1 : 0.45)"))
        precondition(
            context.contains("if contextEnabledDraft && contextUsesCloud")
        )
        precondition(!context.contains("Text(contextEnabled.wrappedValue ? \"On\" : \"Off\")"))
    }

    /// The consent texts, English and Korean, say Quill doesn't train on
    /// the data and the tool's terms decide after, that any app on the Mac
    /// can connect, and name the calendar fields that leave the Mac.
    private static func testConsentTextStatesPurposeAndCalendarFields(_ connections: String, catalog: String) throws {
        func english(_ name: String) -> String {
            let line = block(in: connections, from: "static let \(name): LocalizedStringKey = \"", to: "\n")
            return String(line.dropFirst("static let \(name): LocalizedStringKey = \"".count).dropLast())
        }
        let strings = (try JSONSerialization.jsonObject(with: Data(catalog.utf8)) as! [String: Any])["strings"] as! [String: Any]
        func korean(_ key: String) -> String {
            guard let entry = strings[key] as? [String: Any],
                  let ko = (entry["localizations"] as? [String: Any])?["ko"] as? [String: Any],
                  let unit = ko["stringUnit"] as? [String: Any],
                  unit["state"] as? String == "translated",
                  let value = unit["value"] as? String else {
                preconditionFailure("No translated Korean for consent text: \(key.prefix(60))…")
            }
            return value
        }
        let mcp = english("mcpDisclosure")
        let mcpKorean = korean(mcp)
        for (text, expected) in [
            (mcp, "Quill doesn't train AI on this data; once a tool has it, its provider's terms decide whether it keeps the data or trains on it"),
            (mcp, "any app on this Mac can connect"),
            (mcp, "read your notes and dictations"),
            (mcp, "whether they're optional or you"),
            (mcpKorean, "Quill은 이 데이터로 AI를 학습시키지 않지만, 도구에 전달된 뒤 보관하거나 학습에 쓰는지는 그 도구 회사의 약관이 정하니"),
            (mcpKorean, "이 Mac의 어떤 앱이든 연결할 수 있어요"),
            (mcpKorean, "노트와 받아쓰기를 읽을 수 있어요"),
            (mcpKorean, "선택 참석·본인 여부"),
        ] {
            precondition(text.contains(expected), "MCP consent is missing: \(expected)")
        }
        let sync = english("iCloudCalendarDisclosure")
        precondition(sync.contains("calendar and event IDs (a Google calendar ID can be an email address), your calendar account's email"))
        precondition(korean(sync).contains("캘린더·일정 ID(Google 캘린더 ID는 이메일 주소일 수 있음), 캘린더 계정 이메일"))
        precondition(mcp.contains("(it can mention window titles or selected text)"))
        precondition(mcpKorean.contains("(창 제목이나 선택한 텍스트가 들어갈 수 있음)"))
        // Setup and the New settings window show both texts next to their switches.
        precondition(connections.contains("Text(ConnectionsChoices.mcpDisclosure)"))
        precondition(connections.contains("Text(ConnectionsChoices.iCloudCalendarDisclosure)"))
    }

    private static func testAIToolsUsesSwitch(_ aiTools: String) {
        let toggle = block(
            in: aiTools,
            from: "Toggle(\"Allow AI tools like Claude Code to connect to Quill\"",
            to: "Text(ConnectionsChoices.mcpDisclosure)"
        )
        precondition(toggle.contains(".toggleStyle(.settingsFeature)"), "AI Tools must use the feature switch")
    }

    private static func testMeetingSummaryUsesIndependentCardAndSharedModelUX(
        _ source: String
    ) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )

        precondition(
            models.contains(
                "SettingsCard(\"Meeting Summary\", icon: \"text.document\")"
            )
        )
        precondition(models.contains("meetingSummaryFeatureSection"))
        precondition(
            models.contains("aiProcessingChoicePicker(for: .meetingSummary)")
        )
        precondition(
            models.contains(
                "meetingSummaryEnabledDraft && meetingSummaryUsesCloud"
            )
        )
        precondition(
            models.contains(
                "Meeting Summary is on, but cloud summarization is unavailable until an API key is configured."
            )
        )
        precondition(models.contains(".disabled(!meetingSummaryEnabledDraft)"))
        precondition(
            models.contains(
                ".opacity(meetingSummaryEnabledDraft ? 1 : 0.45)"
            )
        )
    }

    private static func testPostProcessingUsesExplicitSwitchAndExistingState(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let postProcessing = block(
            in: models,
            from: "private var postProcessingFeatureSection: some View",
            to: "\n    private var contextEnabled"
        )

        for expected in [
            "get: { postProcessingEnabledDraft }",
            "postProcessingEnabledDraft = newValue",
            "Toggle(\"\", isOn: postProcessingEnabled)",
            ".toggleStyle(.switch)",
            ".accessibilityLabel(\"Post-processing\")",
            "customAIProcessingModelSetting(",
            "aiProcessingFallbackSetting(",
            "selection: $appState.outputLanguage",
            "vocabularySection"
        ] {
            precondition(models.contains(expected), "Missing Post-processing UI binding: \(expected)")
        }
        for expected in [
            "Toggle(\"\", isOn: postProcessingEnabled)",
            ".toggleStyle(.switch)",
            ".accessibilityLabel(\"Post-processing\")"
        ] {
            precondition(postProcessing.contains(expected), "Missing Post-processing switch presentation: \(expected)")
        }
        precondition(postProcessing.contains(".disabled(!postProcessingEnabledDraft)"))
        precondition(
            postProcessing.contains(".opacity(postProcessingEnabledDraft ? 1 : 0.45)")
        )
        precondition(
            postProcessing.contains(
                "if postProcessingEnabledDraft && postProcessingUsesCloud"
            )
        )
        precondition(!postProcessing.contains("Text(postProcessingEnabled.wrappedValue ? \"On\" : \"Off\")"))
        precondition(!models.contains(".disabled(appState.disablePostProcessing || appState.useLocalTranscription)"))
    }

    private static func testAIProcessingBackendPickersAndLocalRows(
        settings: String,
        appState: String,
        modelDropdown: String,
        localAIModelRow: String
    ) {
        let models = block(
            in: settings,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let postProcessing = block(
            in: models,
            from: "private var postProcessingFeatureSection: some View",
            to: "\n    private var contextEnabled"
        )
        let context = block(
            in: models,
            from: "private var contextFeatureSection: some View",
            to: "\n    private var postProcessingDetails"
        )
        let postProcessingDetails = block(
            in: models,
            from: "private var postProcessingDetails: some View",
            to: "\n    private var contextDetails"
        )
        let contextDetails = block(
            in: models,
            from: "private var contextDetails: some View",
            to: "\n    private var meetingSummaryDetails"
        )
        let customModelSetting = block(
            in: models,
            from: "private func customAIProcessingModelSetting(",
            to: "\n    private func applyCustomAIProcessingModel("
        )
        let customModelApply = block(
            in: models,
            from: "private func applyCustomAIProcessingModel(",
            to: "\n    private var transcriptionLanguageSetting"
        )
        let customModelDraft = block(
            in: models,
            from: "private func customAIProcessingModelDraft(",
            to: "\n    private func customStandardAPIModelDraft"
        )
        let choiceBinding = block(
            in: models,
            from: "private func aiProcessingChoiceBinding(",
            to: "\n    private func handleAIProcessingChoiceSelection("
        )
        let choiceSelection = block(
            in: models,
            from: "private func handleAIProcessingChoiceSelection(",
            to: "\n    private func setRetainedLocalAIModelID("
        )
        let retainedSetter = block(
            in: models,
            from: "private func setRetainedLocalAIModelID(",
            to: "\n    private func retainedLocalAIModelID("
        )
        let retainedGetter = block(
            in: models,
            from: "private func retainedLocalAIModelID(",
            to: "\n    private func syncCloudModelDraft("
        )
        let draftSync = block(
            in: models,
            from: "private func syncCloudModelDraft(",
            to: "\n    private func managedLocalAIResolverInput("
        )
        let retainedResolver = block(
            in: models,
            from: "private func managedLocalAIResolverInput(",
            to: "\n    private func aiProcessingChoiceMenuLabel("
        )
        let pureResolver = block(
            in: localAIModelRow,
            from: "struct LocalAIManagedModelResolver",
            to: "struct LocalAIModelRowView"
        )
        let olderMenuItem = block(
            in: models,
            from: "private func aiProcessingChoiceMenuItem(",
            to: "\n    @ViewBuilder\n    private func aiProcessingChoicePicker("
        )
        let processingPicker = block(
            in: models,
            from: "@ViewBuilder\n    private func aiProcessingChoicePicker(",
            to: "\n    private var currentTranscriptionUsesAPI"
        )
        let viewLifecycle = block(
            in: models,
            from: ".onAppear {",
            to: "\n    private var hasConfiguredCloudAPIKey"
        )
        let activeLocalAI = block(
            in: models,
            from: "private func settingsUsesActiveLocalAI(",
            to: "\n    private func setAIProcessingChoiceDraft"
        )
        let managedLocalAI = block(
            in: models,
            from: "private func managedLocalAIModel(",
            to: "\n    private func aiProcessingChoiceMenuLabel"
        )
        precondition(appState.contains("extension AIProcessingFeature {"))
        precondition(appState.contains("case .postProcessing: .postProcessing"))
        precondition(appState.contains("case .context: .contextCapture"))
        precondition(appState.contains("case .meetingSummary: .meetingSummary"))
        precondition(appState.contains("func isAIProcessingChoiceCompatible("))
        precondition(appState.contains("choice.capabilities.supports(feature.modelFeature)"))
        precondition(appState.contains("contextModelCapabilityWarning"))
        precondition(processingPicker.contains("appState.aiProcessingChoiceDisplays(for: feature)"))
        precondition(localAIModelRow.contains("localizedCatalogString(\"Post-processing\")"))
        precondition(localAIModelRow.contains("localizedCatalogString(\"Meeting Summary\")"))
        // #596: supported features show as tags in Settings order.
        precondition(localAIModelRow.contains("AIModelFeature.transcription,\n            .postProcessing,\n            .contextCapture,\n            .meetingSummary"))
        precondition(localAIModelRow.contains("struct ModelRowDescription: View"))
        let cloudChoiceSelection = block(
            in: choiceSelection,
            from: "case .cloud(let modelID):",
            to: "case .localAI(let modelID):"
        )
        guard let localChoiceStart = choiceSelection.range(
            of: "case .localAI(let modelID):"
        ) else {
            preconditionFailure("Missing Local AI picker selection branch")
        }
        let localChoiceSelection = String(
            choiceSelection[localChoiceStart.lowerBound...]
        )

        precondition(models.contains("aiProcessingChoicePicker(for: .postProcessing)"))
        precondition(models.contains("aiProcessingChoicePicker(for: .context)"))
        precondition(models.contains("Picker(\"Model\", selection:"))
        precondition(models.contains("ForEach([\"Cloud\", \"On This Mac\"]"))
        precondition(models.contains("Section(localizedCatalogString(section))"))
        precondition(models.contains("LocalAIModelRowView("))
        precondition(models.contains("aiProcessingChoiceMenuLabel"))
        precondition(models.contains("Text(aiProcessingChoiceMenuLabel(currentDisplay))"))

        precondition(choiceBinding.contains("get: { settingsAIProcessingChoice(for: feature) }"))
        precondition(choiceBinding.contains("handleAIProcessingChoiceSelection($0, for: feature)"))
        precondition(cloudChoiceSelection.contains("appState.selectAIProcessingBackendChoice(choice, for: feature)"))
        precondition(cloudChoiceSelection.contains("syncCloudModelDraft(modelID, for: feature)"))
        precondition(cloudChoiceSelection.contains("reconcileRetainedLocalAIModel(for: feature)"))
        precondition(!cloudChoiceSelection.contains("setRetainedLocalAIModelID(nil, for: feature)"))
        precondition(localChoiceSelection.contains("appState.selectAIProcessingBackendChoice(choice, for: feature)"))
        precondition(localChoiceSelection.contains("appState.pendingLocalAIModelID(for: feature) == modelID"))
        precondition(localChoiceSelection.contains("appState.currentAIProcessingChoice(for: feature) == choice"))
        precondition(localChoiceSelection.contains("setRetainedLocalAIModelID(modelID, for: feature)"))
        guard let localSelectionCall = localChoiceSelection.range(
            of: "appState.selectAIProcessingBackendChoice(choice, for: feature)"
        ), let localAcceptanceCheck = localChoiceSelection.range(
            of: "appState.pendingLocalAIModelID(for: feature) == modelID"
        ), let localRetainedSet = localChoiceSelection.range(
            of: "setRetainedLocalAIModelID(modelID, for: feature)"
        ) else {
            preconditionFailure("Missing accepted Local AI picker selection flow")
        }
        precondition(localSelectionCall.lowerBound < localAcceptanceCheck.lowerBound)
        precondition(localAcceptanceCheck.lowerBound < localRetainedSet.lowerBound)
        precondition(draftSync.contains("case .postProcessing where focusedCustomAIProcessingFeature != .postProcessing:"))
        precondition(draftSync.contains("postProcessingModelDraft = customAIProcessingModelDraft(for: modelID)"))
        precondition(draftSync.contains("case .context where focusedCustomAIProcessingFeature != .context:"))
        precondition(draftSync.contains("contextModelDraft = customAIProcessingModelDraft(for: modelID)"))
        precondition(retainedSetter.contains("guard retainedPostProcessingLocalModelID != modelID else { return }"))
        precondition(retainedSetter.contains("guard retainedContextLocalModelID != modelID else { return }"))
        precondition(retainedGetter.contains("retainedPostProcessingLocalModelID"))
        precondition(retainedGetter.contains("retainedContextLocalModelID"))
        precondition(retainedResolver.contains("LocalAIManagedModelResolver.Input("))
        precondition(retainedResolver.contains("pendingModelID: appState.pendingLocalAIModelID(for: feature)"))
        precondition(retainedResolver.contains("retainedModelID: retainedModelID"))
        precondition(retainedResolver.contains("currentChoice: settingsAIProcessingChoice(for: feature)"))
        precondition(retainedResolver.contains("retainedIsInstalling: retainedState?.isInstalling ?? false"))
        precondition(retainedResolver.contains("retainedProgressIsCancelled: retainedState?.progress.isCancelled ?? false"))
        precondition(retainedResolver.contains("retainedHasIssue: retainedState?.issue != nil"))
        precondition(retainedResolver.contains("resolution.reconciledRetainedModelID"))
        precondition(!retainedResolver.contains("aiProcessingChoiceDisplays(for: feature).contains"))
        precondition(!retainedResolver.contains("selectedOrPendingLocalAIModel"))

        precondition(pureResolver.contains("struct Input: Equatable"))
        precondition(pureResolver.contains("struct Resolution: Equatable"))
        precondition(pureResolver.contains("var retainedIsActionable: Bool"))
        precondition(pureResolver.contains("let pendingModel = input.pendingModelID.flatMap"))
        precondition(pureResolver.contains("let retainedModel = input.retainedModelID.flatMap"))
        precondition(pureResolver.contains("case .localAI(let currentModelID) = input.currentChoice"))
        precondition(pureResolver.contains("input.retainedIsActionable"))
        precondition(pureResolver.contains("reconciledRetainedModelID"))

        precondition(olderMenuItem.contains("Toggle(isOn: Binding("))
        precondition(olderMenuItem.contains("get: { binding.wrappedValue == display.choice }"))
        precondition(olderMenuItem.contains("if isSelected { binding.wrappedValue = display.choice }"))
        precondition(olderMenuItem.contains("Text(aiProcessingChoiceMenuLabel(display))"))
        precondition(olderMenuItem.contains(".disabled(!canSelectAIProcessingDisplay(display))"))
        let canSelectAIProcessing = block(
            in: models,
            from: "private func canSelectAIProcessingDisplay(_ display: AIProcessingChoiceDisplay) -> Bool",
            to: "\n    private func transcriptionChoiceMenuLabel"
        )
        precondition(canSelectAIProcessing.contains("guard display.isAvailable else { return false }"))
        precondition(canSelectAIProcessing.contains("if case .cloud = display.choice { return hasConfiguredCloudAPIKey }"))
        precondition(processingPicker.contains("Menu {"))
        precondition(processingPicker.contains("aiProcessingChoiceMenuItem("))
        precondition(processingPicker.contains("binding: binding"))

        precondition(postProcessing.contains("managedLocalAIModel(for: .postProcessing)"))
        precondition(postProcessing.contains("feature: .postProcessing"))
        precondition(postProcessing.contains("settingsAIProcessingChoice(for: .postProcessing)"))
        precondition(context.contains("managedLocalAIModel(for: .context)"))
        precondition(context.contains("feature: .context"))
        precondition(context.contains("settingsAIProcessingChoice(for: .context)"))
        precondition(context.contains("Local Context reads app and window text and analyzes screenshots on this Mac. Screenshots never leave this Mac."))
        precondition(
            activeLocalAI.contains("isAIProcessingChoiceCompatible(choice, for: feature)")
                && activeLocalAI.contains("appState.isAIProcessingChoiceAvailable(choice, for: feature)"),
            "an unavailable Local choice does not present Local Context details"
        )
        precondition(
            managedLocalAI.contains("isAIProcessingChoiceCompatible(choice, for: feature)")
                && managedLocalAI.contains("appState.isAIProcessingChoiceAvailable(choice, for: feature)"),
            "an incompatible or unavailable Local choice does not present a model management row"
        )

        precondition(postProcessingDetails.contains("customAIProcessingModelSetting("))
        precondition(postProcessingDetails.contains("draft: $postProcessingModelDraft"))
        precondition(postProcessingDetails.contains("feature: .postProcessing"))
        // #580: the fallback picker works for local primaries too.
        precondition(!postProcessingDetails.contains("ModelDropdownView("))
        precondition(postProcessingDetails.contains("aiProcessingFallbackSetting("))
        precondition(postProcessingDetails.contains("for: .postProcessing"))
        precondition(postProcessingDetails.contains("draft: $postProcessingFallbackModelDraft"))
        // quill-universal-private#209: the fallback row sits in its feature's
        // card, so it reads just "Fallback Model"; VoiceOver hears the feature.
        precondition(postProcessingDetails.contains("accessibilityTitle: \"Post-Processing Fallback Model\""))
        precondition(models.contains("accessibilityTitle: \"Summary Fallback Model\""))
        precondition(models.contains("Text(\"Fallback Model\")"))
        precondition(models.contains("Picker(accessibilityTitle, selection: selection)"))
        precondition(models.contains(".accessibilityLabel(accessibilityTitle)"))
        precondition(models.contains(".accessibilityValue(selectedFallbackLabel)"))
        precondition(!postProcessingDetails.contains(".disabled(postProcessingUsesLocal)"))
        precondition(!postProcessingDetails.contains("Cloud fallback is only used when"))
        precondition(!postProcessingDetails.contains(".disabled(!hasConfiguredCloudAPIKey)"))
        precondition(contextDetails.contains("customAIProcessingModelSetting("))
        precondition(contextDetails.contains("draft: $contextModelDraft"))
        precondition(contextDetails.contains("feature: .context"))
        precondition(!contextDetails.contains("ModelDropdownView("))
        precondition(!contextDetails.contains("Reset to Default"))
        precondition(!contextDetails.contains(".disabled(!hasConfiguredCloudAPIKey)"))

        precondition(customModelSetting.contains("Text(\"Custom API Model\")"))
        precondition(customModelSetting.contains("TextField(\"e.g. provider/custom-model\", text: draft)"))
        precondition(customModelSetting.contains(".focused($focusedCustomAIProcessingFeature, equals: feature)"))
        precondition(customModelSetting.contains(".onSubmit { applyCustomAIProcessingModel(draft, for: feature) }"))
        precondition(customModelSetting.contains("Button(\"Use Model\")"))
        precondition(customModelSetting.contains("Enter an API model ID that is not listed above. Use the main Model menu to return to a listed model."))
        precondition(!customModelSetting.contains("onChange(of: focusedCustomAIProcessingFeature"))
        precondition(!customModelSetting.contains("Reset to Default"))
        precondition(customModelApply.contains("let modelID = draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)"))
        precondition(customModelApply.contains("guard !modelID.isEmpty else { return }"))
        precondition(customModelApply.contains("handleAIProcessingChoiceSelection(.cloud(modelID: modelID), for: feature)"))
        precondition(customModelDraft.contains("!ModelConfiguration.llmModels.contains(trimmed)"))

        precondition(!models.contains("initializeManagedLocalAIModels"))
        precondition(viewLifecycle.contains("reconcileRetainedLocalAIModels()"))
        precondition(viewLifecycle.contains(".onChange(of: managedLocalAIReconciliationInputs)"))
        precondition(viewLifecycle.contains("postProcessingModelDraft = customAIProcessingModelDraft(for: appState.postProcessingModel)"))
        precondition(viewLifecycle.contains("contextModelDraft = customAIProcessingModelDraft(for: appState.contextModel)"))
        precondition(viewLifecycle.contains(".onChange(of: appState.postProcessingModel)"))
        precondition(viewLifecycle.contains("focusedCustomAIProcessingFeature != .postProcessing"))
        precondition(viewLifecycle.contains("postProcessingModelDraft = customAIProcessingModelDraft(for: value)"))
        precondition(viewLifecycle.contains(".onChange(of: appState.contextModel)"))
        precondition(viewLifecycle.contains("focusedCustomAIProcessingFeature != .context"))
        precondition(viewLifecycle.contains("contextModelDraft = customAIProcessingModelDraft(for: value)"))

        precondition(modelDropdown.contains("@Binding var isEditing: Bool"))
        precondition(modelDropdown.contains("isEditing: Binding<Bool> = .constant(false)"))
        precondition(modelDropdown.contains("self._isEditing = isEditing"))
        precondition(modelDropdown.contains("isEditing = focused"))

        precondition(!localAIModelRow.isEmpty, "Missing LocalAIModelRowView source")
        precondition(localAIModelRow.contains("ModelDownloadProgressView("))
        precondition(
            ((try? source("Sources/SpeakerLabelSheets.swift")) ?? "").contains("ModelDownloadProgressView("),
            "The speaker model's download shows the same ring and cancel as the other models"
        )
        precondition(
            ((try? source("Sources/NoteBrowserView.swift")) ?? "")
                .contains("private func requestSpeakerLabels() {\n        guard !tellsSpeakersAreOff() else { return }"),
            "With Speakers off the button says how to turn it on, like the summary's"
        )
        precondition(
            ((try? source("Sources/NoteBrowserView.swift")) ?? "")
                .contains("if speakerLabels.isSupported {\n            input.canLabelSpeakers = speakerLabelsUnavailable(actionState) == nil"),
            "A note with only its recording shows the button dimmed, like the summary's"
        )
        precondition(
            ((try? source("Sources/NoteBrowserView.swift")) ?? "")
                .contains("hasTranscript: !isAudioOnly && !isDisplayedTranscriptBlank\n                && (noteWork.isActive || !item.isIncompleteTranscription),"),
            "Text kept by a failed retranscription can have speakers; a note still to be transcribed can't"
        )
        precondition(localAIModelRow.contains("appState.localAIInstallState(for: model)"))
        precondition(localAIModelRow.contains("appState.pendingLocalAIModelID(for: feature)"))
        precondition(localAIModelRow.contains("model.localizedDescription()"))
        precondition(localAIModelRow.contains("state.progress.localizedDisplayText()"))
        precondition(localAIModelRow.contains("appState.installLocalAIModel(model, autoSelectFor: feature)"))
        precondition(localAIModelRow.contains("appState.cancelLocalAIInstall(installingModel)"))
        precondition(localAIModelRow.contains("appState.localAIReplacementInProgress(for: model) ?? model"))
        precondition(localAIModelRow.contains("appState.deleteLocalAIModel(model)"))
        precondition(localAIModelRow.contains("if state.isInstalling, state.progress.isCancelled"))
        precondition(localAIModelRow.contains("cancelLabel: \"Cancel Local AI model download\""))
        precondition(localAIModelRow.contains(".accessibilityLabel(cancelLabel)"))
        precondition(localAIModelRow.contains(".accessibilityLabel(\"Delete Model\")"))
        precondition(localAIModelRow.contains("localizedCatalogString(isSelected ? \"Selected\" : \"Not selected\")"))
        precondition(localAIModelRow.contains("QuillUserIssueView("))
        precondition(models.contains("private var cleanupOnlyLocalAIModels: [LocalAIModel]"))
        precondition(models.contains("private var localAIArtifactCleanupSection: some View"))
        precondition(models.contains("presentation: .cleanupOnly"))
        precondition(localAIModelRow.contains("enum LocalAIModelRowPresentation"))
        precondition(localAIModelRow.contains("if presentation == .cleanupOnly"))
        precondition(localAIModelRow.contains("This installed model is unavailable"))

        precondition(!models.contains("retiredLocalAIManagementRow"))
        precondition(!models.contains("retiredLocalAIManagementModel"))
        precondition(!models.contains("retiredLocalAIModel(for:"))
        precondition(!localAIModelRow.contains("RetiredLocalAIModelRowView"))
        // #580: the fallback pickers no longer turn off for local primaries,
        // so only Context still asks whether its local model is active.
        precondition(models.contains("settingsUsesActiveLocalAI(for: .context)"))
        precondition(!models.contains(".disabled(postProcessingUsesLocal)"))
        precondition(!models.contains(".disabled(meetingSummaryUsesLocal)"))
    }

    private static func testAutoPasteLivesInShortcutsClipboard(_ source: String) throws {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let shortcuts = block(
            in: source,
            from: "struct ShortcutsSettingsView",
            to: "// MARK: - Input Settings"
        )
        let clipboard = block(
            in: shortcuts,
            from: "private var clipboardSection: some View",
            to: "\n    private var macrosSection"
        )

        precondition(!models.contains("Paste Automatically"))
        precondition(clipboard.contains("Toggle(\"Paste Automatically\", isOn: Binding("))
        precondition(clipboard.contains("get: { !appState.disableAutoPaste }"))
        precondition(clipboard.contains("set: { appState.disableAutoPaste = !$0 }"))
        precondition(clipboard.contains("When off, Quill copies the transcript to the clipboard so you can paste it manually."))
        guard let autoPaste = clipboard.range(of: "Toggle(\"Paste Automatically\""),
              let preserveClipboard = clipboard.range(of: "Toggle(\"Preserve clipboard after paste\"") else {
            preconditionFailure("Missing Clipboard settings")
        }
        precondition(autoPaste.lowerBound < preserveClipboard.lowerBound)
    }

    private static func testTranscriptionDetailsAreManagementOnly(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let local = block(
            in: models,
            from: "private var legacyTranscriptionSettings: some View",
            to: "\n    private var outputLanguageSetting"
        )

        let customStandardAPI = block(
            in: models,
            from: "private var standardAPITranscriptionSetting: some View",
            to: "\n    private var realtimeTranscriptionSetting"
        )
        precondition(customStandardAPI.contains("Text(\"Custom Standard API Model\")"))
        precondition(customStandardAPI.contains("TextField(\"e.g. custom-transcription-model\", text: $transcriptionModelDraft)"))
        precondition(models.contains("transcriptionModelDraft = customStandardAPIModelDraft(for: appState.transcriptionModel)"))
        precondition(models.contains(".onChange(of: appState.transcriptionModel)"))
        precondition(models.contains("transcriptionModelDraft = customStandardAPIModelDraft(for: resolved)"))
        precondition(customStandardAPI.contains("Text(\"Add a custom model ID when it is not listed in the main Model menu.\")"))
        precondition(!customStandardAPI.contains("TextField(AppState.defaultTranscriptionModel"))
        precondition(!customStandardAPI.contains("ModelDropdownView("))
        precondition(!models.contains("title: \"Standard API Model\""))
        precondition(!local.contains("TranscriptionModel.find(id: \"apple-speech\")"))
        precondition(!local.contains("NativeWhisperModelRowView("))
        precondition(local.contains("ForEach(TranscriptionModel.all.filter { !$0.isAppleSpeech })"))
        precondition(local.components(separatedBy: "showsSelectionControl: false").count >= 2)
    }

    private static func testManagementRowsKeepSelectionAsDefaultBehavior(_ source: String) {
        let native = block(
            in: source,
            from: "struct NativeWhisperModelRowView",
            to: "struct ModelRowView"
        )
        guard let legacyStart = source.range(of: "struct ModelRowView") else {
            preconditionFailure("Unable to locate ModelRowView")
        }
        let legacy = String(source[legacyStart.lowerBound...])

        for row in [native, legacy] {
            precondition(row.contains("let showsSelectionControl: Bool"))
            precondition(row.contains("showsSelectionControl: Bool = true"))
            precondition(row.contains("if showsSelectionControl"))
        }
    }

    private static func testTranscriptionCardHasIndependentToggle() throws {
        let source = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)

        precondition(source.contains("private var transcriptionEnabled: Binding<Bool>"))
        precondition(source.contains("Toggle(\"\", isOn: transcriptionEnabled)"))
        precondition(source.contains(".accessibilityLabel(\"Transcription\")"))
        precondition(source.contains("appState.isTranscriptionConfigurationLocked"))
        let section = block(
            in: source,
            from: "private var transcriptionFeatureSection",
            to: "private var postProcessingEnabled"
        )

        precondition(source.contains("Record audio without creating a transcript."))
        precondition(source.contains(".disabled(!transcriptionEnabledDraft)"))
        precondition(source.contains(".opacity(transcriptionEnabledDraft ? 1 : 0.45)"))
        precondition(section.contains("if transcriptionEnabledDraft,"))
        precondition(section.contains("} else if transcriptionEnabledDraft,"))
        precondition(section.contains("let reason = currentTranscriptionDisplay.localizedUnavailableReason()"))
        precondition(!section.contains("} else if let reason = currentTranscriptionDisplay.localizedUnavailableReason()"))
    }

    private static func testMenuBarUsesRecordingCopyWhenTranscriptionIsOff() throws {
        let source = try String(contentsOfFile: "Sources/MenuBarView.swift", encoding: .utf8)
        precondition(source.contains("appState.transcriptionEnabled"))
        precondition(source.contains("String(localized: \"Start Recording\")"))
        precondition(source.contains("String(localized: \"Start Dictating\")"))
    }

    private static func testCurrentSpecDocumentsCorrectedLayout(_ source: String) {
        precondition(source.contains("- **Status:** Native Whisper dropdown management follow-up and window-close regression fixes implemented; automated verification complete"))
        precondition(source.contains("direct Custom Standard API Model ID field"))
        precondition(source.contains("all predefined Standard API transcription models"))
        precondition(source.contains("without visible On/Off text"))
        precondition(source.contains("관리 영역은 radio/selection control을 표시하지 않는다"))
        precondition(source.contains("Paste Automatically is the first option in Shortcuts > Clipboard"))
        precondition(source.contains("The separate `Required · Always On` badge is not rendered"))
        precondition(source.contains("Cloud Provider, Transcription, Post-processing, Context의 네 peer card"))
        precondition(source.contains("persisted On/Off 모양은 유지"))
        precondition(source.contains("Settings 진입 시 key를 재검증하는 network request도 추가하지 않는다"))
    }

    private static func testSettingsDraftsApplyImmediatelyWhenReadyOrOff(
        _ source: String
    ) throws {
        let transcriptionEnabledBinding = block(
            in: source,
            from: "private var transcriptionEnabled: Binding<Bool> {",
            to: "\n    private var managedNativeModel"
        )
        precondition(transcriptionEnabledBinding.contains("appState.transcriptionEnabled = false"))
        precondition(
            transcriptionEnabledBinding.contains(
                "appState.isNoteBrowserTranscriptionChoiceReady(settingsTranscriptionChoice)"
            )
        )
        precondition(transcriptionEnabledBinding.contains("appState.transcriptionEnabled = true"))

        let choiceSelection = block(
            in: source,
            from: "private func handleTranscriptionChoiceSelection(",
            to: "\n    private func canSelectTranscriptionDisplay"
        )
        precondition(choiceSelection.contains("appState.setNoteBrowserTranscriptionChoice(choice)"))
        precondition(choiceSelection.contains("appState.transcriptionEnabled = true"))

        let postProcessingEnabledBinding = block(
            in: source,
            from: "private var postProcessingEnabled: Binding<Bool> {",
            to: "\n    private var postProcessingUsesCloud"
        )
        precondition(postProcessingEnabledBinding.contains("appState.disablePostProcessing = true"))
        precondition(postProcessingEnabledBinding.contains("appState.disablePostProcessing = false"))

        let contextEnabledBinding = block(
            in: source,
            from: "private var contextEnabled: Binding<Bool> {",
            to: "\n    private var contextFeatureSection"
        )
        precondition(contextEnabledBinding.contains("appState.disableContextCapture = true"))
        precondition(contextEnabledBinding.contains("appState.disableContextCapture = false"))

        let aiChoiceSelection = block(
            in: source,
            from: "private func handleAIProcessingChoiceSelection(",
            to: "\n    private func setRetainedLocalAIModelID"
        )
        precondition(aiChoiceSelection.contains("setAIProcessingFeatureEnabled(true, for: feature)"))
    }

    private static func testSettingsDraftsSyncFromExternalAppStateChanges(
        _ source: String
    ) throws {
        for expected in [
            "onChange(of: appState.currentNoteBrowserTranscriptionChoice)",
            "onChange(of: appState.transcriptionEnabled)",
            "onChange(of: appState.postProcessingBackendChoice)",
            "onChange(of: appState.disablePostProcessing)",
            "onChange(of: appState.contextBackendChoice)",
            "onChange(of: appState.disableContextCapture)"
        ] {
            precondition(source.contains(expected), "Missing external draft sync: \(expected)")
        }
    }

    private static func testVocabularyDraftCommitsOnFocusLoss(_ source: String) {
        let models = block(
            in: source,
            from: "struct ModelsSettingsView",
            to: "// MARK: - Prompts Settings"
        )
        let vocabulary = block(
            in: models,
            from: "private var vocabularySection: some View",
            to: "private func commitAPIBaseURL()"
        )
        for expected in [
            "@FocusState private var customVocabularyFocused: Bool",
            "private func commitCustomVocabulary()",
            ".onDisappear {",
            "commitCustomVocabulary()",
            ".focused($customVocabularyFocused)",
            ".onChange(of: customVocabularyFocused)"
        ] {
            precondition(models.contains(expected), "Missing focus-loss vocabulary persistence: \(expected)")
        }
        precondition(
            !vocabulary.contains(".onChange(of: customVocabularyInput)"),
            "Vocabulary does not persist on every keystroke"
        )
    }

    private static func testNoteBrowserSharesStandardModelsAndGatesRealtime(
        _ appState: String
    ) throws {
        let displaysBody = block(
            in: appState,
            from: "var noteBrowserTranscriptionChoiceDisplays: [TranscriptionChoiceDisplay] {",
            to: "\n    @MainActor\n    func label(for mode:"
        )
        precondition(displaysBody.contains("standardAPIModelIDs.map"))
        precondition(
            displaysBody.contains(
                "(showRealtimeTranscriptionOption || realtimeStreamingEnabled)"
            )
        )
        precondition(displaysBody.contains("noteBrowserTranscriptionDisplay(for: apiRealtimeChoice)"))
    }

    /// #596: every model picker labels, picks, and downloads on-device
    /// models the same way.
    private static func testModelPickersShareOneLook(localAIModelRow: String) {
        let settings = (try? source("Sources/SettingsView.swift")) ?? ""
        // One label shape: "Name · size — tag · tag".
        precondition(settings.contains("private func modelMenuLabel(_ name: String, bytes: Int64?, tags: [String]) -> String"))
        precondition(settings.contains("tags: [localModelDownloadStatus(model)].compactMap { $0 }"), "Transcription's Local AI rows")
        precondition(settings.contains("let status = localModelDownloadStatus(model) {\n            tags.append(status)"), "the AI pickers' Local AI rows")
        // The download row is tinted for the picker's current choice everywhere.
        precondition(settings.contains("isSelected: settingsTranscriptionChoice == .localAI(modelID: model.id)"))
        precondition(settings.contains("// choice, with or without its own selection control.\n        .background(isSelected ? Color.accentColor.opacity(0.08)"), "the Whisper row is tinted like the others")
        // The Whisper row shares the description layout and its tags.
        precondition(settings.contains("featureNames: [localizedCatalogString(\"Transcription\")]"))
        // The fallback picker: macOS 13 disables instead of hiding, and its
        // download row leaves the primary alone.
        precondition(settings.contains("private func fallbackChoiceMenuItem("))
        precondition(!settings.contains("hidden there, as before"))
        precondition(settings.contains("isSelected: true,\n                    selectsOnDownload: false"))
        precondition(settings.contains("let model = LocalAIModelCatalog.model(id: modelID),\n               appState.isLocalAIModelAvailable(model) {"), "no download row for a model this Mac can't run")
        precondition(settings.contains("Text(transcriptionChoiceMenuLabel(currentTranscriptionDisplay))"), "macOS 13's closed label matches")
        // The cloud fallback note is a caption, not an orange warning.
        precondition(settings.contains("Label(localizedCatalogString(cloudWarning), systemImage: \"info.circle\")"))
        precondition(!settings.contains("providerConfigurationWarning(cloudWarning)"))
        precondition(localAIModelRow.contains("guard selectsOnDownload else { return !state.status.isUsable }"), "a fallback says it runs once downloaded")
        // #913: a cancelled update leaves an installed model, so the row keeps
        // its installed actions instead of offering Download.
        precondition(localAIModelRow.contains("} else if state.status.isUsable {\n            installedActionView\n        } else {\n            downloadButton"), "a usable model keeps its actions after a cancel")
        precondition(localAIModelRow.contains("Text(\"Update failed\")"), "a failed update says so")
        // Transcription words a model that still needs its download the same
        // way, inside its row, instead of an orange warning below it.
        precondition(settings.contains("appState.markLocalAITranscriptionModelPending(modelID)"))
        precondition(settings.contains("!transcriptionChoiceOnlyNeedsDownload,"))
        // A Settings pick reads the same before a download and after a
        // cancel, and the cancel doesn't flash the background caption.
        precondition(localAIModelRow.contains("|| (selectsOnDownload && isSelected && appState.localAIModelNeedsDownload(model))"))
        precondition(settings.contains("appState.willAutoSelectNativeWhisperWhenReady || appState.nativeWhisperNeedsDownload {"))
        precondition(settings.contains("} else if appState.isInstallingNativeWhisper,\n                      !appState.nativeWhisperInstallProgress.isCancelled {"))
        // Not only while pending: after a cancel, a Note Browser pick or a
        // deletion the row still offers Download, so no warning either.
        precondition(!settings.contains("return appState.pendingLocalAITranscriptionModelID == modelID"))
        precondition(localAIModelRow.contains("} else if selectsOnDownload {\n                appState.installLocalAIModel(model, autoSelectFor: feature)\n            } else {\n                appState.installLocalAIModel(model)"))
    }

    private static func source(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    private static func block(in source: String, from start: String, to end: String) -> String {
        guard let startRange = source.range(of: start),
              let endRange = source.range(of: end, range: startRange.upperBound..<source.endIndex) else {
            preconditionFailure("Unable to locate source block from \(start) to \(end)")
        }
        return String(source[startRange.lowerBound..<endRange.lowerBound])
    }

    /// #631: in Settings, switches turn whole features on or off; any other
    /// on/off option is a small one (#994). A new feature switch must be
    /// added here on purpose.
    private static func testSettingsSwitchesFollowTheRule() throws {
        let expected: [(file: String, count: Int)] = [
            // Transcription, Post-processing, Context and Meeting Summary
            // headers; Instruction Guard, Audio During Dictation, Edit Mode
            // and Meeting Recording Reminders.
            ("Sources/SettingsView.swift", 8),
            // iCloud Sync, and the Optimize Storage exception.
            ("Sources/SyncSettingsView.swift", 2),
            // AI Tool Connection.
            ("Sources/AIToolsSettingsView.swift", 1),
        ]
        for entry in expected {
            let text = try source(entry.file)
            let switches = [".toggleStyle(.switch)", ".toggleStyle(.settingsFeature)"]
                .reduce(0) { $0 + text.components(separatedBy: $1).count - 1 }
            precondition(switches == entry.count, "\(entry.file) has \(switches) switches, expected \(entry.count): follow the SettingsCard rule")
        }
        let settings = try source("Sources/SettingsView.swift")
        precondition(settings.contains("/// - Small switch (`.settingsOption`): one option inside a card."), "the rule is written on SettingsCard")
        let sync = try source("Sources/SyncSettingsView.swift")
        precondition(sync.contains("It is full size on purpose"), "the Optimize Storage exception says why")
        // Each whole-feature toggle is one of the switches.
        for label in ["\"Remind me before meetings to record\"", "\"Mute audio when dictation starts\"", "Toggle(\"Enable Edit Mode\""] {
            guard let start = settings.range(of: label) else { preconditionFailure("\(label) not found") }
            let after = settings[start.upperBound...].prefix(260)
            precondition(after.contains(".toggleStyle(.settingsFeature)"), "\(label) turns a whole feature on, so it is a full-size switch")
        }
        for file in ["Sources/SettingsView.swift", "Sources/NoteFileExportView.swift", "Sources/MeetingSummaryView.swift"] {
            let text = try source(file)
            precondition(!text.contains(".toggleStyle(.checkbox)"), "\(file) draws no system checkbox (#994)")
        }
        // No option falls back to the system checkbox: a labelled toggle that
        // isn't a feature is a `.settingsOption`.
        for chunk in settings.components(separatedBy: " Toggle(\"").dropFirst() where !chunk.hasPrefix("\"") {
            let head = chunk.prefix(320)
            precondition(head.contains(".toggleStyle(.settingsOption)") || head.contains(".toggleStyle(.settingsFeature)"),
                         "this Settings toggle has no style: \(chunk.prefix(60))")
        }
    }

}
